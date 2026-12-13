import CryptoKit
import Foundation

// MARK: - Folder Diff & Sync Models

struct DirectoryDiffOptions: Equatable {
    var compareContentHash: Bool = false
    var includeHiddenFiles: Bool = false
    var ignoreCommonNoise: Bool = true
}

enum DiffEntryStatus: String, CaseIterable {
    case leftOnly
    case rightOnly
    case leftNewer
    case rightNewer
    case different
    case same

    var isDifference: Bool { self != .same }

    var badgeText: String {
        switch self {
        case .leftOnly: return L("仅左侧", "Left Only")
        case .rightOnly: return L("仅右侧", "Right Only")
        case .leftNewer: return L("左侧较新", "Left Newer")
        case .rightNewer: return L("右侧较新", "Right Newer")
        case .different: return L("内容不同", "Different")
        case .same: return L("一致", "Identical")
        }
    }

    var sortPriority: Int {
        switch self {
        case .different: return 0
        case .leftNewer: return 1
        case .rightNewer: return 2
        case .leftOnly: return 3
        case .rightOnly: return 4
        case .same: return 5
        }
    }
}

struct DirectoryDiffEntry: Identifiable {
    var id: String { relativePath }
    let relativePath: String
    let isDirectory: Bool
    let leftIsDirectory: Bool
    let rightIsDirectory: Bool
    let leftURL: URL?
    let rightURL: URL?
    let leftSize: Int64?
    let rightSize: Int64?
    let leftModified: Date?
    let rightModified: Date?
    let status: DiffEntryStatus
}

struct DirectoryDiffSummary: Sendable {
    let entries: [DirectoryDiffEntry]
    let leftOnlyCount: Int
    let rightOnlyCount: Int
    let differentCount: Int
    let sameCount: Int
    let elapsedSeconds: TimeInterval

    var totalDiffCount: Int { leftOnlyCount + rightOnlyCount + differentCount }
}

struct DirectoryDiffProgress: Sendable {
    enum Phase: Sendable {
        case scanningLeft
        case scanningRight
        case comparing
    }
    let phase: Phase
    let leftScannedCount: Int
    let rightScannedCount: Int
    let comparedCount: Int
    let totalToCompare: Int
    let currentPath: String?
    let partialSummary: DirectoryDiffSummary?
}

enum DirectorySyncMode: Int, CaseIterable {
    case leftToRightUpdate = 0
    case rightToLeftUpdate = 1
    case leftToRightMirror = 2
    case twoWayMerge = 3

    var title: String {
        switch self {
        case .leftToRightUpdate: return L("左 → 右 增量更新", "Left → Right Update")
        case .rightToLeftUpdate: return L("右 → 左 增量更新", "Right → Left Update")
        case .leftToRightMirror: return L("左 → 右 镜像同步", "Left → Right Mirror")
        case .twoWayMerge: return L("双向合并（保留较新）", "Two-Way Merge (Newer Wins)")
        }
    }

    var detailDescription: String {
        switch self {
        case .leftToRightUpdate:
            return L("仅将左侧新增或较新的文件复制到右侧，不删除右侧多余文件。", "Copies new and newer files from Left to Right without deleting extra files on the Right.")
        case .rightToLeftUpdate:
            return L("仅将右侧新增或较新的文件复制到左侧，不删除左侧多余文件。", "Copies new and newer files from Right to Left without deleting extra files on the Left.")
        case .leftToRightMirror:
            return L("使右侧与左侧保持一致：复制差异项，并将右侧多余文件移入废纸篓。", "Mirrors Left onto Right: copies differences and moves extra Right items to Trash.")
        case .twoWayMerge:
            return L("双方互补缺失项并采用较新版本，不删除任何文件。", "Copies missing items both ways and keeps newer versions without deleting anything.")
        }
    }
}

enum SyncOperationKind {
    case copyToRight(source: URL, destination: URL, isDirectory: Bool, bytes: Int64, isOverwrite: Bool)
    case copyToLeft(source: URL, destination: URL, isDirectory: Bool, bytes: Int64, isOverwrite: Bool)
    case trashRight(target: URL, bytes: Int64)
}

struct SyncActionPlan {
    let mode: DirectorySyncMode
    let operations: [SyncOperationKind]
    let skippedConflictCount: Int

    var copyToRightCount: Int {
        operations.filter { if case .copyToRight = $0 { return true }; return false }.count
    }
    var copyToLeftCount: Int {
        operations.filter { if case .copyToLeft = $0 { return true }; return false }.count
    }
    var overwriteCount: Int {
        operations.filter {
            switch $0 {
            case .copyToRight(_, _, _, _, let over), .copyToLeft(_, _, _, _, let over): return over
            case .trashRight: return false
            }
        }.count
    }
    var trashCount: Int {
        operations.filter { if case .trashRight = $0 { return true }; return false }.count
    }
    var totalTransferBytes: Int64 {
        operations.reduce(Int64(0)) { acc, op in
            switch op {
            case .copyToRight(_, _, _, let b, _), .copyToLeft(_, _, _, let b, _): return acc + b
            case .trashRight: return acc
            }
        }
    }
}

struct SyncExecutionResult {
    let succeededCount: Int
    let failedCount: Int
    let firstError: String?
}

// MARK: - Directory Diff & Sync Engine

enum DirectoryDiffService {
    private static let noiseNames: Set<String> = [
        ".DS_Store", ".git", ".svn", ".hg", "node_modules", ".build", "DerivedData", "__pycache__", ".Trash"
    ]

    /// Compares two directory trees off the main thread, streaming live progress snapshots during scan & compare.
    static func compare(
        leftRoot: URL,
        rightRoot: URL,
        options: DirectoryDiffOptions,
        onProgress: (@Sendable (DirectoryDiffProgress) -> Void)? = nil
    ) async -> DirectoryDiffSummary {
        await Task.detached(priority: .userInitiated) {
            compareSync(leftRoot: leftRoot, rightRoot: rightRoot, options: options, onProgress: onProgress)
        }.value
    }

    private struct ScannedMeta {
        let url: URL
        let isDirectory: Bool
        let size: Int64
        let modified: Date?
    }

    private static func compareSync(
        leftRoot: URL,
        rightRoot: URL,
        options: DirectoryDiffOptions,
        onProgress: (@Sendable (DirectoryDiffProgress) -> Void)?
    ) -> DirectoryDiffSummary {
        let start = Date()
        var lastEmit = CFAbsoluteTimeGetCurrent()

        let leftMap = scanTree(root: leftRoot, options: options) { count, relPath, partialMap in
            guard let onProgress else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastEmit >= 0.14 {
                lastEmit = now
                let previewEntries = partialMap.prefix(400).map { key, l in
                    DirectoryDiffEntry(
                        relativePath: key,
                        isDirectory: l.isDirectory,
                        leftIsDirectory: l.isDirectory,
                        rightIsDirectory: false,
                        leftURL: l.url,
                        rightURL: nil,
                        leftSize: l.isDirectory ? 0 : l.size,
                        rightSize: nil,
                        leftModified: l.modified,
                        rightModified: nil,
                        status: .leftOnly
                    )
                }.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
                let preview = DirectoryDiffSummary(
                    entries: previewEntries,
                    leftOnlyCount: partialMap.count,
                    rightOnlyCount: 0,
                    differentCount: 0,
                    sameCount: 0,
                    elapsedSeconds: Date().timeIntervalSince(start)
                )
                onProgress(DirectoryDiffProgress(
                    phase: .scanningLeft,
                    leftScannedCount: count,
                    rightScannedCount: 0,
                    comparedCount: 0,
                    totalToCompare: 0,
                    currentPath: relPath,
                    partialSummary: preview
                ))
            }
        }

        if Task.isCancelled {
            return DirectoryDiffSummary(entries: [], leftOnlyCount: 0, rightOnlyCount: 0, differentCount: 0, sameCount: 0, elapsedSeconds: Date().timeIntervalSince(start))
        }

        let rightMap = scanTree(root: rightRoot, options: options) { count, relPath, partialRight in
            guard let onProgress else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastEmit >= 0.16 {
                lastEmit = now
                let preview = buildQuickSnapshot(leftMap: leftMap, rightMap: partialRight, start: start, maxEntries: 600)
                onProgress(DirectoryDiffProgress(
                    phase: .scanningRight,
                    leftScannedCount: leftMap.count,
                    rightScannedCount: count,
                    comparedCount: 0,
                    totalToCompare: leftMap.count + count,
                    currentPath: relPath,
                    partialSummary: preview
                ))
            }
        }

        var allKeys = Set(leftMap.keys)
        allKeys.formUnion(rightMap.keys)
        let totalKeys = allKeys.count

        var entries: [DirectoryDiffEntry] = []
        entries.reserveCapacity(totalKeys)

        var leftOnlyCount = 0
        var rightOnlyCount = 0
        var differentCount = 0
        var sameCount = 0
        var compared = 0

        for relPath in allKeys {
            if Task.isCancelled { break }
            compared += 1
            let l = leftMap[relPath]
            let r = rightMap[relPath]
            let status: DiffEntryStatus

            if let l, let r {
                if l.isDirectory && r.isDirectory {
                    status = .same
                } else if l.isDirectory != r.isDirectory {
                    status = .different
                } else {
                    status = compareFiles(left: l, right: r, compareHash: options.compareContentHash)
                }
            } else if l != nil {
                status = .leftOnly
            } else {
                status = .rightOnly
            }

            switch status {
            case .leftOnly: leftOnlyCount += 1
            case .rightOnly: rightOnlyCount += 1
            case .leftNewer, .rightNewer, .different: differentCount += 1
            case .same: sameCount += 1
            }

            entries.append(DirectoryDiffEntry(
                relativePath: relPath,
                isDirectory: (l?.isDirectory ?? false) || (r?.isDirectory ?? false),
                leftIsDirectory: l?.isDirectory ?? false,
                rightIsDirectory: r?.isDirectory ?? false,
                leftURL: l?.url,
                rightURL: r?.url,
                leftSize: l.map { $0.isDirectory ? 0 : $0.size },
                rightSize: r.map { $0.isDirectory ? 0 : $0.size },
                leftModified: l?.modified,
                rightModified: r?.modified,
                status: status
            ))

            if let onProgress {
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastEmit >= 0.16 {
                    lastEmit = now
                    let partialSorted = entries.sorted { a, b in
                        if a.status.sortPriority != b.status.sortPriority {
                            return a.status.sortPriority < b.status.sortPriority
                        }
                        return a.relativePath.localizedStandardCompare(b.relativePath) == .orderedAscending
                    }
                    let snap = DirectoryDiffSummary(
                        entries: partialSorted,
                        leftOnlyCount: leftOnlyCount,
                        rightOnlyCount: rightOnlyCount,
                        differentCount: differentCount,
                        sameCount: sameCount,
                        elapsedSeconds: Date().timeIntervalSince(start)
                    )
                    onProgress(DirectoryDiffProgress(
                        phase: .comparing,
                        leftScannedCount: leftMap.count,
                        rightScannedCount: rightMap.count,
                        comparedCount: compared,
                        totalToCompare: totalKeys,
                        currentPath: relPath,
                        partialSummary: snap
                    ))
                }
            }
        }

        entries.sort { a, b in
            if a.status.sortPriority != b.status.sortPriority {
                return a.status.sortPriority < b.status.sortPriority
            }
            return a.relativePath.localizedStandardCompare(b.relativePath) == .orderedAscending
        }

        return DirectoryDiffSummary(
            entries: entries,
            leftOnlyCount: leftOnlyCount,
            rightOnlyCount: rightOnlyCount,
            differentCount: differentCount,
            sameCount: sameCount,
            elapsedSeconds: Date().timeIntervalSince(start)
        )
    }

    private static func buildQuickSnapshot(
        leftMap: [String: ScannedMeta],
        rightMap: [String: ScannedMeta],
        start: Date,
        maxEntries: Int
    ) -> DirectoryDiffSummary {
        var keys = Set(leftMap.keys)
        keys.formUnion(rightMap.keys)
        var entries: [DirectoryDiffEntry] = []
        entries.reserveCapacity(min(keys.count, maxEntries))
        var leftOnly = 0
        var rightOnly = 0
        var diff = 0
        var same = 0

        for relPath in keys {
            let l = leftMap[relPath]
            let r = rightMap[relPath]
            let status: DiffEntryStatus
            if let l, let r {
                if l.isDirectory && r.isDirectory {
                    status = .same
                } else if l.isDirectory != r.isDirectory {
                    status = .different
                } else {
                    status = compareFiles(left: l, right: r, compareHash: false)
                }
            } else if l != nil {
                status = .leftOnly
            } else {
                status = .rightOnly
            }
            switch status {
            case .leftOnly: leftOnly += 1
            case .rightOnly: rightOnly += 1
            case .leftNewer, .rightNewer, .different: diff += 1
            case .same: same += 1
            }
            if entries.count < maxEntries {
                entries.append(DirectoryDiffEntry(
                    relativePath: relPath,
                    isDirectory: (l?.isDirectory ?? false) || (r?.isDirectory ?? false),
                    leftIsDirectory: l?.isDirectory ?? false,
                    rightIsDirectory: r?.isDirectory ?? false,
                    leftURL: l?.url,
                    rightURL: r?.url,
                    leftSize: l.map { $0.isDirectory ? 0 : $0.size },
                    rightSize: r.map { $0.isDirectory ? 0 : $0.size },
                    leftModified: l?.modified,
                    rightModified: r?.modified,
                    status: status
                ))
            }
        }
        entries.sort { a, b in
            if a.status.sortPriority != b.status.sortPriority {
                return a.status.sortPriority < b.status.sortPriority
            }
            return a.relativePath.localizedStandardCompare(b.relativePath) == .orderedAscending
        }
        return DirectoryDiffSummary(
            entries: entries,
            leftOnlyCount: leftOnly,
            rightOnlyCount: rightOnly,
            differentCount: diff,
            sameCount: same,
            elapsedSeconds: Date().timeIntervalSince(start)
        )
    }

    private static func scanTree(
        root: URL,
        options: DirectoryDiffOptions,
        onItem: ((Int, String, [String: ScannedMeta]) -> Void)? = nil
    ) -> [String: ScannedMeta] {
        let fm = FileManager.default
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = resolvedRoot.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        var enumOpts: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHiddenFiles {
            enumOpts.insert(.skipsHiddenFiles)
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(at: resolvedRoot, includingPropertiesForKeys: keys, options: enumOpts) else {
            return [:]
        }

        var map: [String: ScannedMeta] = [:]
        while let obj = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            let name = obj.lastPathComponent
            if options.ignoreCommonNoise && noiseNames.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            let vals = try? obj.resourceValues(forKeys: Set(keys))
            let isDir = (vals?.isDirectory == true) && (vals?.isPackage != true)
            let resolvedObj = obj.resolvingSymlinksInPath().standardizedFileURL
            let path = resolvedObj.path
            guard path.hasPrefix(prefix), path.count > prefix.count else { continue }
            let relPath = String(path.dropFirst(prefix.count))
            map[relPath] = ScannedMeta(
                url: resolvedObj,
                isDirectory: isDir,
                size: Int64(vals?.fileSize ?? 0),
                modified: vals?.contentModificationDate
            )
            onItem?(map.count, relPath, map)
        }
        return map
    }

    private static func compareFiles(left: ScannedMeta, right: ScannedMeta, compareHash: Bool) -> DiffEntryStatus {
        let sizeDiff = left.size != right.size
        let lTime = left.modified?.timeIntervalSince1970 ?? 0
        let rTime = right.modified?.timeIntervalSince1970 ?? 0
        let timeDiff = abs(lTime - rTime) > 1.5 // 1.5s tolerance for FAT/SMB/APFS timestamp rounding

        if !sizeDiff {
            if compareHash {
                if let lh = sha256Hex(of: left.url), let rh = sha256Hex(of: right.url), lh == rh {
                    return .same
                }
                if lTime > rTime + 1.5 { return .leftNewer }
                if rTime > lTime + 1.5 { return .rightNewer }
                return .different
            } else if !timeDiff {
                return .same
            }
        }

        if lTime > rTime + 1.5 { return .leftNewer }
        if rTime > lTime + 1.5 { return .rightNewer }
        return .different
    }

    static func sha256Hex(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = (try? handle.read(upToCount: 256 * 1024)) ?? nil
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Sync Planning & Execution

    static func buildSyncPlan(
        entries: [DirectoryDiffEntry],
        leftRoot: URL,
        rightRoot: URL,
        mode: DirectorySyncMode
    ) -> SyncActionPlan {
        var ops: [SyncOperationKind] = []
        var skippedConflicts = 0

        for entry in entries where entry.status.isDifference {
            let lDest = leftRoot.appendingPathComponent(entry.relativePath)
            let rDest = rightRoot.appendingPathComponent(entry.relativePath)

            switch mode {
            case .leftToRightUpdate:
                switch entry.status {
                case .leftOnly:
                    if let src = entry.leftURL {
                        ops.append(.copyToRight(source: src, destination: rDest, isDirectory: entry.leftIsDirectory, bytes: entry.leftSize ?? 0, isOverwrite: false))
                    }
                case .leftNewer, .different:
                    if let src = entry.leftURL {
                        ops.append(.copyToRight(source: src, destination: rDest, isDirectory: entry.leftIsDirectory, bytes: entry.leftSize ?? 0, isOverwrite: true))
                    }
                case .rightOnly, .rightNewer, .same:
                    break
                }

            case .rightToLeftUpdate:
                switch entry.status {
                case .rightOnly:
                    if let src = entry.rightURL {
                        ops.append(.copyToLeft(source: src, destination: lDest, isDirectory: entry.rightIsDirectory, bytes: entry.rightSize ?? 0, isOverwrite: false))
                    }
                case .rightNewer, .different:
                    if let src = entry.rightURL {
                        ops.append(.copyToLeft(source: src, destination: lDest, isDirectory: entry.rightIsDirectory, bytes: entry.rightSize ?? 0, isOverwrite: true))
                    }
                case .leftOnly, .leftNewer, .same:
                    break
                }

            case .leftToRightMirror:
                switch entry.status {
                case .leftOnly:
                    if let src = entry.leftURL {
                        ops.append(.copyToRight(source: src, destination: rDest, isDirectory: entry.leftIsDirectory, bytes: entry.leftSize ?? 0, isOverwrite: false))
                    }
                case .leftNewer, .rightNewer, .different:
                    if let src = entry.leftURL {
                        ops.append(.copyToRight(source: src, destination: rDest, isDirectory: entry.leftIsDirectory, bytes: entry.leftSize ?? 0, isOverwrite: true))
                    }
                case .rightOnly:
                    if let target = entry.rightURL {
                        ops.append(.trashRight(target: target, bytes: entry.rightSize ?? 0))
                    }
                case .same:
                    break
                }

            case .twoWayMerge:
                switch entry.status {
                case .leftOnly:
                    if let src = entry.leftURL {
                        ops.append(.copyToRight(source: src, destination: rDest, isDirectory: entry.leftIsDirectory, bytes: entry.leftSize ?? 0, isOverwrite: false))
                    }
                case .rightOnly:
                    if let src = entry.rightURL {
                        ops.append(.copyToLeft(source: src, destination: lDest, isDirectory: entry.rightIsDirectory, bytes: entry.rightSize ?? 0, isOverwrite: false))
                    }
                case .leftNewer:
                    if let src = entry.leftURL {
                        ops.append(.copyToRight(source: src, destination: rDest, isDirectory: entry.leftIsDirectory, bytes: entry.leftSize ?? 0, isOverwrite: true))
                    }
                case .rightNewer:
                    if let src = entry.rightURL {
                        ops.append(.copyToLeft(source: src, destination: lDest, isDirectory: entry.rightIsDirectory, bytes: entry.rightSize ?? 0, isOverwrite: true))
                    }
                case .different:
                    skippedConflicts += 1
                case .same:
                    break
                }
            }
        }

        return SyncActionPlan(mode: mode, operations: ops, skippedConflictCount: skippedConflicts)
    }

    static func executeSyncPlan(_ plan: SyncActionPlan) async -> SyncExecutionResult {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var ok = 0
            var failed = 0
            var firstError: String?

            // Sort copies: directories before files, shallower paths before deeper paths.
            let copies = plan.operations.filter {
                if case .trashRight = $0 { return false }
                return true
            }.sorted { lhs, rhs in
                let lInfo = copySortKey(lhs)
                let rInfo = copySortKey(rhs)
                if lInfo.isDir != rInfo.isDir { return lInfo.isDir && !rInfo.isDir }
                if lInfo.depth != rInfo.depth { return lInfo.depth < rInfo.depth }
                return lInfo.path < rInfo.path
            }

            // Sort trashes: shallower paths first so whole extra folders move to Trash intact
            // (already-trashed descendants are then cleanly skipped via fileExists).
            let trashes = plan.operations.filter {
                if case .trashRight = $0 { return true }
                return false
            }.sorted { lhs, rhs in
                trashSortDepth(lhs) < trashSortDepth(rhs)
            }

            for op in copies {
                do {
                    switch op {
                    case .copyToRight(let src, let dst, let isDir, _, _),
                         .copyToLeft(let src, let dst, let isDir, _, _):
                        try copyItemSafely(fm: fm, source: src, destination: dst, isDirectory: isDir)
                        ok += 1
                    case .trashRight:
                        break
                    }
                } catch {
                    failed += 1
                    if firstError == nil { firstError = error.localizedDescription }
                }
            }

            for op in trashes {
                if case .trashRight(let target, _) = op {
                    guard fm.fileExists(atPath: target.path) else { continue }
                    do {
                        try fm.trashItem(at: target, resultingItemURL: nil)
                        ok += 1
                    } catch {
                        failed += 1
                        if firstError == nil { firstError = error.localizedDescription }
                    }
                }
            }

            return SyncExecutionResult(succeededCount: ok, failedCount: failed, firstError: firstError)
        }.value
    }

    private static func copySortKey(_ op: SyncOperationKind) -> (isDir: Bool, depth: Int, path: String) {
        switch op {
        case .copyToRight(_, let dst, let isDir, _, _),
             .copyToLeft(_, let dst, let isDir, _, _):
            return (isDir, dst.pathComponents.count, dst.path)
        case .trashRight(let target, _):
            return (false, target.pathComponents.count, target.path)
        }
    }

    private static func trashSortDepth(_ op: SyncOperationKind) -> Int {
        if case .trashRight(let target, _) = op {
            return target.pathComponents.count
        }
        return Int.max
    }

    static func copySingleEntry(
        _ entry: DirectoryDiffEntry,
        toRight: Bool,
        leftRoot: URL,
        rightRoot: URL
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            if toRight {
                guard let src = entry.leftURL else { return }
                let dst = rightRoot.appendingPathComponent(entry.relativePath)
                try copyItemSafely(fm: fm, source: src, destination: dst, isDirectory: entry.leftIsDirectory)
            } else {
                guard let src = entry.rightURL else { return }
                let dst = leftRoot.appendingPathComponent(entry.relativePath)
                try copyItemSafely(fm: fm, source: src, destination: dst, isDirectory: entry.rightIsDirectory)
            }
        }.value
    }

    private static func copyItemSafely(fm: FileManager, source: URL, destination: URL, isDirectory: Bool) throws {
        let parent = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        var dstIsDir: ObjCBool = false
        let dstExists = fm.fileExists(atPath: destination.path, isDirectory: &dstIsDir)

        // Resolve file vs directory type mismatch by moving the conflicting destination item to Trash first.
        if dstExists && dstIsDir.boolValue != isDirectory {
            try fm.trashItem(at: destination, resultingItemURL: nil)
        }

        if isDirectory {
            if !fm.fileExists(atPath: destination.path) {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            }
            return
        }
        if fm.fileExists(atPath: destination.path) {
            // Atomic-safe replace: copy to temp sibling then replaceItemAt
            let tempURL = parent.appendingPathComponent(".finderx_sync_\(UUID().uuidString)")
            try fm.copyItem(at: source, to: tempURL)
            do {
                _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
            } catch {
                try? fm.removeItem(at: tempURL)
                throw error
            }
        } else {
            try fm.copyItem(at: source, to: destination)
        }
    }
}

// MARK: - Side-by-Side Text & Binary File Diff Engine

enum FileDiffRowKind {
    case equal
    case added
    case removed
    case modified
}

struct FileDiffRow {
    let leftLineNumber: Int?
    let leftText: String
    let rightLineNumber: Int?
    let rightText: String
    let kind: FileDiffRowKind
}

enum FileDiffResult {
    case text(rows: [FileDiffRow], addedCount: Int, removedCount: Int, modifiedCount: Int)
    case binary(leftSize: Int64, rightSize: Int64, leftSHA256: String?, rightSHA256: String?, isIdentical: Bool)
    case tooLarge(leftSize: Int64, rightSize: Int64)
}

enum FileDiffEngine {
    private static let maxTextDiffBytes: Int64 = 2 * 1024 * 1024 // 2 MB per file

    static func compareFiles(leftURL: URL, rightURL: URL) async -> FileDiffResult {
        await Task.detached(priority: .userInitiated) {
            compareFilesSync(leftURL: leftURL, rightURL: rightURL)
        }.value
    }

    private static func compareFilesSync(leftURL: URL, rightURL: URL) -> FileDiffResult {
        let leftSize = fileSize(of: leftURL)
        let rightSize = fileSize(of: rightURL)

        guard let leftHead = readHeaderSample(of: leftURL),
              let rightHead = readHeaderSample(of: rightURL) else {
            let lHash = DirectoryDiffService.sha256Hex(of: leftURL)
            let rHash = DirectoryDiffService.sha256Hex(of: rightURL)
            return .binary(leftSize: leftSize, rightSize: rightSize, leftSHA256: lHash, rightSHA256: rHash, isIdentical: lHash != nil && lHash == rHash)
        }

        let looksBinary = isLikelyBinary(leftHead) || isLikelyBinary(rightHead)
        if looksBinary {
            let lHash = DirectoryDiffService.sha256Hex(of: leftURL)
            let rHash = DirectoryDiffService.sha256Hex(of: rightURL)
            return .binary(leftSize: leftSize, rightSize: rightSize, leftSHA256: lHash, rightSHA256: rHash, isIdentical: lHash != nil && lHash == rHash)
        }

        if leftSize > maxTextDiffBytes || rightSize > maxTextDiffBytes {
            return .tooLarge(leftSize: leftSize, rightSize: rightSize)
        }

        guard let leftData = try? Data(contentsOf: leftURL),
              let rightData = try? Data(contentsOf: rightURL),
              let leftStr = decodeText(leftData), let rightStr = decodeText(rightData) else {
            let lHash = DirectoryDiffService.sha256Hex(of: leftURL)
            let rHash = DirectoryDiffService.sha256Hex(of: rightURL)
            return .binary(leftSize: leftSize, rightSize: rightSize, leftSHA256: lHash, rightSHA256: rHash, isIdentical: lHash != nil && lHash == rHash)
        }

        let leftLines = splitLines(leftStr)
        let rightLines = splitLines(rightStr)
        let rows = buildAlignedRows(leftLines: leftLines, rightLines: rightLines)

        var added = 0
        var removed = 0
        var modified = 0
        for row in rows {
            switch row.kind {
            case .added: added += 1
            case .removed: removed += 1
            case .modified: modified += 1
            case .equal: break
            }
        }
        return .text(rows: rows, addedCount: added, removedCount: removed, modifiedCount: modified)
    }

    private static func buildAlignedRows(leftLines: [String], rightLines: [String]) -> [FileDiffRow] {
        let diff = rightLines.difference(from: leftLines)
        var removedIndices = Set<Int>()
        var insertedIndices = Set<Int>()

        for change in diff {
            switch change {
            case .remove(let offset, _, _):
                removedIndices.insert(offset)
            case .insert(let offset, _, _):
                insertedIndices.insert(offset)
            }
        }

        var rows: [FileDiffRow] = []
        rows.reserveCapacity(max(leftLines.count, rightLines.count))

        var li = 0
        var ri = 0

        while li < leftLines.count || ri < rightLines.count {
            let lRem = li < leftLines.count && removedIndices.contains(li)
            let rIns = ri < rightLines.count && insertedIndices.contains(ri)

            if !lRem && !rIns && li < leftLines.count && ri < rightLines.count {
                rows.append(FileDiffRow(
                    leftLineNumber: li + 1,
                    leftText: leftLines[li],
                    rightLineNumber: ri + 1,
                    rightText: rightLines[ri],
                    kind: .equal
                ))
                li += 1
                ri += 1
            } else {
                // Collect contiguous removed block on left and inserted block on right
                var remBlock: [(Int, String)] = []
                while li < leftLines.count && removedIndices.contains(li) {
                    remBlock.append((li + 1, leftLines[li]))
                    li += 1
                }
                var insBlock: [(Int, String)] = []
                while ri < rightLines.count && insertedIndices.contains(ri) {
                    insBlock.append((ri + 1, rightLines[ri]))
                    ri += 1
                }

                let pairCount = max(remBlock.count, insBlock.count)
                for idx in 0..<pairCount {
                    let lItem = idx < remBlock.count ? remBlock[idx] : nil
                    let rItem = idx < insBlock.count ? insBlock[idx] : nil
                    if let lItem, let rItem {
                        rows.append(FileDiffRow(
                            leftLineNumber: lItem.0,
                            leftText: lItem.1,
                            rightLineNumber: rItem.0,
                            rightText: rItem.1,
                            kind: .modified
                        ))
                    } else if let lItem {
                        rows.append(FileDiffRow(
                            leftLineNumber: lItem.0,
                            leftText: lItem.1,
                            rightLineNumber: nil,
                            rightText: "",
                            kind: .removed
                        ))
                    } else if let rItem {
                        rows.append(FileDiffRow(
                            leftLineNumber: nil,
                            leftText: "",
                            rightLineNumber: rItem.0,
                            rightText: rItem.1,
                            kind: .added
                        ))
                    }
                }
            }
        }

        return rows
    }

    private static func splitLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return normalized.components(separatedBy: "\n")
    }

    private static func readHeaderSample(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 8192)) ?? Data()
    }

    private static func isLikelyBinary(_ data: Data) -> Bool {
        let sampleLen = min(data.count, 8192)
        if sampleLen == 0 { return false }
        // Recognize UTF-16 BOM so UTF-16 text files are not misclassified as binary.
        if sampleLen >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF) {
                return false
            }
        }
        for byte in data.prefix(sampleLen) {
            if byte == 0 { return true }
        }
        return false
    }

    private static func decodeText(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        return nil
    }

    private static func fileSize(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}

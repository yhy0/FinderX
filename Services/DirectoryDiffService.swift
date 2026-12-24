import CryptoKit
import Darwin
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

/// Exact lstat version captured by the comparison, not by a later confirmation sheet.
struct DiffFileVersion: Equatable, Sendable {
    let identity: FileIdentity
    let type: mode_t
    let size: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init(_ info: stat) {
        identity = FileIdentity(info)
        type = info.st_mode & S_IFMT
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }

    init(_ url: URL) throws { self.init(try fileStatus(at: url)) }
    var isDirectory: Bool { type == S_IFDIR }
    var isRegular: Bool { type == S_IFREG }
    var syncSupported: Bool { isDirectory || isRegular }

    // rename can legitimately update ctime; check identity, size and mtime after
    // detaching to prove we moved the same file rather than a replacement.
    func matchesAfterRename(_ other: DiffFileVersion) -> Bool {
        identity == other.identity && type == other.type && size == other.size
            && modifiedSeconds == other.modifiedSeconds && modifiedNanoseconds == other.modifiedNanoseconds
    }
}

struct DiffRootSnapshot: Sendable {
    let requestedURL: URL
    let canonicalURL: URL
    let version: DiffFileVersion

    init(_ url: URL) throws {
        requestedURL = url.standardizedFileURL
        canonicalURL = requestedURL.resolvingSymlinksInPath().standardizedFileURL
        version = try DiffFileVersion(canonicalURL)
        guard version.isDirectory else { throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: requestedURL]) }
    }

    func validate() throws {
        guard requestedURL.resolvingSymlinksInPath().standardizedFileURL.path == canonicalURL.path,
              let current = try? DiffFileVersion(canonicalURL),
              current.isDirectory, current.identity == version.identity else {
            throw NSError(domain: "FinderX.DirectorySync", code: 1, userInfo: [
                NSURLErrorKey: requestedURL,
                NSLocalizedDescriptionKey: L("同步目录已被替换或重新指向，请重新对比。", "Sync root changed or was redirected. Compare again.")
            ])
        }
    }
}

/// Compared regular file and its parent identity, including same-folder comparisons.
struct ComparedDiffFile: Sendable {
    let parent: DiffRootSnapshot
    let version: DiffFileVersion
    let name: String

    init(_ url: URL) throws {
        parent = try DiffRootSnapshot(url.deletingLastPathComponent())
        name = url.lastPathComponent
        version = try DiffFileVersion(parent.canonicalURL.appendingPathComponent(name))
        guard version.isRegular else { throw CocoaError(.fileReadUnsupportedScheme) }
        try validate()
    }

    var url: URL { parent.canonicalURL.appendingPathComponent(name) }

    func validate() throws {
        try parent.validate()
        guard try DiffFileVersion(url) == version else {
            throw NSError(domain: "FinderX.FileDiff", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L("文件已变化，请重新对比。", "File changed; compare again."),
                NSURLErrorKey: url
            ])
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
    var leftVersion: DiffFileVersion? = nil
    var rightVersion: DiffFileVersion? = nil
}

struct DirectoryDiffSummary: Sendable {
    let entries: [DirectoryDiffEntry]
    let leftOnlyCount: Int
    let rightOnlyCount: Int
    let differentCount: Int
    let sameCount: Int
    let elapsedSeconds: TimeInterval
    var canSynchronize = false
    var leftRootSnapshot: DiffRootSnapshot? = nil
    var rightRootSnapshot: DiffRootSnapshot? = nil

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

struct SyncOperationGuard: Sendable {
    let relativePath: String
    let sourceVersion: DiffFileVersion?
    let destinationVersion: DiffFileVersion?
    // For an opaque package or type-mismatch directory replacement, recursive
    // copying is only permitted if this complete compared subtree is verified.
    var recursiveSource: [String: DiffFileVersion]? = nil
    var recursiveDestination: [String: DiffFileVersion]? = nil
}

struct SyncActionPlan {
    let mode: DirectorySyncMode
    let operations: [SyncOperationKind]
    let skippedConflictCount: Int
    var skippedSafetyCount: Int = 0
    var leftRootSnapshot: DiffRootSnapshot? = nil
    var rightRootSnapshot: DiffRootSnapshot? = nil
    var guards: [SyncOperationGuard] = []
    var comparedEntries: [DirectoryDiffEntry] = []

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
    var cancelledCount: Int = 0
    var cancelled = false
    var skippedSafetyCount: Int = 0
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
        guard !Task.isCancelled else {
            return DirectoryDiffSummary(entries: [], leftOnlyCount: 0, rightOnlyCount: 0, differentCount: 0, sameCount: 0, elapsedSeconds: 0)
        }
        let worker = Task.detached(priority: .userInitiated) {
            compareSync(leftRoot: leftRoot, rightRoot: rightRoot, options: options, onProgress: onProgress)
        }
        return await withTaskCancellationHandler(operation: {
            await worker.value
        }, onCancel: {
            worker.cancel()
        })
    }

    private struct ScannedMeta {
        let url: URL
        let isDirectory: Bool
        let size: Int64
        let modified: Date?
        let version: DiffFileVersion
    }

    private struct ScannedTree {
        let map: [String: ScannedMeta]
        let complete: Bool
    }

    private static func compareSync(
        leftRoot: URL,
        rightRoot: URL,
        options: DirectoryDiffOptions,
        onProgress: (@Sendable (DirectoryDiffProgress) -> Void)?
    ) -> DirectoryDiffSummary {
        let start = Date()
        guard let leftSnapshot = try? DiffRootSnapshot(leftRoot), let rightSnapshot = try? DiffRootSnapshot(rightRoot) else {
            return DirectoryDiffSummary(entries: [], leftOnlyCount: 0, rightOnlyCount: 0, differentCount: 0, sameCount: 0, elapsedSeconds: 0)
        }
        var lastEmit = CFAbsoluteTimeGetCurrent()

        let leftScan = scanTree(root: leftSnapshot.canonicalURL, options: options) { count, relPath, partialMap in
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
                        status: .leftOnly,
                        leftVersion: l.version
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

        let leftMap = leftScan.map
        if Task.isCancelled {
            return DirectoryDiffSummary(entries: [], leftOnlyCount: 0, rightOnlyCount: 0, differentCount: 0, sameCount: 0, elapsedSeconds: Date().timeIntervalSince(start))
        }

        let rightScan = scanTree(root: rightSnapshot.canonicalURL, options: options) { count, relPath, partialRight in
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

        let rightMap = rightScan.map
        guard !Task.isCancelled else {
            return DirectoryDiffSummary(entries: [], leftOnlyCount: 0, rightOnlyCount: 0, differentCount: 0, sameCount: 0, elapsedSeconds: Date().timeIntervalSince(start))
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
                status: status,
                leftVersion: l?.version,
                rightVersion: r?.version
            ))

            if let onProgress {
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastEmit >= 0.16 {
                    lastEmit = now
                    // Partial rows are provisional and bounded; never sort the full result
                    // set every 160ms. Final completion still returns every sorted row.
                    let partialSorted = entries.prefix(600).sorted { a, b in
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

        guard !Task.isCancelled else {
            return DirectoryDiffSummary(entries: [], leftOnlyCount: 0, rightOnlyCount: 0, differentCount: 0, sameCount: 0, elapsedSeconds: Date().timeIntervalSince(start))
        }
        entries.sort { a, b in
            if a.status.sortPriority != b.status.sortPriority {
                return a.status.sortPriority < b.status.sortPriority
            }
            return a.relativePath.localizedStandardCompare(b.relativePath) == .orderedAscending
        }

        let rootsStable = (try? DiffFileVersion(leftSnapshot.canonicalURL)) == leftSnapshot.version
            && (try? DiffFileVersion(rightSnapshot.canonicalURL)) == rightSnapshot.version
            && (try? leftSnapshot.validate()) != nil && (try? rightSnapshot.validate()) != nil
        return DirectoryDiffSummary(
            entries: entries,
            leftOnlyCount: leftOnlyCount,
            rightOnlyCount: rightOnlyCount,
            differentCount: differentCount,
            sameCount: sameCount,
            elapsedSeconds: Date().timeIntervalSince(start),
            canSynchronize: leftScan.complete && rightScan.complete && rootsStable && rootsDoNotOverlap(leftSnapshot, rightSnapshot),
            leftRootSnapshot: leftSnapshot, rightRootSnapshot: rightSnapshot
        )
    }

    private static func buildQuickSnapshot(
        leftMap: [String: ScannedMeta],
        rightMap: [String: ScannedMeta],
        start: Date,
        maxEntries: Int
    ) -> DirectoryDiffSummary {
        // A progress snapshot is only a bounded visual sample; the scan counters
        // are supplied separately. Do not union/traverse both growing full maps.
        var keys = Set(leftMap.keys.prefix(maxEntries / 2))
        keys.formUnion(rightMap.keys.prefix(maxEntries - keys.count))
        var entries: [DirectoryDiffEntry] = []
        entries.reserveCapacity(min(keys.count, maxEntries))
        var leftOnly = 0
        var rightOnly = 0
        var diff = 0
        var same = 0

        for relPath in keys {
            if Task.isCancelled { break }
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
                    status: status,
                    leftVersion: l?.version,
                    rightVersion: r?.version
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
    ) -> ScannedTree {
        let fm = FileManager.default
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = resolvedRoot.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        var enumOpts: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHiddenFiles {
            enumOpts.insert(.skipsHiddenFiles)
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        var complete = true
        guard let enumerator = fm.enumerator(at: resolvedRoot, includingPropertiesForKeys: keys, options: enumOpts,
                                             errorHandler: { _, _ in complete = false; return true }) else {
            return ScannedTree(map: [:], complete: false)
        }

        var map: [String: ScannedMeta] = [:]
        while let obj = enumerator.nextObject() as? URL {
            if Task.isCancelled { complete = false; break }
            let name = obj.lastPathComponent
            if options.ignoreCommonNoise && noiseNames.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            // Keep the lexical entry, never resolve a discovered symlink into
            // another subtree or overwrite another file through it.
            let lexical = obj.standardizedFileURL
            let path = lexical.path
            guard path.hasPrefix(prefix), path.count > prefix.count,
                  let version = try? DiffFileVersion(lexical) else { complete = false; continue }
            let vals = try? obj.resourceValues(forKeys: Set(keys))
            let isDir = version.isDirectory && (vals?.isPackage != true)
            if !version.isDirectory { enumerator.skipDescendants() }
            let relPath = String(path.dropFirst(prefix.count))
            map[relPath] = ScannedMeta(
                url: lexical,
                isDirectory: isDir,
                size: version.size,
                modified: Date(timeIntervalSince1970: Double(version.modifiedSeconds) + Double(version.modifiedNanoseconds) / 1_000_000_000),
                version: version
            )
            onItem?(map.count, relPath, map)
        }
        return ScannedTree(map: map, complete: complete)
    }

    private static func compareFiles(left: ScannedMeta, right: ScannedMeta, compareHash: Bool) -> DiffEntryStatus {
        guard left.version.syncSupported, right.version.syncSupported else {
            return .different
        }
        let sizeDiff = left.size != right.size
        let lTime = left.modified?.timeIntervalSince1970 ?? 0
        let rTime = right.modified?.timeIntervalSince1970 ?? 0
        let timeDiff = abs(lTime - rTime) > 1.5 // 1.5s tolerance for FAT/SMB/APFS timestamp rounding

        if !sizeDiff {
            if compareHash && left.version.isRegular && right.version.isRegular {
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
        while !Task.isCancelled {
            do {
                guard let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty else { break }
                hasher.update(data: data)
            } catch {
                return nil // never treat a failed read as an identical partial digest
            }
        }
        guard !Task.isCancelled else { return nil }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Sync Planning & Execution

    static func buildSyncPlan(
        entries: [DirectoryDiffEntry],
        leftRoot: URL,
        rightRoot: URL,
        mode: DirectorySyncMode,
        leftSnapshot: DiffRootSnapshot? = nil,
        rightSnapshot: DiffRootSnapshot? = nil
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

        return guardedPlan(mode: mode, operations: ops, entries: entries, skippedConflicts: skippedConflicts,
                           left: leftSnapshot ?? (try? DiffRootSnapshot(leftRoot)),
                           right: rightSnapshot ?? (try? DiffRootSnapshot(rightRoot)))
    }

    private static func rootsDoNotOverlap(_ left: DiffRootSnapshot, _ right: DiffRootSnapshot) -> Bool {
        let l = left.canonicalURL.path, r = right.canonicalURL.path
        guard left.version.identity != right.version.identity else { return false }
        return l != r && !l.hasPrefix(r + (r.hasSuffix("/") ? "" : "/"))
            && !r.hasPrefix(l + (l.hasSuffix("/") ? "" : "/"))
    }

    private static func syncError(_ message: String, at url: URL) -> NSError {
        NSError(domain: "FinderX.DirectorySync", code: 2, userInfo: [NSURLErrorKey: url, NSLocalizedDescriptionKey: message])
    }
    private static func stale(_ url: URL) -> NSError {
        syncError(L("文件或目录已变化，已保护并跳过：\(url.path)。请重新对比。",
                    "Item changed; protected and skipped: \(url.path). Compare again."), at: url)
    }

    private static func relativePath(_ url: URL, root: DiffRootSnapshot) -> String? {
        let path = url.standardizedFileURL.path
        for base in [root.canonicalURL.path, root.requestedURL.path] {
            let prefix = base.hasSuffix("/") ? base : base + "/"
            if path.hasPrefix(prefix), path.count > prefix.count {
                let relative = String(path.dropFirst(prefix.count))
                let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
                if parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) { return relative }
            }
        }
        return nil
    }

    private static func guardedPlan(mode: DirectorySyncMode, operations: [SyncOperationKind], entries: [DirectoryDiffEntry],
                                    skippedConflicts: Int, left: DiffRootSnapshot?, right: DiffRootSnapshot?) -> SyncActionPlan {
        guard let left, let right, rootsDoNotOverlap(left, right),
              (try? left.validate()) != nil, (try? right.validate()) != nil else {
            return SyncActionPlan(mode: mode, operations: [], skippedConflictCount: skippedConflicts, skippedSafetyCount: operations.count)
        }
        var byPath: [String: DirectoryDiffEntry] = [:]
        for entry in entries { byPath[entry.relativePath] = entry }
        var accepted: [(SyncOperationKind, SyncOperationGuard, Bool)] = []
        var safety = 0
        for op in operations {
            switch op {
            case .copyToRight(let source, let destination, let isDir, let bytes, let overwrite),
                 .copyToLeft(let source, let destination, let isDir, let bytes, let overwrite):
                let toRight: Bool
                if case .copyToRight = op { toRight = true } else { toRight = false }
                let sourceRoot = toRight ? left : right
                let targetRoot = toRight ? right : left
                guard let rel = relativePath(destination, root: targetRoot),
                      relativePath(source, root: sourceRoot) == rel, let entry = byPath[rel],
                      let sourceVersion = toRight ? entry.leftVersion : entry.rightVersion,
                      sourceVersion.syncSupported else { safety += 1; continue }
                let dstVersion = toRight ? entry.rightVersion : entry.leftVersion
                guard overwrite == (dstVersion != nil),
                      dstVersion?.syncSupported ?? true,
                      dstVersion?.identity != sourceVersion.identity else { safety += 1; continue }
                var check = SyncOperationGuard(relativePath: rel, sourceVersion: sourceVersion, destinationVersion: dstVersion)
                // A directory replacing a regular file must be fully staged, not
                // published empty and populated after the original is lost.
                if sourceVersion.isDirectory && (!isDir || (dstVersion != nil && dstVersion?.isDirectory == false)) {
                    var manifest: [String: DiffFileVersion] = [:]
                    for child in entries where child.relativePath.hasPrefix(rel + "/") {
                        if let version = toRight ? child.leftVersion : child.rightVersion {
                            manifest[String(child.relativePath.dropFirst(rel.count + 1))] = version
                        }
                    }
                    check.recursiveSource = manifest
                }
                let canonicalSource = sourceRoot.canonicalURL.appendingPathComponent(rel)
                let canonicalDestination = targetRoot.canonicalURL.appendingPathComponent(rel)
                let count = check.recursiveSource?.values.reduce(Int64(0)) { $0 + ($1.isRegular ? $1.size : 0) } ?? bytes
                let copy: SyncOperationKind = toRight
                    ? .copyToRight(source: canonicalSource, destination: canonicalDestination, isDirectory: isDir, bytes: count, isOverwrite: overwrite)
                    : .copyToLeft(source: canonicalSource, destination: canonicalDestination, isDirectory: isDir, bytes: count, isOverwrite: overwrite)
                accepted.append((copy, check, toRight))
            case .trashRight(let target, let bytes):
                guard let rel = relativePath(target, root: right), let entry = byPath[rel],
                      let targetVersion = entry.rightVersion, targetVersion.syncSupported else { safety += 1; continue }
                accepted.append((.trashRight(target: right.canonicalURL.appendingPathComponent(rel), bytes: bytes),
                                 SyncOperationGuard(relativePath: rel, sourceVersion: nil, destinationVersion: targetVersion), true))
            }
        }
        let recursive = accepted.filter { $0.1.recursiveSource != nil }.map { ($0.1.relativePath, $0.2) }
        accepted = accepted.filter { item in
            !recursive.contains { parent, toRight in toRight == item.2 && item.1.relativePath.hasPrefix(parent + "/") }
        }
        return SyncActionPlan(mode: mode, operations: accepted.map { $0.0 }, skippedConflictCount: skippedConflicts,
                              skippedSafetyCount: safety, leftRootSnapshot: left, rightRootSnapshot: right,
                              guards: accepted.map { $0.1 }, comparedEntries: entries)
    }

    private static func currentVersion(_ url: URL) throws -> DiffFileVersion? {
        do { return try DiffFileVersion(url) }
        catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) { return nil }
    }

    private static func validateParent(of relative: String, root: DiffRootSnapshot,
                                       known: [String: FileIdentity]) throws -> URL {
        try root.validate()
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw stale(root.requestedURL) }
        var parent = root.canonicalURL, subpath = ""
        for component in parts.dropLast() {
            subpath = subpath.isEmpty ? component : subpath + "/" + component
            parent.appendPathComponent(component, isDirectory: true)
            guard let expected = known[subpath], let version = try currentVersion(parent),
                  version.isDirectory, version.identity == expected else { throw stale(parent) }
        }
        return parent.appendingPathComponent(parts.last!)
    }

    private static func directoryManifest(at directory: URL, control: FileOperationCancellation) throws -> [String: DiffFileVersion] {
        var complete = true
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil, options: [],
                                                               errorHandler: { _, _ in complete = false; return false }) else { throw stale(directory) }
        let prefix = directory.path + "/"
        var result: [String: DiffFileVersion] = [:]
        while let url = enumerator.nextObject() as? URL {
            try control.checkCancellation()
            let version = try DiffFileVersion(url)
            guard version.syncSupported, url.path.hasPrefix(prefix) else { throw stale(url) }
            result[String(url.path.dropFirst(prefix.count))] = version
        }
        guard complete else { throw stale(directory) }
        return result
    }

    static func overwriteComparedFile(source: ComparedDiffFile, destination: ComparedDiffFile) async throws {
        let control = FileOperationCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try control.checkCancellation()
            guard source.version.identity != destination.version.identity else { throw stale(destination.url) }
            try copyItemSafely(source: source.url, destination: destination.url, isDirectory: false,
                               check: SyncOperationGuard(relativePath: destination.name, sourceVersion: source.version,
                                                         destinationVersion: destination.version),
                               control: control, validatePaths: { try source.validate(); try destination.validate() },
                               trash: { _ in throw stale(destination.url) })
            FileOperations.notifyChange(in: destination.parent.canonicalURL)
        }
        try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: {
            control.cancel()
            worker.cancel()
        })
    }

    private static func swapItems(_ one: URL, _ other: URL) throws {
        let result = one.withUnsafeFileSystemRepresentation { lhs in
            other.withUnsafeFileSystemRepresentation { rhs in
                guard let lhs, let rhs else { errno = EINVAL; return Int32(-1) }
                return renamex_np(lhs, rhs, UInt32(RENAME_SWAP))
            }
        }
        guard result == 0 else { throw fileSystemError(errno, at: other) }
    }

    /// Test injection is restricted to the final verified item; default uses
    /// the real system Trash only for an explicitly confirmed operation.
    static func executeSyncPlan(_ plan: SyncActionPlan,
                                trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) async -> SyncExecutionResult {
        if Task.isCancelled {
            return SyncExecutionResult(succeededCount: 0, failedCount: 0, firstError: nil,
                                       cancelledCount: plan.operations.count, cancelled: true, skippedSafetyCount: plan.skippedSafetyCount)
        }
        let control = FileOperationCancellation()
        let worker = Task.detached(priority: .userInitiated) { executeSyncPlanSync(plan, control: control, trash: trash) }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: {
            control.cancel()
            worker.cancel()
        })
    }

    private static func executeSyncPlanSync(_ plan: SyncActionPlan, control: FileOperationCancellation,
                                            trash: @Sendable (URL) throws -> Void) -> SyncExecutionResult {
        guard let left = plan.leftRootSnapshot, let right = plan.rightRootSnapshot,
              plan.operations.count == plan.guards.count, rootsDoNotOverlap(left, right) else {
            return SyncExecutionResult(succeededCount: 0, failedCount: plan.operations.count,
                                       firstError: L("同步计划身份无效，请重新对比。", "Invalid sync plan; compare again."),
                                       skippedSafetyCount: plan.skippedSafetyCount)
        }
        var leftDirectories: [String: FileIdentity] = [:], rightDirectories: [String: FileIdentity] = [:]
        for entry in plan.comparedEntries {
            if let version = entry.leftVersion, version.isDirectory { leftDirectories[entry.relativePath] = version.identity }
            if let version = entry.rightVersion, version.isDirectory { rightDirectories[entry.relativePath] = version.identity }
        }
        let indexed = Array(zip(plan.operations, plan.guards))
        let sorted = indexed.sorted { lhs, rhs in
            let lTrash: Bool, rTrash: Bool
            if case .trashRight = lhs.0 { lTrash = true } else { lTrash = false }
            if case .trashRight = rhs.0 { rTrash = true } else { rTrash = false }
            if lTrash != rTrash { return !lTrash }
            let ld = lhs.1.relativePath.split(separator: "/").count
            let rd = rhs.1.relativePath.split(separator: "/").count
            if ld != rd { return lTrash ? ld > rd : ld < rd }
            return lhs.1.relativePath < rhs.1.relativePath
        }
        var ok = 0, failed = 0
        var firstError: String?
        var affected = Set<URL>()
        defer { affected.forEach { FileOperations.notifyChange(in: $0) } }
        for (index, pair) in sorted.enumerated() {
            if control.isCancelled {
                return SyncExecutionResult(succeededCount: ok, failedCount: failed, firstError: firstError,
                                           cancelledCount: sorted.count - index, cancelled: true, skippedSafetyCount: plan.skippedSafetyCount)
            }
            let (op, check) = pair
            do {
                try left.validate()
                try right.validate()
                switch op {
                case .copyToRight(_, _, let isDir, _, _), .copyToLeft(_, _, let isDir, _, _):
                    let toRight: Bool
                    if case .copyToRight = op { toRight = true } else { toRight = false }
                    let sourceRoot = toRight ? left : right
                    let targetRoot = toRight ? right : left
                    let srcParents = toRight ? leftDirectories : rightDirectories
                    let dstParents = toRight ? rightDirectories : leftDirectories
                    let src = try validateParent(of: check.relativePath, root: sourceRoot, known: srcParents)
                    let dst = try validateParent(of: check.relativePath, root: targetRoot, known: dstParents)
                    try copyItemSafely(source: src, destination: dst, isDirectory: isDir, check: check,
                                       control: control, validatePaths: {
                        guard try validateParent(of: check.relativePath, root: sourceRoot, known: srcParents).path == src.path,
                              try validateParent(of: check.relativePath, root: targetRoot, known: dstParents).path == dst.path else { throw stale(dst) }
                    }, trash: trash)
                    if let version = try currentVersion(dst), version.isDirectory {
                        if toRight { rightDirectories[check.relativePath] = version.identity }
                        else { leftDirectories[check.relativePath] = version.identity }
                    }
                    affected.insert(dst.deletingLastPathComponent())
                case .trashRight:
                    let target = try validateParent(of: check.relativePath, root: right, known: rightDirectories)
                    guard let expected = check.destinationVersion, let current = try currentVersion(target),
                          current.identity == expected.identity && current.type == expected.type else { throw stale(target) }
                    if expected.isDirectory {
                        // Planned children are handled deepest-first. Hidden/ignored or
                        // newly-created children protect the containing directory.
                        guard try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty else {
                            throw syncError(L("目录仍含未确认内容，已保护：\(target.path)", "Directory contains unconfirmed items; protected: \(target.path)"), at: target)
                        }
                    } else if current != expected { throw stale(target) }
                    try trashChecked(target, expected: current, control: control, trash: trash)
                    rightDirectories.removeValue(forKey: check.relativePath)
                    affected.insert(target.deletingLastPathComponent())
                }
                ok += 1
            } catch {
                if control.isCancelled || (error as? CocoaError)?.code == .userCancelled {
                    return SyncExecutionResult(succeededCount: ok, failedCount: failed, firstError: firstError,
                                               cancelledCount: sorted.count - index, cancelled: true, skippedSafetyCount: plan.skippedSafetyCount)
                }
                failed += 1
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        return SyncExecutionResult(succeededCount: ok, failedCount: failed, firstError: firstError,
                                   skippedSafetyCount: plan.skippedSafetyCount)
    }

    private static func trashChecked(_ target: URL, expected: DiffFileVersion, control: FileOperationCancellation,
                                     trash: (URL) throws -> Void) throws {
        let stage = try makeFileStagingDirectory(in: target.deletingLastPathComponent())
        let stageIdentity = try FileIdentity(stage)
        let backup = stage.appendingPathComponent(target.lastPathComponent)
        var retain = false
        defer { if !retain, (try? FileIdentity(stage)) == stageIdentity {
            try? FileManager.default.removeItem(at: stage)
        } }
        try control.checkCancellation()
        guard (try? FileIdentity(stage)) == stageIdentity else { throw stale(stage) }
        guard try currentVersion(target) == expected else { throw stale(target) }
        try renameExclusive(target, to: backup)
        do {
            guard let moved = try currentVersion(backup), expected.matchesAfterRename(moved) else { throw stale(target) }
            if moved.isDirectory, !(try FileManager.default.contentsOfDirectory(atPath: backup.path).isEmpty) { throw stale(target) }
            try control.checkCancellation()
            try trash(backup)
            // Some trash providers may report success without moving the item.
            // Never let staging-directory cleanup become a permanent deletion.
            guard try currentVersion(backup) == nil else { throw stale(backup) }
        } catch {
            do { try renameExclusive(backup, to: target) }
            catch {
                retain = true
                throw syncError(L("原文件已保留，请检查：\(backup.path)", "Original item retained for recovery: \(backup.path)"), at: backup)
            }
            throw error
        }
    }

    private static func copyItemSafely(source: URL, destination: URL, isDirectory: Bool, check: SyncOperationGuard,
                                       control: FileOperationCancellation, validatePaths: () throws -> Void,
                                       trash: (URL) throws -> Void) throws {
        guard let expected = check.sourceVersion, try currentVersion(source) == expected,
              try currentVersion(destination) == check.destinationVersion else { throw stale(destination) }
        try validatePaths()
        try control.checkCancellation()
        if let existing = check.destinationVersion, existing.isDirectory, !expected.isDirectory {
            // Never replace a directory tree with a file when its contents were not
            // individually reviewed; keep the original intact for manual resolution.
            guard try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty else {
                throw syncError(L("文件/目录类型冲突，非空目录已保护：\(destination.path)",
                                  "File/folder type conflict; protected non-empty directory: \(destination.path)"), at: destination)
            }
        }
        let parent = destination.deletingLastPathComponent()
        let stage = try makeFileStagingDirectory(in: parent)
        let stageIdentity = try FileIdentity(stage)
        let output = stage.appendingPathComponent(destination.lastPathComponent)
        var retain = false
        defer { if !retain, (try? FileIdentity(stage)) == stageIdentity {
            try? FileManager.default.removeItem(at: stage)
        } }
        if let manifest = check.recursiveSource {
            guard try directoryManifest(at: source, control: control) == manifest else { throw stale(source) }
            try FileTransfer.copy(source, to: output, control: control, verifySource: true, progress: { _, _, _ in })
            guard try directoryManifest(at: source, control: control) == manifest else { throw stale(source) }
        } else if expected.isDirectory && isDirectory {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        } else {
            try FileTransfer.copy(source, to: output, control: control, verifySource: true, progress: { _, _, _ in })
        }
        try control.checkCancellation()
        try validatePaths()
        guard (try? FileIdentity(stage)) == stageIdentity, try currentVersion(source) == expected,
              try currentVersion(destination) == check.destinationVersion else { throw stale(destination) }
        if let existing = check.destinationVersion {
            let staged = try DiffFileVersion(output)
            try swapItems(output, destination)
            do {
                guard let old = try currentVersion(output), existing.matchesAfterRename(old),
                      let published = try currentVersion(destination), staged.matchesAfterRename(published) else { throw stale(destination) }
                if old.isDirectory && !staged.isDirectory,
                   !(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty) { throw stale(destination) }
                if old.type != staged.type {
                    try trash(output)
                    guard try currentVersion(output) == nil else { throw stale(output) }
                } else {
                    // Overwrites retain the old item until the new identity was
                    // verified. A cleanup error rolls back instead of silently dropping it.
                    try FileManager.default.removeItem(at: output)
                }
            } catch {
                // Never delete the only backup on a failed validation/publication.
                do {
                    guard let published = try currentVersion(destination), staged.matchesAfterRename(published),
                          try currentVersion(output) != nil else { throw stale(destination) }
                    try swapItems(output, destination)
                } catch {
                    retain = true
                    throw syncError(L("原文件已保留，请检查：\(output.path)", "Original item retained for recovery: \(output.path)"), at: output)
                }
                throw error
            }
        } else {
            // Atomic exclusive creation: a competing new destination cannot be overwritten.
            try renameExclusive(output, to: destination)
        }
    }

    static func copySingleEntry(_ entry: DirectoryDiffEntry, toRight: Bool, leftRoot: URL, rightRoot: URL,
                                comparedEntries: [DirectoryDiffEntry]? = nil,
                                leftSnapshot: DiffRootSnapshot? = nil, rightSnapshot: DiffRootSnapshot? = nil) async throws {
        let entries = comparedEntries ?? [entry]
        let candidates = entries.filter { candidate in
            candidate.relativePath == entry.relativePath || (entry.isDirectory && candidate.relativePath.hasPrefix(entry.relativePath + "/"))
        }
        let operations: [SyncOperationKind] = candidates.compactMap { candidate in
            guard candidate.status.isDifference, let source = toRight ? candidate.leftURL : candidate.rightURL else { return nil }
            let dst = (toRight ? rightRoot : leftRoot).appendingPathComponent(candidate.relativePath)
            let dir = toRight ? candidate.leftIsDirectory : candidate.rightIsDirectory
            let bytes = (toRight ? candidate.leftSize : candidate.rightSize) ?? 0
            let overwrite = (toRight ? candidate.rightURL : candidate.leftURL) != nil
            return toRight ? .copyToRight(source: source, destination: dst, isDirectory: dir, bytes: bytes, isOverwrite: overwrite)
                : .copyToLeft(source: source, destination: dst, isDirectory: dir, bytes: bytes, isOverwrite: overwrite)
        }
        let plan = guardedPlan(mode: toRight ? .leftToRightUpdate : .rightToLeftUpdate, operations: operations, entries: entries,
                               skippedConflicts: 0, left: leftSnapshot ?? (try? DiffRootSnapshot(leftRoot)),
                               right: rightSnapshot ?? (try? DiffRootSnapshot(rightRoot)))
        let result = await executeSyncPlan(plan)
        if result.cancelled { throw CocoaError(.userCancelled) }
        if result.failedCount > 0 || result.skippedSafetyCount > 0 || result.succeededCount == 0 {
            throw syncError(result.firstError ?? L("部分项目未通过安全检查，请重新对比。", "Items did not pass the safety check. Compare again."), at: toRight ? rightRoot : leftRoot)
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
    case tooComplex(leftLines: Int, rightLines: Int)
    case cancelled
}

enum FileDiffEngine {
    private static let maxTextDiffBytes: Int64 = 2 * 1024 * 1024 // 2 MB per file

    static func compareFiles(leftURL: URL, rightURL: URL) async -> FileDiffResult {
        guard !Task.isCancelled else { return .cancelled }
        let worker = Task.detached(priority: .userInitiated) {
            compareFilesSync(leftURL: leftURL, rightURL: rightURL)
        }
        return await withTaskCancellationHandler(operation: {
            await worker.value
        }, onCancel: {
            worker.cancel()
        })
    }

    private static func compareFilesSync(leftURL: URL, rightURL: URL) -> FileDiffResult {
        guard !Task.isCancelled else { return .cancelled }
        let leftSize = fileSize(of: leftURL)
        let rightSize = fileSize(of: rightURL)

        guard let leftHead = readHeaderSample(of: leftURL),
              let rightHead = readHeaderSample(of: rightURL) else {
            let lHash = DirectoryDiffService.sha256Hex(of: leftURL)
            let rHash = DirectoryDiffService.sha256Hex(of: rightURL)
            guard !Task.isCancelled else { return .cancelled }
            return .binary(leftSize: leftSize, rightSize: rightSize, leftSHA256: lHash, rightSHA256: rHash, isIdentical: lHash != nil && lHash == rHash)
        }

        let looksBinary = isLikelyBinary(leftHead) || isLikelyBinary(rightHead)
        if looksBinary {
            let lHash = DirectoryDiffService.sha256Hex(of: leftURL)
            let rHash = DirectoryDiffService.sha256Hex(of: rightURL)
            guard !Task.isCancelled else { return .cancelled }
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
            guard !Task.isCancelled else { return .cancelled }
            return .binary(leftSize: leftSize, rightSize: rightSize, leftSHA256: lHash, rightSHA256: rHash, isIdentical: lHash != nil && lHash == rHash)
        }

        let leftLines = splitLines(leftStr)
        let rightLines = splitLines(rightStr)
        guard !Task.isCancelled else { return .cancelled }
        let leftCount = leftLines.count, rightCount = rightLines.count
        // A byte cap alone does not bound the memory or worst-case work of a line diff.
        // Keep long, mostly-identical documents possible by trimming equal edges first.
        let limit = min(leftCount, rightCount)
        var prefix = 0
        while prefix < limit && leftLines[prefix] == rightLines[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix && leftLines[leftCount - suffix - 1] == rightLines[rightCount - suffix - 1] {
            suffix += 1
        }
        let lMiddle = leftCount - prefix - suffix, rMiddle = rightCount - prefix - suffix
        guard leftCount + rightCount <= 100_000, lMiddle * rMiddle <= 30_000_000 else {
            return .tooComplex(leftLines: leftCount, rightLines: rightCount)
        }
        guard !Task.isCancelled else { return .cancelled }
        let rows = buildAlignedRows(leftLines: leftLines, rightLines: rightLines,
                                    commonPrefix: prefix, commonSuffix: suffix)
        guard !Task.isCancelled else { return .cancelled }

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

    private static func buildAlignedRows(leftLines: [String], rightLines: [String],
                                         commonPrefix: Int, commonSuffix: Int) -> [FileDiffRow] {
        let leftMiddle = leftLines[commonPrefix..<(leftLines.count - commonSuffix)]
        let rightMiddle = rightLines[commonPrefix..<(rightLines.count - commonSuffix)]
        let diff = rightMiddle.difference(from: leftMiddle)
        var removedIndices = Set<Int>()
        var insertedIndices = Set<Int>()

        for change in diff {
            switch change {
            case .remove(let offset, _, _):
                removedIndices.insert(offset + commonPrefix)
            case .insert(let offset, _, _):
                insertedIndices.insert(offset + commonPrefix)
            }
        }

        var rows: [FileDiffRow] = []
        rows.reserveCapacity(max(leftLines.count, rightLines.count))

        var li = 0
        var ri = 0

        while li < leftLines.count || ri < rightLines.count {
            if Task.isCancelled { return [] }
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

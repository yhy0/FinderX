import Darwin
import Foundation

struct VolumeCapacityInfo: Equatable, Sendable {
    let totalBytes: Int64
    /// macOS important-usage capacity (including space the OS may reclaim).
    let availableBytes: Int64
    /// Present filesystem free blocks; do not conflate this with the OS estimate.
    let immediatelyAvailableBytes: Int64?

    init(totalBytes: Int64, availableBytes: Int64, immediatelyAvailableBytes: Int64? = nil) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.immediatelyAvailableBytes = immediatelyAvailableBytes
    }

    var usedBytes: Int64 { max(0, totalBytes - availableBytes) }
    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }

    var shortFreeText: String {
        L("\(FileItem.formattedSize(availableBytes)) 可用", "\(FileItem.formattedSize(availableBytes)) free")
    }

    var immediateFreeText: String? {
        immediatelyAvailableBytes.map {
            L("即时空闲 \(FileItem.formattedSize($0))", "Immediately free \(FileItem.formattedSize($0))")
        }
    }

    var summaryText: String {
        let headline = L(
            "卷容量：共 \(FileItem.formattedSize(totalBytes)) · 可用 \(FileItem.formattedSize(availableBytes))（系统估算，可能包含可回收空间）",
            "Volume: \(FileItem.formattedSize(totalBytes)) total · \(FileItem.formattedSize(availableBytes)) available (OS estimate, may include reclaimable space)"
        )
        return [headline, immediateFreeText].compactMap { $0 }.joined(separator: "\n")
    }

    static func resolve(totalBytes: Int64, importantAvailable: Int64?, basicAvailable: Int64?) -> VolumeCapacityInfo? {
        guard totalBytes > 0 else { return nil }
        let immediate = basicAvailable.flatMap { $0 >= 0 ? min(totalBytes, $0) : nil }
        let available: Int64
        if let important = importantAvailable, important > 0 {
            available = max(min(totalBytes, important), immediate ?? 0)
        } else if let immediate {
            // SMB/NAS/ExFAT volumes often report 0 for volumeAvailableCapacityForImportantUsage
            // while returning the real free space in volumeAvailableCapacity.
            available = immediate
        } else if let important = importantAvailable, important == 0 {
            available = 0
        } else {
            return nil
        }
        return VolumeCapacityInfo(totalBytes: totalBytes, availableBytes: available, immediatelyAvailableBytes: immediate)
    }

    static func read(for url: URL) -> VolumeCapacityInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0 else {
            return nil
        }
        return resolve(
            totalBytes: Int64(total),
            importantAvailable: values.volumeAvailableCapacityForImportantUsage,
            basicAvailable: values.volumeAvailableCapacity.map(Int64.init)
        )
    }
}

/// One metadata query at a time, scoped to the displayed directory. Every primary
/// section shares this header; expensive space-analysis report refreshes must
/// not repeatedly probe the filesystem (particularly network-mounted volumes).
struct VolumeCapacityRefreshState {
    struct Request: Equatable, Sendable {
        let directory: URL
        fileprivate let generation: UInt64
    }

    private let minimumInterval: TimeInterval
    private var generation: UInt64 = 0
    private var lastCompletedAt: TimeInterval?
    private var inFlight: Request?
    private(set) var directory: URL?
    private(set) var capacity: VolumeCapacityInfo?
    var hasCompleted: Bool { lastCompletedAt != nil }

    init(minimumInterval: TimeInterval = 15) {
        self.minimumInterval = minimumInterval
    }

    mutating func begin(for url: URL, active: Bool, now: TimeInterval) -> Request? {
        let target = url.standardizedFileURL
        if directory != target {
            directory = target
            capacity = nil
            invalidate()
        }
        guard active, inFlight == nil else { return nil }
        if let lastCompletedAt, now - lastCompletedAt < minimumInterval { return nil }
        generation &+= 1
        let request = Request(directory: target, generation: generation)
        inFlight = request
        return request
    }

    /// Keep the last known value across routine refreshes; explicit remounts or
    /// target changes can clear it before issuing a fresh request.
    mutating func invalidate(clear: Bool = false) {
        generation &+= 1
        lastCompletedAt = nil
        if clear { capacity = nil }
    }

    /// A late result must never paint the previously selected volume. An
    /// invalidated in-flight request retains its slot until it returns.
    @discardableResult
    mutating func complete(_ request: Request, capacity: VolumeCapacityInfo?, now: TimeInterval) -> Bool {
        guard inFlight == request else { return false }
        inFlight = nil
        guard request.generation == generation, request.directory == directory else { return false }
        self.capacity = capacity
        lastCompletedAt = now
        return true
    }
}

/// Exact POSIX locations used by the macOS Trash, not arbitrary folders
/// called Trash or nested .Trash. Evaluated only for detailed Space Analysis.
struct SpaceAnalysisTrashExclusion {
    let home: String
    let volume: String
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, volume: URL) {
        self.home = home.resolvingSymlinksInPath().standardizedFileURL.path
        self.volume = volume.resolvingSymlinksInPath().standardizedFileURL.path
    }
    func contains(_ path: String) -> Bool {
        func isWithin(_ root: String) -> Bool { path == root || path.hasPrefix(root + "/") }
        if isWithin(home + "/.Trash") || isWithin((volume == "/" ? "" : volume) + "/.Trashes")
            || isWithin("/System/Volumes/Data/.Trashes") { return true }
        // Typical home locations and APFS Data alias. Only the dedicated
        // user-home/volume-root component is treated as system Trash.
        let parts = path.split(separator: "/")
        if parts.count >= 3 {
            if parts[0] == "Users", parts[2] == ".Trash" { return true }
            if parts[0] == "Volumes", parts[2] == ".Trashes" { return true }
        }
        if parts.count >= 6, parts[0] == "System", parts[1] == "Volumes",
           parts[2] == "Data", parts[3] == "Users", parts[5] == ".Trash" { return true }
        return false
    }
    func excludesChild(name: String, parent: String) -> Bool {
        guard name == ".Trash" || name == ".Trashes" else { return false }
        return contains((parent == "/" ? "" : parent) + "/" + name)
    }
}

struct DirectorySpaceReport {
    enum State: Equatable {
        case complete, partial, unavailable
    }

    enum ProjectActivity: Equatable {
        case active, idle, unknown

        var badgeText: String {
            switch self {
            case .active: return L("近期活跃", "Active")
            case .idle: return L("闲置", "Idle")
            case .unknown: return L("活跃度未知", "Activity unknown")
            }
        }
    }

    enum Category: CaseIterable {
        case children, largeFiles, oldDownloads, installers, buildProducts, duplicates

        var title: String {
            switch self {
            case .children: return L("文件与目录", "Files & Folders")
            case .largeFiles: return L("大文件", "Largest Files")
            case .oldDownloads: return L("旧下载", "Older Downloads")
            case .installers: return L("旧安装包", "Older Installers")
            case .buildProducts: return L("构建产物候选", "Build Candidates")
            case .duplicates: return L("重复文件", "Duplicates")
            }
        }

        var reason: String? {
            let oldDays = AppSettings.shared.spaceOldFileDays
            let activeDays = AppSettings.shared.spaceActiveProjectDays
            switch self {
            case .children, .largeFiles: return nil
            case .duplicates: return L("按内容核验重复文件；请手动勾选，每组至少留下一个副本。", "Content-verified duplicates. Check items manually and leave at least one copy in each group.")
            case .oldDownloads:
                return L("下载目录中超过 \(oldDays) 天未修改的文件", "Files in Downloads modified over \(oldDays) days ago")
            case .installers:
                return L("超过 \(oldDays) 天未修改的磁盘映像或安装包", "Disk images or installers modified over \(oldDays) days ago")
            case .buildProducts:
                return L(
                    "与项目清单匹配的依赖或构建目录（\(activeDays) 天内有改动标记为近期活跃），请核对后处理",
                    "Dependency or build folders matched to a project manifest (modified within \(activeDays) days marked Active). Review before removing."
                )
            }
        }
    }

    struct Entry {
        let url: URL
        let isDirectory: Bool
        let isPackage: Bool
        let modified: Date?
        var identity: FileIdentity?
        var bytes: Int64? = nil
        var state: State = .complete
        var projectActivity: ProjectActivity? = nil
        var projectLastModified: Date? = nil

        var availableItem: FileItem? {
            guard let current = try? FileIdentity(url) else { return nil }
            if let identity, identity != current { return nil }
            return FileItem(url: url)
        }

        var measuredSize: String {
            guard let bytes else { return L("无法测量", "Unavailable") }
            let value = FileItem.formattedSize(bytes)
            return state == .partial ? value + "+" : value
        }

        /// Reference timestamp for age sorting/display (latest of project source modification or build folder mtime).
        var activityReferenceDate: Date? {
            projectLastModified ?? modified
        }

        func daysAgo(from now: Date = Date()) -> Int? {
            guard let date = activityReferenceDate else { return nil }
            return max(0, Calendar.current.dateComponents([.day], from: date, to: now).day ?? 0)
        }

        func buildAgeDetailText(now: Date = Date()) -> String {
            let badge = projectActivity?.badgeText ?? L("未知", "Unknown")
            guard let days = daysAgo(from: now) else { return badge }
            let ageStr = Self.formattedDaysAgo(days)
            return "\(badge) · \(ageStr)"
        }

        func buildAgeTooltipText(now: Date = Date()) -> String {
            var lines: [String] = []
            if let buildDate = modified {
                let d = max(0, Calendar.current.dateComponents([.day], from: buildDate, to: now).day ?? 0)
                lines.append(L(
                    "上次构建：\(FileItem.formattedDate(buildDate))（距今 \(d) 天）",
                    "Last build: \(FileItem.formattedDate(buildDate)) (\(d)d ago)"
                ))
            }
            if let projDate = projectLastModified {
                let d = max(0, Calendar.current.dateComponents([.day], from: projDate, to: now).day ?? 0)
                lines.append(L(
                    "项目最近改动：\(FileItem.formattedDate(projDate))（距今 \(d) 天）",
                    "Project modified: \(FileItem.formattedDate(projDate)) (\(d)d ago)"
                ))
            }
            if lines.isEmpty { return url.path }
            return lines.joined(separator: "\n")
        }

        static func formattedDaysAgo(_ days: Int) -> String {
            if days == 0 { return L("今天", "Today") }
            if days == 1 { return L("1天前", "1d ago") }
            if days < 30 { return L("\(days)天前", "\(days)d ago") }
            if days < 365 {
                let months = days / 30
                return L("\(days)天前（约\(months)个月）", "\(days)d (~\(months)mo)")
            }
            let years = days / 365
            return L("\(days)天前（约\(years)年）", "\(days)d (~\(years)yr)")
        }
    }

    struct Ranking {
        private(set) var entries: [Entry] = []
        private(set) var count = 0
        private(set) var thresholdBytes: Int64 = 0
        private static let maximumRows = 200

        var isFull: Bool { entries.count >= Self.maximumRows }

        mutating func skipBelowThreshold() {
            count += 1
        }

        mutating func append(_ entry: Entry) {
            count += 1
            if entries.count >= Self.maximumRows && (entry.bytes ?? 0) < thresholdBytes {
                return
            }
            entries.append(entry)
            if entries.count >= Self.maximumRows * 2 { finish() }
        }

        mutating func merge(_ other: Ranking) {
            count += other.count
            entries.append(contentsOf: other.entries)
            if entries.count >= Self.maximumRows * 2 { finish() }
        }

        mutating func finish(captureIdentity: Bool = false) {
            entries.sort {
                if $0.bytes == $1.bytes {
                    return $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
                }
                return ($0.bytes ?? -1) > ($1.bytes ?? -1)
            }
            if entries.count > Self.maximumRows { entries.removeLast(entries.count - Self.maximumRows) }
            if entries.count >= Self.maximumRows {
                thresholdBytes = entries.last?.bytes ?? 0
            }
            if captureIdentity {
                for index in entries.indices where entries[index].identity == nil && entries[index].state != .unavailable {
                    entries[index].identity = try? FileIdentity(entries[index].url)
                }
            }
        }

        mutating func removeEntries(matching removedPaths: Set<String>) {
            guard !removedPaths.isEmpty else { return }
            let before = entries.count
            entries.removeAll { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: removedPaths) }
            let delta = before - entries.count
            if delta > 0 {
                count = max(0, count - delta)
                thresholdBytes = entries.count >= Self.maximumRows ? (entries.last?.bytes ?? 0) : 0
            }
        }
    }

    /// Exact logical file totals originating from the final directory walk.
    /// Space Analysis's `bytes` and rankings measure allocated blocks instead.
    /// Only these explicitly measured logical values may warm the list cache.
    struct LogicalFolderSizeSeed {
        let url: URL
        let bytes: Int64
        let modified: Date
    }

    let root: URL
    var bytes: Int64 = 0
    var logicalFolderSizeSeeds: [LogicalFolderSizeSeed] = []
    var files = 0
    var excludedVolumes = 0
    var excludedTrash = false
    var errors = 0
    var state: State = .complete
    var rankings: [Category: Ranking] = [:]
    var directFiles: [Entry] = []
    var treeIndex: SpaceSubtreeIndex? = nil

    var sizeText: String {
        if state == .unavailable { return L("无法测量", "Unavailable") }
        let number = FileItem.formattedSize(bytes)
        return state == .partial ? L("至少 \(number)", "At least \(number)") : number
    }

    func ranking(_ category: Category) -> Ranking { rankings[category] ?? Ranking() }

    static func canonicalRemovalPaths(for urls: [URL]) -> Set<String> {
        var paths = Set<String>()
        paths.reserveCapacity(urls.count * 2)
        for url in urls {
            paths.insert(url.standardizedFileURL.path)
            paths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
        }
        return paths
    }

    static func matchesRemoved(_ url: URL, removedPaths: Set<String>) -> Bool {
        guard !removedPaths.isEmpty else { return false }
        let stdPath = url.standardizedFileURL.path
        let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        for removed in removedPaths {
            let prefix = removed == "/" ? "/" : removed + "/"
            if stdPath == removed || stdPath.hasPrefix(prefix) || resolvedPath == removed || resolvedPath.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    mutating func removeTrashed(paths removedPaths: Set<String>) {
        guard !removedPaths.isEmpty else { return }
        // A post-scan removal adjusts allocated estimates, not the exact
        // logical totals. Never publish those now-obsolete logical seeds.
        logicalFolderSizeSeeds.removeAll()
        var removedBytes: Int64 = 0
        var seenRemoved = Set<String>()
        for category in Category.allCases {
            if let existing = rankings[category] {
                for entry in existing.entries where Self.matchesRemoved(entry.url, removedPaths: removedPaths) {
                    let key = entry.url.standardizedFileURL.path
                    if seenRemoved.insert(key).inserted {
                        removedBytes += max(0, entry.bytes ?? 0)
                    }
                }
            }
            rankings[category]?.removeEntries(matching: removedPaths)
        }
        directFiles.removeAll { Self.matchesRemoved($0.url, removedPaths: removedPaths) }
        if removedBytes > 0 {
            bytes = max(0, bytes - removedBytes)
        }
    }

    var summary: String {
        if state == .unavailable { return L("此目录无法读取", "This folder could not be read") }
        var parts = [sizeText, L("\(files) 个文件", "\(files) files")]
        if state == .partial { parts.append(L("部分测量", "Partial measurement")) }
        if errors > 0 { parts.append(L("\(errors) 项无法读取或测量", "\(errors) unreadable or unmeasurable")) }
        if excludedVolumes > 0 {
            parts.append(L("跳过 \(excludedVolumes) 个其他卷", "Skipped \(excludedVolumes) other volumes"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Thread-safe compact in-memory directory tree populated incrementally during a space scan.
/// Caps indexed depth and node count to keep memory footprint tiny even across millions of files,
/// while still aggregating exact byte/file totals into the nearest indexed ancestor.
final class SpaceSubtreeIndex: @unchecked Sendable {
    static let maxIndexedDepth = 10
    static let maxIndexedNodes = 120_000
    /// Protect navigation into root-level folders from a deep branch that
    /// reaches the memory cap before a later sibling has even been opened.
    static let shallowNodeReserve = 4096

    private struct CompactNode {
        let name: String
        let parentIndex: Int32
        var firstChild: Int32 = -1
        var nextSibling: Int32 = -1
        let isPackage: Bool
        let modifiedSec: Int64
        var bytes: Int64 = 0
        var files: Int32 = 0
        var errors: Int32 = 0
        var excludedVolumes: Int32 = 0
        var state: DirectorySpaceReport.State = .partial
        var isDeleted: Bool = false
        /// Aggregate bytes may be exact even when one or more immediate
        /// directories could not be represented in the compact index.
        var directChildrenOmitted: Bool = false
    }

    let rootPath: String
    private let maximumNodes: Int
    private let shallowReserve: Int
    private let lock = NSLock()
    private var nodes: [CompactNode] = []
    private var rootLargeFiles: [DirectorySpaceReport.Entry] = []
    private var rootOldDownloads: [DirectorySpaceReport.Entry] = []
    private var rootInstallers: [DirectorySpaceReport.Entry] = []
    private var rootBuildProducts: [DirectorySpaceReport.Entry] = []
    private var trashedPaths: Set<String> = []

    init(rootPath: String,
         maximumNodes: Int = SpaceSubtreeIndex.maxIndexedNodes,
         shallowReserve: Int = SpaceSubtreeIndex.shallowNodeReserve) {
        self.rootPath = rootPath
        self.maximumNodes = max(1, maximumNodes)
        self.shallowReserve = min(max(0, shallowReserve), max(0, maximumNodes - 1))
        self.nodes.reserveCapacity(min(4096, self.maximumNodes))
    }

    func registerRoot(
        modifiedSec: Int64,
        childDirs: [(path: String, name: String, isPackage: Bool, modifiedSec: Int64)],
        bytes: Int64,
        files: Int,
        errors: Int,
        excludedVolumes: Int
    ) -> [Int32] {
        lock.lock()
        nodes.removeAll(keepingCapacity: true)

        let rootName = (rootPath as NSString).lastPathComponent
        nodes.append(CompactNode(
            name: rootName,
            parentIndex: -1,
            isPackage: false,
            modifiedSec: modifiedSec,
            bytes: bytes,
            files: Int32(min(Int64(Int32.max), Int64(files))),
            errors: Int32(min(Int64(Int32.max), Int64(errors))),
            excludedVolumes: Int32(min(Int64(Int32.max), Int64(excludedVolumes))),
            state: .partial
        ))

        var childIndices: [Int32] = []
        childIndices.reserveCapacity(childDirs.count)
        for child in childDirs {
            if nodes.count >= maximumNodes {
                nodes[0].directChildrenOmitted = true
                childIndices.append(0)
                continue
            }
            let idx = Int32(nodes.count)
            var node = CompactNode(
                name: child.name,
                parentIndex: 0,
                isPackage: child.isPackage,
                modifiedSec: child.modifiedSec,
                state: .partial
            )
            node.nextSibling = nodes[0].firstChild
            nodes[0].firstChild = idx
            nodes.append(node)
            childIndices.append(idx)
        }
        lock.unlock()
        return childIndices
    }

    func addChildNode(
        parentIndex: Int32,
        path: String,
        name: String,
        isPackage: Bool,
        modifiedSec: Int64,
        depth: Int
    ) -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        guard parentIndex >= 0, Int(parentIndex) < nodes.count,
              !nodes[Int(parentIndex)].isDeleted else {
            return nil
        }
        // Depth 1 is registered up front; reserve slots for depth 2 so a
        // huge sibling subtree cannot hide the contents of e.g. ~/Library
        // or ~/.local after their aggregate totals have been measured.
        let budget = depth <= 2 ? maximumNodes : maximumNodes - shallowReserve
        guard nodes.count < budget else {
            nodes[Int(parentIndex)].directChildrenOmitted = true
            return nil
        }
        let idx = Int32(nodes.count)
        var node = CompactNode(
            name: name,
            parentIndex: parentIndex,
            isPackage: isPackage,
            modifiedSec: modifiedSec,
            state: .partial
        )
        node.nextSibling = nodes[Int(parentIndex)].firstChild
        nodes[Int(parentIndex)].firstChild = idx
        nodes.append(node)
        return idx
    }

    /// A policy limit (depth, package or build-index granularity) is
    /// distinct from unreadable I/O. Keep the measured aggregate, but refuse
    /// to materialize an apparently complete direct-child report from it.
    func markDirectChildrenOmitted(nodeIndex: Int32) {
        lock.withLock {
            guard nodeIndex >= 0, Int(nodeIndex) < nodes.count,
                  !nodes[Int(nodeIndex)].isDeleted else { return }
            nodes[Int(nodeIndex)].directChildrenOmitted = true
        }
    }

    func recordDirectoryStats(
        nodeIndex: Int32,
        deltaBytes: Int64,
        deltaFiles: Int,
        deltaErrors: Int,
        deltaExcluded: Int,
        markUnavailable: Bool
    ) {
        lock.lock()
        guard nodeIndex >= 0, Int(nodeIndex) < nodes.count else {
            lock.unlock()
            return
        }
        if markUnavailable {
            nodes[Int(nodeIndex)].state = .unavailable
        }
        if deltaBytes > 0 || deltaFiles > 0 || deltaErrors > 0 || deltaExcluded > 0 {
            var cursor = nodeIndex
            while cursor >= 0 && Int(cursor) < nodes.count {
                nodes[Int(cursor)].bytes += deltaBytes
                if deltaFiles > 0 {
                    nodes[Int(cursor)].files = Int32(min(Int64(Int32.max), Int64(nodes[Int(cursor)].files) + Int64(deltaFiles)))
                }
                if deltaErrors > 0 {
                    nodes[Int(cursor)].errors = Int32(min(Int64(Int32.max), Int64(nodes[Int(cursor)].errors) + Int64(deltaErrors)))
                }
                if deltaExcluded > 0 {
                    nodes[Int(cursor)].excludedVolumes = Int32(min(Int64(Int32.max), Int64(nodes[Int(cursor)].excludedVolumes) + Int64(deltaExcluded)))
                }
                cursor = nodes[Int(cursor)].parentIndex
            }
        }
        lock.unlock()
    }

    func markSubtreeComplete(nodeIndex: Int32, state: DirectorySpaceReport.State) {
        lock.lock()
        if nodeIndex >= 0, Int(nodeIndex) < nodes.count, nodes[Int(nodeIndex)].state != .unavailable {
            nodes[Int(nodeIndex)].state = state
        }
        lock.unlock()
    }

    func updateLiveRankings(
        largeFiles: [DirectorySpaceReport.Entry],
        oldDownloads: [DirectorySpaceReport.Entry],
        installers: [DirectorySpaceReport.Entry],
        buildProducts: [DirectorySpaceReport.Entry]
    ) {
        lock.lock()
        if trashedPaths.isEmpty {
            self.rootLargeFiles = largeFiles
            self.rootOldDownloads = oldDownloads
            self.rootInstallers = installers
            self.rootBuildProducts = buildProducts
        } else {
            let trashed = self.trashedPaths
            self.rootLargeFiles = largeFiles.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
            self.rootOldDownloads = oldDownloads.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
            self.rootInstallers = installers.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
            self.rootBuildProducts = buildProducts.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
        }
        lock.unlock()
    }

    func finalize(
        rootState: DirectorySpaceReport.State,
        completeEnumeration: Bool = true,
        largeFiles: [DirectorySpaceReport.Entry],
        oldDownloads: [DirectorySpaceReport.Entry],
        installers: [DirectorySpaceReport.Entry],
        buildProducts: [DirectorySpaceReport.Entry]
    ) {
        lock.lock()
        if trashedPaths.isEmpty {
            self.rootLargeFiles = largeFiles
            self.rootOldDownloads = oldDownloads
            self.rootInstallers = installers
            self.rootBuildProducts = buildProducts
        } else {
            let trashed = self.trashedPaths
            self.rootLargeFiles = largeFiles.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
            self.rootOldDownloads = oldDownloads.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
            self.rootInstallers = installers.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
            self.rootBuildProducts = buildProducts.filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashed) }
        }
        if completeEnumeration {
            for i in nodes.indices where !nodes[i].isDeleted && nodes[i].state == .partial {
                nodes[i].state = nodes[i].errors > 0 ? .partial : .complete
            }
        }
        if !nodes.isEmpty {
            nodes[0].state = rootState
        }
        lock.unlock()
    }

    func currentTrashedPaths() -> Set<String> {
        lock.lock()
        let snapshot = trashedPaths
        lock.unlock()
        return snapshot
    }

    private func relativeComponents(for canonicalPath: String) -> [Substring]? {
        if canonicalPath == rootPath { return [] }
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        guard canonicalPath.hasPrefix(prefix) else { return nil }
        return canonicalPath.dropFirst(prefix.count).split(separator: "/")
    }

    /// Walks the compact parent/child/sibling tree by path components (depth <= maxIndexedDepth),
    /// eliminating the O(N) full-path String dictionary overhead (~35-50 MB on large scans).
    private func findNodeIndexLocked(for canonicalPath: String) -> Int32? {
        guard !nodes.isEmpty, let components = relativeComponents(for: canonicalPath) else {
            return nil
        }
        var current: Int32 = 0
        for comp in components {
            var childIdx = nodes[Int(current)].firstChild
            var matched: Int32 = -1
            while childIdx >= 0 && Int(childIdx) < nodes.count {
                let c = nodes[Int(childIdx)]
                if !c.isDeleted && c.name == comp {
                    matched = childIdx
                    break
                }
                childIdx = c.nextSibling
            }
            if matched < 0 { return nil }
            current = matched
        }
        return nodes[Int(current)].isDeleted ? nil : current
    }

    private func findNearestAncestorLocked(for canonicalPath: String) -> Int32? {
        guard !nodes.isEmpty, !nodes[0].isDeleted, let components = relativeComponents(for: canonicalPath) else {
            return nil
        }
        var current: Int32 = 0
        for comp in components {
            var childIdx = nodes[Int(current)].firstChild
            var matched: Int32 = -1
            while childIdx >= 0 && Int(childIdx) < nodes.count {
                let c = nodes[Int(childIdx)]
                if !c.isDeleted && c.name == comp {
                    matched = childIdx
                    break
                }
                childIdx = c.nextSibling
            }
            if matched < 0 { break }
            current = matched
        }
        return current
    }

    private func markSubtreeDeletedLocked(nodeIndex: Int32) {
        var stack: [Int32] = [nodeIndex]
        while let idx = stack.popLast() {
            guard idx >= 0 && Int(idx) < nodes.count else { continue }
            nodes[Int(idx)].isDeleted = true
            var child = nodes[Int(idx)].firstChild
            while child >= 0 && Int(child) < nodes.count {
                if !nodes[Int(child)].isDeleted {
                    stack.append(child)
                }
                child = nodes[Int(child)].nextSibling
            }
        }
    }

    /// Removes trashed URLs in-place from the cached tree and subtracts their size from all ancestors
    /// so the user can keep browsing and cleaning without triggering a full rescan.
    func removeTrashed(urls: [URL], preResolvedPaths: Set<String> = []) {
        guard !urls.isEmpty || !preResolvedPaths.isEmpty else { return }
        let removedPaths = preResolvedPaths.union(DirectorySpaceReport.canonicalRemovalPaths(for: urls))
        lock.lock()
        trashedPaths.formUnion(removedPaths)
        var deductedPaths = Set<String>()
        for path in removedPaths {
            var deltaBytes: Int64 = 0
            var deltaFiles = 0
            var startParentIndex: Int32 = -1

            if let removedIdx = findNodeIndexLocked(for: path) {
                deductedPaths.insert(path)
                deltaBytes = nodes[Int(removedIdx)].bytes
                deltaFiles = Int(nodes[Int(removedIdx)].files)
                startParentIndex = nodes[Int(removedIdx)].parentIndex
                markSubtreeDeletedLocked(nodeIndex: removedIdx)
            } else if let foundParentIdx = findNearestAncestorLocked(for: path) {
                // Deep unindexed file (> maxIndexedDepth): deduct from nearest indexed ancestor.
                let match = rootLargeFiles.first(where: { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: [path]) })
                    ?? rootOldDownloads.first(where: { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: [path]) })
                    ?? rootInstallers.first(where: { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: [path]) })
                    ?? rootBuildProducts.first(where: { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: [path]) })
                let canonicalKey = match?.url.standardizedFileURL.path ?? path
                if deductedPaths.insert(canonicalKey).inserted {
                    startParentIndex = foundParentIdx
                    deltaFiles = 1
                    deltaBytes = match?.bytes ?? 0
                }
            }

            if deltaBytes > 0 || deltaFiles > 0 {
                var cursor = startParentIndex
                while cursor >= 0 && Int(cursor) < nodes.count {
                    nodes[Int(cursor)].bytes = max(0, nodes[Int(cursor)].bytes - deltaBytes)
                    nodes[Int(cursor)].files = Int32(max(0, Int(nodes[Int(cursor)].files) - deltaFiles))
                    cursor = nodes[Int(cursor)].parentIndex
                }
            }
        }
        let allTrashed = self.trashedPaths
        rootLargeFiles.removeAll { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: allTrashed) }
        rootOldDownloads.removeAll { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: allTrashed) }
        rootInstallers.removeAll { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: allTrashed) }
        rootBuildProducts.removeAll { DirectorySpaceReport.matchesRemoved($0.url, removedPaths: allTrashed) }
        lock.unlock()
    }

    func contains(_ targetURL: URL) -> Bool {
        let canonicalPath = targetURL.resolvingSymlinksInPath().standardizedFileURL.path
        if canonicalPath == rootPath { return true }
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        return canonicalPath.hasPrefix(prefix)
    }

    func report(for targetURL: URL, captureIdentity: Bool = true, control: FileOperationCancellation? = nil) -> DirectorySpaceReport? {
        guard control?.isCancelled != true else { return nil }
        let canonicalPath = targetURL.resolvingSymlinksInPath().standardizedFileURL.path

        lock.lock()
        guard let nodeIdx = findNodeIndexLocked(for: canonicalPath) else {
            lock.unlock()
            return nil
        }
        let node = nodes[Int(nodeIdx)]
        guard !node.directChildrenOmitted else {
            lock.unlock()
            // The caller already has a scoped scan fallback. Never show a
            // lone tiny direct file against an accurately measured huge size.
            return nil
        }
        var childDirs: [(name: String, isPackage: Bool, modifiedSec: Int64, bytes: Int64, state: DirectorySpaceReport.State)] = []
        var childIdx = node.firstChild
        while childIdx >= 0 && Int(childIdx) < nodes.count {
            let c = nodes[Int(childIdx)]
            if !c.isDeleted {
                childDirs.append((c.name, c.isPackage, c.modifiedSec, c.bytes, c.state))
            }
            childIdx = c.nextSibling
        }
        let largeSnapshot = rootLargeFiles
        let oldDlSnapshot = rootOldDownloads
        let instSnapshot = rootInstallers
        let buildsSnapshot = rootBuildProducts
        let trashedSnapshot = trashedPaths
        lock.unlock()

        var report = DirectorySpaceReport(root: targetURL.standardizedFileURL)
        report.bytes = node.bytes
        report.files = Int(node.files)
        report.errors = Int(node.errors)
        report.excludedVolumes = Int(node.excludedVolumes)
        report.state = node.state
        report.treeIndex = self

        let directFiles = Self.readDirectRegularFiles(in: canonicalPath, captureIdentity: captureIdentity, control: control)
            .filter { !DirectorySpaceReport.matchesRemoved($0.url, removedPaths: trashedSnapshot) }
        guard control?.isCancelled != true else { return nil }
        report.directFiles = directFiles.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }

        var childrenRanking = DirectorySpaceReport.Ranking()
        for child in childDirs {
            guard control?.isCancelled != true else { return nil }
            let childPath = canonicalPath == "/" ? "/" + child.name : canonicalPath + "/" + child.name
            let childURL = URL(fileURLWithPath: childPath)
            if DirectorySpaceReport.matchesRemoved(childURL, removedPaths: trashedSnapshot) { continue }
            childrenRanking.append(DirectorySpaceReport.Entry(
                url: childURL,
                isDirectory: true,
                isPackage: child.isPackage,
                modified: Date(timeIntervalSince1970: TimeInterval(child.modifiedSec)),
                identity: nil,
                bytes: child.state == .unavailable ? nil : child.bytes,
                state: child.state
            ))
        }
        for file in directFiles {
            childrenRanking.append(file)
        }
        childrenRanking.finish(captureIdentity: captureIdentity)
        report.rankings[.children] = childrenRanking

        let prefix = canonicalPath == "/" ? "/" : canonicalPath + "/"
        func isInside(_ entry: DirectorySpaceReport.Entry) -> Bool {
            let p = entry.url.path
            guard p != canonicalPath && p.hasPrefix(prefix) else { return false }
            return !DirectorySpaceReport.matchesRemoved(entry.url, removedPaths: trashedSnapshot)
        }

        var large = DirectorySpaceReport.Ranking()
        var seenLarge = Set<String>()
        for entry in largeSnapshot where isInside(entry) {
            if seenLarge.insert(entry.url.path).inserted { large.append(entry) }
        }
        for file in directFiles {
            if seenLarge.insert(file.url.path).inserted { large.append(file) }
        }
        large.finish(captureIdentity: captureIdentity)
        report.rankings[.largeFiles] = large

        var oldDl = DirectorySpaceReport.Ranking()
        for entry in oldDlSnapshot where isInside(entry) { oldDl.append(entry) }
        oldDl.finish(captureIdentity: captureIdentity)
        report.rankings[.oldDownloads] = oldDl

        var inst = DirectorySpaceReport.Ranking()
        for entry in instSnapshot where isInside(entry) { inst.append(entry) }
        inst.finish(captureIdentity: captureIdentity)
        report.rankings[.installers] = inst

        var builds = DirectorySpaceReport.Ranking()
        for entry in buildsSnapshot where isInside(entry) { builds.append(entry) }
        builds.finish(captureIdentity: captureIdentity)
        report.rankings[.buildProducts] = builds

        return report
    }

    private static func readDirectRegularFiles(in dirPath: String, captureIdentity: Bool, control: FileOperationCancellation? = nil) -> [DirectorySpaceReport.Entry] {
        guard let dir = opendir(dirPath) else { return [] }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        var entries: [DirectorySpaceReport.Entry] = []
        var minBytes: Int64 = 0

        while control?.isCancelled != true, let ent = readdir(dir) {
            let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." || ent.pointee.d_type == DT_LNK { continue }
            var st = stat()
            if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
            if (st.st_mode & S_IFMT) != S_IFREG { continue }
            let bytes = Int64(st.st_blocks) * 512
            if entries.count < 200 || bytes > minBytes {
                let filePath = dirPath == "/" ? "/" + name : dirPath + "/" + name
                entries.append(DirectorySpaceReport.Entry(
                    url: URL(fileURLWithPath: filePath),
                    isDirectory: false,
                    isPackage: false,
                    modified: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)),
                    identity: captureIdentity ? FileIdentity(st) : nil,
                    bytes: bytes,
                    state: .complete
                ))
                if entries.count >= 400 {
                    entries.sort { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
                    entries.removeLast(entries.count - 200)
                    minBytes = entries.last?.bytes ?? 0
                }
            }
        }
        if entries.count > 200 {
            entries.sort { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            entries.removeLast(entries.count - 200)
        }
        return entries
    }
}

/// High-throughput multi-core POSIX (`opendir` + `readdir` + `fstatat`) directory space scanner.
/// Runs with thermal-friendly concurrency on `.utility` QoS, caches the scanned directory tree
/// for instant 0ms drill-down, and skips APFS duplicate mounts (`/System/Volumes`) on `/`.
enum DirectorySpaceScanner {
    private static let queue = DispatchQueue(label: "com.FinderX.directory-space", qos: .utility, attributes: .concurrent)
    private static let buildFolderNames: Set<String> = [
        ".build", "target", "node_modules", ".next", ".nuxt", ".turbo", "dist",
        ".venv", "venv", "__pycache__", ".pytest_cache", "build", "Pods", "DerivedData"
    ]
    private static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg"]

    struct Progress {
        let files: Int
        let bytes: Int64
        let snapshot: DirectorySpaceReport?
        let liveTree: SpaceSubtreeIndex?

        init(files: Int, bytes: Int64, snapshot: DirectorySpaceReport? = nil, liveTree: SpaceSubtreeIndex? = nil) {
            self.files = files
            self.bytes = bytes
            self.snapshot = snapshot
            self.liveTree = liveTree
        }
    }

    static func start(
        in root: URL, control: FileOperationCancellation,
        progress: @escaping @MainActor (Progress) -> Void,
        completion: @escaping @MainActor (DirectorySpaceReport) -> Void
    ) {
        let oldDays = AppSettings.shared.spaceOldFileDays
        let activeDays = AppSettings.shared.spaceActiveProjectDays
        let startedAt = ProcessInfo.processInfo.systemUptime
        let startMemMB = DebugLog.isEnabled ? DebugLog.currentFootprintMB() : 0
        DebugLog.info("SpaceScan", "Starting space scan at \(root.path)")
        queue.async {
            let report = HeavyScanCoordinator.shared.run(name: "SpaceScan(\(root.path))", control: control) {
                scan(root, control: control, oldFileDays: oldDays, activeProjectDays: activeDays, progress: { update in
                    DispatchQueue.main.async { if !control.isCancelled { progress(update) } }
                })
            }
            guard let report else { return }
            DispatchQueue.main.async {
                if !control.isCancelled {
                    if DebugLog.isEnabled {
                        let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
                        let endMemMB = DebugLog.currentFootprintMB()
                        DebugLog.info("SpaceScan", "Finished space scan at \(root.path): state=\(report.state), files=\(report.files), bytes=\(report.bytes), errors=\(report.errors), elapsed=\(elapsedMs)ms, mem=\(DebugLog.formatMemDelta(startMB: startMemMB, endMB: endMemMB))")
                    }
                    completion(report)
                }
            }
        }
    }

    private struct DirectChild {
        let path: String
        let name: String
        let statInfo: stat
        let isDirectory: Bool
        let isPackage: Bool
        let unreadable: Bool
    }

    private struct SubtreeResult {
        var childEntry: DirectorySpaceReport.Entry
        var bytes: Int64 = 0
        // Only accumulated in detailed scans; nil means logical overflow.
        var logicalBytes: Int64? = 0
        var files: Int = 0
        var excludedVolumes: Int = 0
        var excludedTrash = false
        var errors: Int = 0
        var largeFiles = DirectorySpaceReport.Ranking()
        var oldDownloads = DirectorySpaceReport.Ranking()
        var installers = DirectorySpaceReport.Ranking()
        var buildProducts = DirectorySpaceReport.Ranking()
    }

    private final class ScanAccumulator: @unchecked Sendable {
        let lock = NSLock()
        let root: URL
        var files: Int = 0
        var bytes: Int64 = 0
        var visited: Int = 0
        var limited: Bool = false
        let scanStartTime: TimeInterval = ProcessInfo.processInfo.systemUptime
        var lastProgressUpdate: TimeInterval = ProcessInfo.processInfo.systemUptime
        var lastSnapshotUpdate: TimeInterval = 0
        let entryLimit: Int?
        let detailed: Bool
        let reportProgress: Bool
        let liveTree: SpaceSubtreeIndex?
        let progress: (Progress) -> Void

        // Live streaming state (protected by `lock`)
        var staticTopChildren: [DirectorySpaceReport.Entry] = []
        var dirChildEntries: [DirectorySpaceReport.Entry] = []
        var baseLargeFiles = DirectorySpaceReport.Ranking()
        var baseOldDownloads = DirectorySpaceReport.Ranking()
        var baseInstallers = DirectorySpaceReport.Ranking()
        var childLargeFiles: [DirectorySpaceReport.Ranking] = []
        var childOldDownloads: [DirectorySpaceReport.Ranking] = []
        var childInstallers: [DirectorySpaceReport.Ranking] = []
        var childBuildProducts: [DirectorySpaceReport.Ranking] = []

        init(
            root: URL,
            entryLimit: Int?,
            detailed: Bool,
            reportProgress: Bool = false,
            liveTree: SpaceSubtreeIndex? = nil,
            progress: @escaping (Progress) -> Void
        ) {
            self.root = root
            self.entryLimit = entryLimit
            self.detailed = detailed
            self.reportProgress = reportProgress
            self.liveTree = liveTree
            self.progress = progress
        }

        func configureLiveState(
            staticTopChildren: [DirectorySpaceReport.Entry],
            dirChildEntries: [DirectorySpaceReport.Entry],
            baseLargeFiles: DirectorySpaceReport.Ranking,
            baseOldDownloads: DirectorySpaceReport.Ranking,
            baseInstallers: DirectorySpaceReport.Ranking
        ) {
            var initialProgress: Progress?
            lock.lock()
            self.staticTopChildren = staticTopChildren
            self.dirChildEntries = dirChildEntries
            self.baseLargeFiles = baseLargeFiles
            self.baseOldDownloads = baseOldDownloads
            self.baseInstallers = baseInstallers
            let count = dirChildEntries.count
            self.childLargeFiles = Array(repeating: .init(), count: count)
            self.childOldDownloads = Array(repeating: .init(), count: count)
            self.childInstallers = Array(repeating: .init(), count: count)
            self.childBuildProducts = Array(repeating: .init(), count: count)
            if detailed && (!staticTopChildren.isEmpty || !dirChildEntries.isEmpty) {
                lastSnapshotUpdate = ProcessInfo.processInfo.systemUptime
                lastProgressUpdate = lastSnapshotUpdate
                let snap = buildSnapshotLocked()
                initialProgress = Progress(files: files, bytes: bytes, snapshot: snap, liveTree: liveTree)
            }
            lock.unlock()
            if let initialProgress { progress(initialProgress) }
        }

        func addBatch(childIndex: Int? = nil, files deltaFiles: Int, bytes deltaBytes: Int64, visited deltaVisited: Int) -> Bool {
            lock.lock()
            files += deltaFiles
            bytes += deltaBytes
            visited += deltaVisited
            if let idx = childIndex, dirChildEntries.indices.contains(idx), deltaBytes > 0 {
                dirChildEntries[idx].bytes = (dirChildEntries[idx].bytes ?? 0) + deltaBytes
            }
            if let limit = entryLimit, visited >= limit {
                limited = true
            }
            let isLimited = limited
            var emitProgress: Progress?
            if detailed {
                let now = ProcessInfo.processInfo.systemUptime
                let snapshotInterval: TimeInterval = (now - scanStartTime) < 3.0 ? 0.5 : 1.2
                if now - lastSnapshotUpdate >= snapshotInterval {
                    lastSnapshotUpdate = now
                    lastProgressUpdate = now
                    let snap = buildSnapshotLocked()
                    emitProgress = Progress(files: files, bytes: bytes, snapshot: snap, liveTree: liveTree)
                } else if now - lastProgressUpdate >= 0.20 {
                    lastProgressUpdate = now
                    emitProgress = Progress(files: files, bytes: bytes, snapshot: nil, liveTree: liveTree)
                }
            } else if reportProgress {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastProgressUpdate >= 0.22 {
                    lastProgressUpdate = now
                    emitProgress = Progress(files: files, bytes: bytes, snapshot: nil)
                }
            }
            lock.unlock()
            if let emitProgress { progress(emitProgress) }
            return isLimited
        }

        func updateSubtreeLiveRankings(
            childIndex: Int,
            largeFiles: DirectorySpaceReport.Ranking,
            oldDownloads: DirectorySpaceReport.Ranking,
            installers: DirectorySpaceReport.Ranking,
            buildProducts: [DirectorySpaceReport.Entry]
        ) {
            guard detailed else { return }
            lock.lock()
            if childLargeFiles.indices.contains(childIndex) {
                childLargeFiles[childIndex] = largeFiles
                childOldDownloads[childIndex] = oldDownloads
                childInstallers[childIndex] = installers
                var builds = DirectorySpaceReport.Ranking()
                for entry in buildProducts { builds.append(entry) }
                childBuildProducts[childIndex] = builds
            }
            lock.unlock()
        }

        func completeSubtree(childIndex: Int, result: SubtreeResult) {
            guard detailed else { return }
            var emitProgress: Progress?
            lock.lock()
            if dirChildEntries.indices.contains(childIndex) {
                dirChildEntries[childIndex] = result.childEntry
                childLargeFiles[childIndex] = result.largeFiles
                childOldDownloads[childIndex] = result.oldDownloads
                childInstallers[childIndex] = result.installers
                childBuildProducts[childIndex] = result.buildProducts
            }
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastSnapshotUpdate >= 0.15 {
                lastSnapshotUpdate = now
                lastProgressUpdate = now
                let snap = buildSnapshotLocked()
                emitProgress = Progress(files: files, bytes: bytes, snapshot: snap, liveTree: liveTree)
            }
            lock.unlock()
            if let emitProgress { progress(emitProgress) }
        }

        private func buildSnapshotLocked() -> DirectorySpaceReport {
            var snapshot = DirectorySpaceReport(root: root)
            snapshot.bytes = bytes
            snapshot.files = files
            snapshot.state = .partial
            snapshot.treeIndex = liveTree

            var childrenRanking = DirectorySpaceReport.Ranking()
            for entry in staticTopChildren { childrenRanking.append(entry) }
            for entry in dirChildEntries { childrenRanking.append(entry) }
            childrenRanking.finish(captureIdentity: false)
            snapshot.rankings[.children] = childrenRanking

            var large = baseLargeFiles
            var oldDl = baseOldDownloads
            var inst = baseInstallers
            var builds = DirectorySpaceReport.Ranking()
            for idx in dirChildEntries.indices {
                large.merge(childLargeFiles[idx])
                oldDl.merge(childOldDownloads[idx])
                inst.merge(childInstallers[idx])
                builds.merge(childBuildProducts[idx])
            }
            large.finish(captureIdentity: false)
            oldDl.finish(captureIdentity: false)
            inst.finish(captureIdentity: false)
            builds.finish(captureIdentity: false)
            snapshot.rankings[.largeFiles] = large
            snapshot.rankings[.oldDownloads] = oldDl
            snapshot.rankings[.installers] = inst
            snapshot.rankings[.buildProducts] = builds
            liveTree?.updateLiveRankings(
                largeFiles: large.entries,
                oldDownloads: oldDl.entries,
                installers: inst.entries,
                buildProducts: builds.entries
            )
            return snapshot
        }

        var isLimited: Bool {
            guard entryLimit != nil else { return false }
            return lock.withLock { limited }
        }
    }

    static func scan(
        _ root: URL, control: FileOperationCancellation = FileOperationCancellation(),
        downloads: URL? = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
        now: Date = Date(), oldFileDays: Int = 90, activeProjectDays: Int = 14,
        entryLimit: Int? = nil, detailed: Bool = true, reportProgress: Bool = false,
        trashExclusion: SpaceAnalysisTrashExclusion? = nil,
        indexNodeLimit: Int = SpaceSubtreeIndex.maxIndexedNodes,
        indexShallowReserve: Int = SpaceSubtreeIndex.shallowNodeReserve,
        progress: @escaping (Progress) -> Void = { _ in }
    ) -> DirectorySpaceReport {
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        var report = DirectorySpaceReport(root: root.standardizedFileURL)
        guard !control.isCancelled else {
            report.state = .partial
            return report
        }

        var rootStat = stat()
        guard lstat(canonicalRoot.path, &rootStat) == 0, (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            report.state = .unavailable
            return report
        }

        let rootPath = canonicalRoot.path
        let exclusion = detailed ? (trashExclusion ?? SpaceAnalysisTrashExclusion(
            volume: (try? canonicalRoot.resourceValues(forKeys: [.volumeURLKey]))?.volume ?? URL(fileURLWithPath: "/")
        )) : nil
        if exclusion?.contains(rootPath) == true {
            report.state = .unavailable
            report.excludedTrash = true
            return report
        }
        let rootDev = rootStat.st_dev
        let isRootSlash = (rootPath == "/")
        let downloadPath = downloads?.resolvingSymlinksInPath().standardizedFileURL.path
        let cutoffSec = Int((Calendar.current.date(byAdding: .day, value: -oldFileDays, to: now) ?? now).timeIntervalSince1970)
        let activeCutoff = Calendar.current.date(byAdding: .day, value: -activeProjectDays, to: now) ?? now

        // Open root directory
        guard let rootDir = opendir(rootPath) else {
            report.state = .unavailable
            return report
        }
        let rootFD = dirfd(rootDir)

        var directChildren: [DirectChild] = []
        var rootErrors = 0
        var rootExcludedVolumes = 0
        var rootExcludedTrash = false
        var rootVisited = 0
        var rootLimited = false

        while !control.isCancelled, let ent = readdir(rootDir) {
            if let limit = entryLimit, rootVisited >= limit {
                rootLimited = true
                break
            }
            let name = nameString(from: ent)
            if name == "." || name == ".." { continue }
            if exclusion?.excludesChild(name: name, parent: rootPath) == true { rootExcludedTrash = true; continue }
            rootVisited += 1

            let dtype = ent.pointee.d_type
            if dtype == DT_LNK { continue }

            var st = stat()
            if fstatat(rootFD, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                rootErrors += 1
                let childPath = joinPath(rootPath, name)
                directChildren.append(DirectChild(path: childPath, name: name, statInfo: st, isDirectory: false, isPackage: false, unreadable: true))
                continue
            }

            let modeType = st.st_mode & S_IFMT
            if modeType == S_IFLNK { continue }
            let isDir = (modeType == S_IFDIR)
            if isDir && st.st_dev != rootDev {
                rootExcludedVolumes += 1
                continue
            }
            let childPath = joinPath(rootPath, name)
            if isRootSlash && (childPath == "/dev" || childPath == "/Volumes") {
                rootExcludedVolumes += 1
                continue
            }
            let isPkg = isDir && isPackageName(name)
            directChildren.append(DirectChild(path: childPath, name: name, statInfo: st, isDirectory: isDir, isPackage: isPkg, unreadable: false))
        }
        closedir(rootDir)

        let liveTree: SpaceSubtreeIndex? = detailed
            ? SpaceSubtreeIndex(rootPath: rootPath, maximumNodes: indexNodeLimit, shallowReserve: indexShallowReserve)
            : nil
        let accumulator = ScanAccumulator(
            root: report.root,
            entryLimit: entryLimit,
            detailed: detailed,
            reportProgress: reportProgress,
            liveTree: liveTree,
            progress: progress
        )
        if rootLimited {
            _ = accumulator.addBatch(files: 0, bytes: 0, visited: rootVisited)
            accumulator.lock.withLock { accumulator.limited = true }
        } else if rootVisited > 0 {
            _ = accumulator.addBatch(files: 0, bytes: 0, visited: rootVisited)
        }

        // Partition direct children: files handled inline, directories scanned concurrently across cores
        var dirChildren: [DirectChild] = []
        var staticTopEntries: [DirectorySpaceReport.Entry] = []
        var initialDirEntries: [DirectorySpaceReport.Entry] = []
        var fileBytes: Int64 = 0
        var logicalBytes: Int64? = 0
        var fileCount = 0
        var topChildrenRanking = DirectorySpaceReport.Ranking()
        var topLargeFiles = DirectorySpaceReport.Ranking()
        var topOldDownloads = DirectorySpaceReport.Ranking()
        var topInstallers = DirectorySpaceReport.Ranking()

        for child in directChildren {
            if child.unreadable {
                if detailed {
                    let entry = DirectorySpaceReport.Entry(
                        url: URL(fileURLWithPath: child.path), isDirectory: false, isPackage: false,
                        modified: nil, identity: nil, bytes: nil, state: .unavailable
                    )
                    topChildrenRanking.append(entry)
                    staticTopEntries.append(entry)
                }
                continue
            }
            if child.isDirectory {
                dirChildren.append(child)
                if detailed {
                    let modified = Date(timeIntervalSince1970: TimeInterval(child.statInfo.st_mtimespec.tv_sec))
                    initialDirEntries.append(DirectorySpaceReport.Entry(
                        url: URL(fileURLWithPath: child.path), isDirectory: true, isPackage: child.isPackage,
                        modified: modified, identity: FileIdentity(child.statInfo), bytes: 0, state: .partial
                    ))
                }
            } else if (child.statInfo.st_mode & S_IFMT) == S_IFREG {
                let bytes = fileBytesFromStat(child.statInfo, detailed: detailed)
                let modified = Date(timeIntervalSince1970: TimeInterval(child.statInfo.st_mtimespec.tv_sec))
                let url = URL(fileURLWithPath: child.path)
                fileBytes += bytes
                fileCount += 1
                if detailed {
                    logicalBytes = addingLogicalBytes(logicalBytes, fileBytesFromStat(child.statInfo, detailed: false))
                    let entry = DirectorySpaceReport.Entry(
                        url: url, isDirectory: false, isPackage: false, modified: modified,
                        identity: FileIdentity(child.statInfo), bytes: bytes, state: .complete
                    )
                    topChildrenRanking.append(entry)
                    staticTopEntries.append(entry)
                    let isOld = child.statInfo.st_mtimespec.tv_sec < cutoffSec
                    let isOldDownload = isOld && downloadPath.map { contains(child.path, in: $0) } == true
                    let isOldInstaller = isOld && isInstallerName(child.name)
                    if bytes > 0 { topLargeFiles.append(entry) }
                    if isOldDownload { topOldDownloads.append(entry) }
                    if isOldInstaller { topInstallers.append(entry) }
                }
            }
        }

        if fileCount > 0 {
            _ = accumulator.addBatch(files: fileCount, bytes: fileBytes, visited: 0)
        }
        var childTreeNodeIndices: [Int32] = []
        if let liveTree {
            let rootChildDirs = dirChildren.map { child in
                (
                    path: child.path,
                    name: child.name,
                    isPackage: child.isPackage,
                    modifiedSec: Int64(child.statInfo.st_mtimespec.tv_sec)
                )
            }
            childTreeNodeIndices = liveTree.registerRoot(
                modifiedSec: Int64(rootStat.st_mtimespec.tv_sec),
                childDirs: rootChildDirs,
                bytes: fileBytes,
                files: fileCount,
                errors: rootErrors,
                excludedVolumes: rootExcludedVolumes
            )
        }
        if detailed {
            accumulator.configureLiveState(
                staticTopChildren: staticTopEntries,
                dirChildEntries: initialDirEntries,
                baseLargeFiles: topLargeFiles,
                baseOldDownloads: topOldDownloads,
                baseInstallers: topInstallers
            )
        }

        // Parallel scan across direct child directories (thermal-friendly 2-4 workers; single-threaded for background FolderSizeCalculator)
        var subtreeResults = [SubtreeResult?](repeating: nil, count: dirChildren.count)
        let resultsLock = NSLock()
        let workerCount = (!detailed || entryLimit != nil || dirChildren.count <= 1)
            ? 1
            : min(dirChildren.count, max(2, min(ProcessInfo.processInfo.activeProcessorCount / 2, 4)))

        if !dirChildren.isEmpty && !accumulator.isLimited && !control.isCancelled {
            let nextIndex = LockedCounter()
            let runWorker = {
                while !control.isCancelled && !accumulator.isLimited {
                    let idx = nextIndex.next()
                    guard idx < dirChildren.count else { break }
                    let child = dirChildren[idx]
                    let childNodeIdx = childTreeNodeIndices.indices.contains(idx) ? childTreeNodeIndices[idx] : 0
                    let result = scanSubtree(
                        childIndex: idx,
                        childTreeNodeIndex: childNodeIdx,
                        child: child,
                        rootDev: rootDev,
                        isRootSlash: isRootSlash,
                        downloadPath: downloadPath,
                        cutoffSec: cutoffSec,
                        activeCutoff: activeCutoff,
                        detailed: detailed,
                        trashExclusion: exclusion,
                        control: control,
                        accumulator: accumulator,
                        liveTree: liveTree
                    )
                    resultsLock.withLock { subtreeResults[idx] = result }
                    accumulator.completeSubtree(childIndex: idx, result: result)
                }
            }

            if workerCount == 1 {
                runWorker()
            } else {
                DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
                    runWorker()
                }
            }
        }

        // Merge all results cleanly
        report.bytes = fileBytes
        report.files = fileCount
        report.errors = rootErrors
        report.excludedVolumes = rootExcludedVolumes
        report.excludedTrash = rootExcludedTrash
        if detailed {
            report.rankings[.children] = topChildrenRanking
            report.rankings[.largeFiles] = topLargeFiles
            report.rankings[.oldDownloads] = topOldDownloads
            report.rankings[.installers] = topInstallers
        }

        for result in subtreeResults.compactMap({ $0 }) {
            report.bytes += result.bytes
            if detailed { logicalBytes = addingLogicalBytes(logicalBytes, result.logicalBytes) }
            report.files += result.files
            report.errors += result.errors
            report.excludedVolumes += result.excludedVolumes
            report.excludedTrash = report.excludedTrash || result.excludedTrash
            if detailed {
                report.rankings[.children, default: .init()].append(result.childEntry)
                report.rankings[.largeFiles, default: .init()].merge(result.largeFiles)
                report.rankings[.oldDownloads, default: .init()].merge(result.oldDownloads)
                report.rankings[.installers, default: .init()].merge(result.installers)
                report.rankings[.buildProducts, default: .init()].merge(result.buildProducts)
            }
        }

        let limited = rootLimited || accumulator.isLimited
        report.state = (report.errors > 0 || limited || control.isCancelled) ? .partial : .complete
        // A list walk includes the Trash, while detailed analysis deliberately
        // excludes it; neither an excluded nor a cancelled walk can warm it.
        let canSeed = !control.isCancelled && !report.excludedTrash
        if canSeed, report.state == .complete, let bytes = detailed ? logicalBytes : report.bytes {
            report.logicalFolderSizeSeeds.append(.init(url: report.root, bytes: bytes, modified: modificationDate(rootStat)))
        }
        if detailed {
            report.directFiles = staticTopEntries
                .filter { !$0.isDirectory && $0.state != .unavailable }
                .sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            for category in DirectorySpaceReport.Category.allCases {
                report.rankings[category]?.finish(captureIdentity: true)
            }
            if canSeed {
                // Keep the existing bounded, ranked immediate-directory
                // reuse policy. The logical sum comes from the *same* stat
                // observations, so no additional walk or metadata I/O.
                let rankedDirectories = Set(report.ranking(.children).entries.lazy
                    .filter { $0.isDirectory && $0.state == .complete }.map(\.url))
                for (index, result) in subtreeResults.enumerated() {
                    guard let result, let bytes = result.logicalBytes,
                          rankedDirectories.contains(result.childEntry.url) else { continue }
                    // A root-volume walk excludes /System/Volumes, whereas
                    // a standalone /System list walk does not use that rule.
                    guard !isRootSlash || dirChildren[index].path != "/System" else { continue }
                    report.logicalFolderSizeSeeds.append(.init(url: result.childEntry.url, bytes: bytes,
                                                               modified: modificationDate(dirChildren[index].statInfo)))
                }
            }
            if let liveTree, !control.isCancelled {
                liveTree.finalize(
                    rootState: report.state,
                    completeEnumeration: !limited && !control.isCancelled,
                    largeFiles: report.ranking(.largeFiles).entries,
                    oldDownloads: report.ranking(.oldDownloads).entries,
                    installers: report.ranking(.installers).entries,
                    buildProducts: report.ranking(.buildProducts).entries
                )
                let trashed = liveTree.currentTrashedPaths()
                if !trashed.isEmpty {
                    report.removeTrashed(paths: trashed)
                }
                report.treeIndex = liveTree
            }
        }
        return report
    }

    private struct DirFrame {
        let path: String
        let insidePackage: Bool
        let buildIndex: Int? // index in localBuilds if currently inside a build product directory
        let depth: Int
        let treeNodeIndex: Int32
        let isNodeIndexed: Bool
        let buildDepth: Int
    }

    private static func scanSubtree(
        childIndex: Int,
        childTreeNodeIndex: Int32,
        child: DirectChild,
        rootDev: dev_t,
        isRootSlash: Bool,
        downloadPath: String?,
        cutoffSec: Int,
        activeCutoff: Date,
        detailed: Bool,
        trashExclusion: SpaceAnalysisTrashExclusion?,
        control: FileOperationCancellation,
        accumulator: ScanAccumulator,
        liveTree: SpaceSubtreeIndex?
    ) -> SubtreeResult {
        let childURL = URL(fileURLWithPath: child.path)
        let childModified = Date(timeIntervalSince1970: TimeInterval(child.statInfo.st_mtimespec.tv_sec))
        var result = SubtreeResult(
            childEntry: DirectorySpaceReport.Entry(
                url: childURL, isDirectory: true, isPackage: child.isPackage,
                modified: childModified, identity: FileIdentity(child.statInfo),
                bytes: 0, state: .complete
            )
        )

        var localBuilds: [DirectorySpaceReport.Entry] = []
        var initialBuildIndex: Int?
        if detailed && !child.isPackage && isBuildProductDirectory(path: child.path, name: child.name) {
            let info = projectActivityInfo(forPath: child.path, activeCutoff: activeCutoff)
            var buildEntry = DirectorySpaceReport.Entry(
                url: childURL, isDirectory: true, isPackage: false,
                modified: childModified, identity: FileIdentity(child.statInfo),
                bytes: 0, state: .complete,
                projectActivity: info.activity,
                projectLastModified: info.lastModified
            )
            buildEntry.bytes = 0
            initialBuildIndex = 0
            localBuilds.append(buildEntry)
        }

        var stack: [DirFrame] = [
            DirFrame(
                path: child.path,
                insidePackage: child.isPackage,
                buildIndex: initialBuildIndex,
                depth: 1,
                treeNodeIndex: childTreeNodeIndex,
                isNodeIndexed: liveTree != nil && childTreeNodeIndex > 0,
                buildDepth: initialBuildIndex != nil ? 1 : 0
            )
        ]
        var batchFiles = 0
        var batchBytes: Int64 = 0
        var batchVisited = 0
        var sinceRankingFlush = 0
        var childUnreadableAtRoot = false

        while !stack.isEmpty && !control.isCancelled {
            if accumulator.isLimited {
                result.childEntry.state = .partial
                break
            }
            let frame = stack.removeLast()
            autoreleasepool {
                guard let dir = opendir(frame.path) else {
                    result.errors += 1
                    if frame.path == child.path {
                        childUnreadableAtRoot = true
                        result.childEntry.state = .unavailable
                        result.childEntry.bytes = nil
                    } else if result.childEntry.state == .complete {
                        result.childEntry.state = .partial
                    }
                    if let bIdx = frame.buildIndex, localBuilds[bIdx].state == .complete {
                        localBuilds[bIdx].state = .partial
                    }
                    liveTree?.recordDirectoryStats(
                        nodeIndex: frame.treeNodeIndex,
                        deltaBytes: 0,
                        deltaFiles: 0,
                        deltaErrors: 1,
                        deltaExcluded: 0,
                        markUnavailable: frame.isNodeIndexed
                    )
                    return
                }
                let fd = dirfd(dir)

                var dirDeltaBytes: Int64 = 0
                var dirDeltaFiles = 0
                var dirDeltaErrors = 0
                var dirDeltaExcluded = 0

                while !control.isCancelled, let ent = readdir(dir) {
                    let name = nameString(from: ent)
                    if name == "." || name == ".." { continue }
                    if trashExclusion?.excludesChild(name: name, parent: frame.path) == true { result.excludedTrash = true; continue }

                    batchVisited += 1
                    if batchVisited >= 256 || accumulator.entryLimit != nil {
                        sinceRankingFlush += batchVisited
                        if detailed && sinceRankingFlush >= 12288 {
                            sinceRankingFlush = 0
                            accumulator.updateSubtreeLiveRankings(
                                childIndex: childIndex,
                                largeFiles: result.largeFiles,
                                oldDownloads: result.oldDownloads,
                                installers: result.installers,
                                buildProducts: localBuilds
                            )
                        }
                        let hitLimit = accumulator.addBatch(
                            childIndex: childIndex,
                            files: batchFiles,
                            bytes: batchBytes,
                            visited: batchVisited
                        )
                        batchFiles = 0
                        batchBytes = 0
                        batchVisited = 0
                        if hitLimit {
                            result.childEntry.state = .partial
                            if let bIdx = frame.buildIndex { localBuilds[bIdx].state = .partial }
                            break
                        }
                    }

                    let dtype = ent.pointee.d_type
                    if dtype == DT_LNK { continue }

                    var st = stat()
                    if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                        result.errors += 1
                        dirDeltaErrors += 1
                        if result.childEntry.state == .complete { result.childEntry.state = .partial }
                        if let bIdx = frame.buildIndex, localBuilds[bIdx].state == .complete {
                            localBuilds[bIdx].state = .partial
                        }
                        continue
                    }

                    let modeType = st.st_mode & S_IFMT
                    if modeType == S_IFLNK { continue }

                    if modeType == S_IFDIR {
                        if st.st_dev != rootDev {
                            result.excludedVolumes += 1
                            dirDeltaExcluded += 1
                            continue
                        }
                        let subPath = joinPath(frame.path, name)
                        // Avoid double-counting APFS Data volume mirror when scanning Macintosh HD (/)
                        if isRootSlash && subPath == "/System/Volumes" {
                            result.excludedVolumes += 1
                            dirDeltaExcluded += 1
                            continue
                        }
                        let subIsPkg = frame.insidePackage || isPackageName(name)
                        var subBuildIndex = frame.buildIndex
                        let subDepth = frame.depth + 1
                        var subBuildDepth = frame.buildDepth
                        if detailed && subBuildIndex == nil && !subIsPkg && isBuildProductDirectory(path: subPath, name: name) {
                            let info = projectActivityInfo(forPath: subPath, activeCutoff: activeCutoff)
                            let subModified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                            let buildEntry = DirectorySpaceReport.Entry(
                                url: URL(fileURLWithPath: subPath), isDirectory: true, isPackage: false,
                                modified: subModified, identity: FileIdentity(st),
                                bytes: 0, state: .complete,
                                projectActivity: info.activity,
                                projectLastModified: info.lastModified
                            )
                            subBuildIndex = localBuilds.count
                            subBuildDepth = subDepth
                            localBuilds.append(buildEntry)
                        }

                        let shouldIndexSubdir: Bool
                        // Index the package itself for the parent directory's
                        // breakdown, but never all private package descendants.
                        if liveTree != nil, frame.isNodeIndexed, !frame.insidePackage, subDepth <= SpaceSubtreeIndex.maxIndexedDepth {
                            if subBuildIndex != nil {
                                shouldIndexSubdir = subDepth <= subBuildDepth + 1
                            } else {
                                shouldIndexSubdir = true
                            }
                        } else {
                            shouldIndexSubdir = false
                        }

                        let subTreeNodeIndex: Int32
                        let subIsIndexed: Bool
                        if shouldIndexSubdir, let liveTree,
                           let newIdx = liveTree.addChildNode(
                               parentIndex: frame.treeNodeIndex,
                               path: subPath,
                               name: name,
                               isPackage: subIsPkg,
                               modifiedSec: Int64(st.st_mtimespec.tv_sec),
                               depth: subDepth
                           ) {
                            subTreeNodeIndex = newIdx
                            subIsIndexed = true
                        } else {
                            if frame.isNodeIndexed && !shouldIndexSubdir {
                                liveTree?.markDirectChildrenOmitted(nodeIndex: frame.treeNodeIndex)
                            }
                            subTreeNodeIndex = frame.treeNodeIndex
                            subIsIndexed = false
                        }
                        stack.append(DirFrame(
                            path: subPath,
                            insidePackage: subIsPkg,
                            buildIndex: subBuildIndex,
                            depth: subDepth,
                            treeNodeIndex: subTreeNodeIndex,
                            isNodeIndexed: subIsIndexed,
                            buildDepth: subBuildDepth
                        ))
                    } else if modeType == S_IFREG {
                        let bytes = fileBytesFromStat(st, detailed: detailed)
                        result.bytes += bytes
                        if detailed { result.logicalBytes = addingLogicalBytes(result.logicalBytes, fileBytesFromStat(st, detailed: false)) }
                        result.files += 1
                        batchFiles += 1
                        batchBytes += bytes
                        dirDeltaBytes += bytes
                        dirDeltaFiles += 1
                        if !childUnreadableAtRoot {
                            result.childEntry.bytes = (result.childEntry.bytes ?? 0) + bytes
                        }
                        if let bIdx = frame.buildIndex {
                            localBuilds[bIdx].bytes = (localBuilds[bIdx].bytes ?? 0) + bytes
                        }

                        if detailed && !frame.insidePackage && frame.buildIndex == nil {
                            let isOld = st.st_mtimespec.tv_sec < cutoffSec
                            let isOldInstaller = isOld && isInstallerName(name)
                            let inDownloads = isOld && downloadPath.map { contains(frame.path, in: $0) } == true
                            let qualifiesLarge = bytes > 0 && (!result.largeFiles.isFull || bytes >= result.largeFiles.thresholdBytes)
                            if bytes > 0 && !qualifiesLarge {
                                result.largeFiles.skipBelowThreshold()
                            }
                            if qualifiesLarge || inDownloads || isOldInstaller {
                                let subPath = joinPath(frame.path, name)
                                let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                                let entry = DirectorySpaceReport.Entry(
                                    url: URL(fileURLWithPath: subPath), isDirectory: false, isPackage: false,
                                    modified: modified, identity: FileIdentity(st), bytes: bytes, state: .complete
                                )
                                if qualifiesLarge { result.largeFiles.append(entry) }
                                if inDownloads { result.oldDownloads.append(entry) }
                                if isOldInstaller { result.installers.append(entry) }
                            }
                        }
                    }
                }
                closedir(dir)

                liveTree?.recordDirectoryStats(
                    nodeIndex: frame.treeNodeIndex,
                    deltaBytes: dirDeltaBytes,
                    deltaFiles: dirDeltaFiles,
                    deltaErrors: dirDeltaErrors,
                    deltaExcluded: dirDeltaExcluded,
                    markUnavailable: false
                )
            }
        }

        if batchFiles > 0 || batchBytes > 0 || batchVisited > 0 {
            _ = accumulator.addBatch(
                childIndex: childIndex,
                files: batchFiles,
                bytes: batchBytes,
                visited: batchVisited
            )
        }
        if control.isCancelled && result.childEntry.state == .complete {
            result.childEntry.state = .partial
        }
        for build in localBuilds {
            result.buildProducts.append(build)
        }
        if let liveTree, !control.isCancelled, childTreeNodeIndex > 0 {
            liveTree.markSubtreeComplete(nodeIndex: childTreeNodeIndex, state: result.childEntry.state)
        }
        return result
    }

    /// A detailed scan must not overflow/trap solely because a sparse
    /// filesystem's logical total no longer fits Int64. Withhold that seed.
    @inline(__always)
    private static func addingLogicalBytes(_ lhs: Int64?, _ rhs: Int64?) -> Int64? {
        guard let lhs, let rhs else { return nil }
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? nil : sum
    }

    /// Preserve the observed subsecond timestamp exactly as Foundation's
    /// resourceValues do. The ranking's second-resolution display metadata
    /// cannot serve as a cache validation timestamp.
    private static func modificationDate(_ st: stat) -> Date {
        Date(timeIntervalSinceReferenceDate:
            TimeInterval(st.st_mtimespec.tv_sec) - Date.timeIntervalBetween1970AndReferenceDate
            + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000)
    }

    @inline(__always)
    private static func fileBytesFromStat(_ st: stat, detailed: Bool) -> Int64 {
        if detailed {
            return Int64(st.st_blocks) * 512
        }
        return st.st_size >= 0 ? Int64(st.st_size) : Int64(st.st_blocks) * 512
    }

    @inline(__always)
    private static func nameString(from ent: UnsafeMutablePointer<dirent>) -> String {
        POSIXDirectoryHelpers.nameString(from: ent)
    }

    @inline(__always)
    private static func joinPath(_ dir: String, _ name: String) -> String {
        POSIXDirectoryHelpers.joinPath(dir, name)
    }

    @inline(__always)
    private static func isPackageName(_ name: String) -> Bool {
        POSIXDirectoryHelpers.isPackageName(name)
    }

    @inline(__always)
    private static func isInstallerName(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return installerExtensions.contains(ext)
    }

    private static func contains(_ path: String, in directory: String) -> Bool {
        path == directory || path.hasPrefix(directory == "/" ? "/" : directory + "/")
    }

    private static func isBuildProductDirectory(path: String, name: String) -> Bool {
        guard buildFolderNames.contains(name) else { return false }
        let parent = (path as NSString).deletingLastPathComponent

        func hasAny(_ markers: [String]) -> Bool {
            markers.contains { access(joinPath(parent, $0), F_OK) == 0 }
        }

        switch name {
        case ".build":
            return hasAny(["Package.swift"])
        case "target":
            return hasAny(["Cargo.toml", "pom.xml"])
        case "node_modules", ".next", ".nuxt", ".turbo", "dist":
            return hasAny(["package.json"])
        case ".venv", "venv", ".pytest_cache":
            return hasAny(["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"])
        case "__pycache__":
            if hasAny(["pyproject.toml", "requirements.txt", "setup.py"]) { return true }
            guard let dir = opendir(parent) else { return false }
            defer { closedir(dir) }
            while let ent = readdir(dir) {
                if nameString(from: ent).hasSuffix(".py") { return true }
            }
            return false
        case "build":
            return hasAny(["build.gradle", "build.gradle.kts", "CMakeLists.txt", "pubspec.yaml"])
        case "Pods":
            return hasAny(["Podfile"])
        case "DerivedData":
            return parent.hasSuffix("/Library/Developer/Xcode")
        default:
            return false
        }
    }

    private static func projectActivityInfo(
        forPath buildPath: String,
        activeCutoff: Date
    ) -> (activity: DirectorySpaceReport.ProjectActivity, lastModified: Date?) {
        let parent = (buildPath as NSString).deletingLastPathComponent
        guard let dir = opendir(parent) else { return (.unknown, nil) }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        let cutoffSec = Int(activeCutoff.timeIntervalSince1970)
        var latestSec: Int?

        while let ent = readdir(dir) {
            let name = nameString(from: ent)
            if name == "." || name == ".." || name == ".DS_Store" || buildFolderNames.contains(name) { continue }
            var st = stat()
            if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 {
                let sec = st.st_mtimespec.tv_sec
                if latestSec == nil || sec > latestSec! {
                    latestSec = sec
                }
            }
        }
        guard let latestSec else { return (.unknown, nil) }
        let lastDate = Date(timeIntervalSince1970: TimeInterval(latestSec))
        return (latestSec >= cutoffSec ? .active : .idle, lastDate)
    }
}

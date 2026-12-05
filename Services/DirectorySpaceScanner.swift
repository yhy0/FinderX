import Darwin
import Foundation

struct VolumeCapacityInfo: Equatable {
    let totalBytes: Int64
    let availableBytes: Int64

    var usedBytes: Int64 { max(0, totalBytes - availableBytes) }
    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }

    var shortFreeText: String {
        L("\(FileItem.formattedSize(availableBytes)) 可用", "\(FileItem.formattedSize(availableBytes)) free")
    }

    var summaryText: String {
        L(
            "卷容量：已用 \(FileItem.formattedSize(usedBytes)) / \(FileItem.formattedSize(totalBytes)) · 可用 \(FileItem.formattedSize(availableBytes))",
            "Volume: \(FileItem.formattedSize(usedBytes)) / \(FileItem.formattedSize(totalBytes)) used · \(FileItem.formattedSize(availableBytes)) free"
        )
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
        let available: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
            available = important
        } else if let basic = values.volumeAvailableCapacity, basic >= 0 {
            available = Int64(basic)
        } else {
            return nil
        }
        return VolumeCapacityInfo(totalBytes: Int64(total), availableBytes: min(Int64(total), available))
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
        case children, largeFiles, oldDownloads, installers, buildProducts

        var title: String {
            switch self {
            case .children: return L("目录排行", "Directory Breakdown")
            case .largeFiles: return L("大文件", "Largest Files")
            case .oldDownloads: return L("旧下载", "Older Downloads")
            case .installers: return L("旧安装包", "Older Installers")
            case .buildProducts: return L("构建产物候选", "Build Candidates")
            }
        }

        var reason: String? {
            let oldDays = AppSettings.shared.spaceOldFileDays
            let activeDays = AppSettings.shared.spaceActiveProjectDays
            switch self {
            case .children, .largeFiles: return nil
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
            guard let current = try? FileIdentity(url), identity.map({ $0 == current }) ?? false else { return nil }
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
    }

    let root: URL
    var bytes: Int64 = 0
    var files = 0
    var excludedVolumes = 0
    var errors = 0
    var state: State = .complete
    var rankings: [Category: Ranking] = [:]
    var treeIndex: SpaceSubtreeIndex? = nil

    var sizeText: String {
        if state == .unavailable { return L("无法测量", "Unavailable") }
        let number = FileItem.formattedSize(bytes)
        return state == .partial ? L("至少 \(number)", "At least \(number)") : number
    }

    func ranking(_ category: Category) -> Ranking { rankings[category] ?? Ranking() }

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

/// In-memory directory tree built during a space scan so drilling into any scanned subfolder
/// or navigating back/up opens instantaneously with zero disk I/O.
final class SpaceSubtreeIndex: @unchecked Sendable {
    struct DirNode {
        let path: String
        let isPackage: Bool
        let modified: Date?
        var bytes: Int64
        var files: Int
        var errors: Int
        var excludedVolumes: Int
        var state: DirectorySpaceReport.State
        var childDirPaths: [String]
        var topFiles: [DirectorySpaceReport.Entry]
    }

    let rootPath: String
    private let nodesByPath: [String: DirNode]
    private let rootLargeFiles: [DirectorySpaceReport.Entry]
    private let rootOldDownloads: [DirectorySpaceReport.Entry]
    private let rootInstallers: [DirectorySpaceReport.Entry]
    private let rootBuildProducts: [DirectorySpaceReport.Entry]

    init(
        rootPath: String,
        nodesByPath: [String: DirNode],
        rootLargeFiles: [DirectorySpaceReport.Entry],
        rootOldDownloads: [DirectorySpaceReport.Entry],
        rootInstallers: [DirectorySpaceReport.Entry],
        rootBuildProducts: [DirectorySpaceReport.Entry]
    ) {
        self.rootPath = rootPath
        self.nodesByPath = nodesByPath
        self.rootLargeFiles = rootLargeFiles
        self.rootOldDownloads = rootOldDownloads
        self.rootInstallers = rootInstallers
        self.rootBuildProducts = rootBuildProducts
    }

    func report(for targetURL: URL) -> DirectorySpaceReport? {
        let canonicalPath = targetURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard let node = nodesByPath[canonicalPath] else { return nil }

        var report = DirectorySpaceReport(root: targetURL.standardizedFileURL)
        report.bytes = node.bytes
        report.files = node.files
        report.errors = node.errors
        report.excludedVolumes = node.excludedVolumes
        report.state = node.state
        report.treeIndex = self

        var childrenRanking = DirectorySpaceReport.Ranking()
        for childPath in node.childDirPaths {
            guard let child = nodesByPath[childPath] else { continue }
            childrenRanking.append(DirectorySpaceReport.Entry(
                url: URL(fileURLWithPath: child.path),
                isDirectory: true,
                isPackage: child.isPackage,
                modified: child.modified,
                identity: nil,
                bytes: child.state == .unavailable ? nil : child.bytes,
                state: child.state
            ))
        }
        for file in node.topFiles {
            childrenRanking.append(file)
        }
        childrenRanking.finish(captureIdentity: true)
        report.rankings[.children] = childrenRanking

        let prefix = canonicalPath == "/" ? "/" : canonicalPath + "/"
        func isInside(_ entry: DirectorySpaceReport.Entry) -> Bool {
            let p = entry.url.path
            return p != canonicalPath && p.hasPrefix(prefix)
        }

        var large = DirectorySpaceReport.Ranking()
        var seenLarge = Set<String>()
        for entry in rootLargeFiles where isInside(entry) {
            if seenLarge.insert(entry.url.path).inserted { large.append(entry) }
        }
        for file in node.topFiles {
            if seenLarge.insert(file.url.path).inserted { large.append(file) }
        }
        large.finish(captureIdentity: true)
        report.rankings[.largeFiles] = large

        var oldDl = DirectorySpaceReport.Ranking()
        for entry in rootOldDownloads where isInside(entry) { oldDl.append(entry) }
        oldDl.finish(captureIdentity: true)
        report.rankings[.oldDownloads] = oldDl

        var inst = DirectorySpaceReport.Ranking()
        for entry in rootInstallers where isInside(entry) { inst.append(entry) }
        inst.finish(captureIdentity: true)
        report.rankings[.installers] = inst

        var builds = DirectorySpaceReport.Ranking()
        for entry in rootBuildProducts where isInside(entry) { builds.append(entry) }
        builds.finish(captureIdentity: true)
        report.rankings[.buildProducts] = builds

        return report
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
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "kext", "plugin", "appex", "xpc",
        "xcodeproj", "xcworkspace", "playground", "photoslibrary", "fcpbundle",
        "logicx", "garageband", "rtfd", "pages", "numbers", "key", "pkg", "mpkg"
    ]
    private static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg"]

    struct Progress {
        let files: Int
        let bytes: Int64
        let snapshot: DirectorySpaceReport?

        init(files: Int, bytes: Int64, snapshot: DirectorySpaceReport? = nil) {
            self.files = files
            self.bytes = bytes
            self.snapshot = snapshot
        }
    }

    static func start(
        in root: URL, control: FileOperationCancellation,
        progress: @escaping @MainActor (Progress) -> Void,
        completion: @escaping @MainActor (DirectorySpaceReport) -> Void
    ) {
        let oldDays = AppSettings.shared.spaceOldFileDays
        let activeDays = AppSettings.shared.spaceActiveProjectDays
        queue.async {
            let report = scan(root, control: control, oldFileDays: oldDays, activeProjectDays: activeDays, progress: { update in
                DispatchQueue.main.async { if !control.isCancelled { progress(update) } }
            })
            DispatchQueue.main.async {
                if !control.isCancelled { completion(report) }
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
        var files: Int = 0
        var excludedVolumes: Int = 0
        var errors: Int = 0
        var largeFiles = DirectorySpaceReport.Ranking()
        var oldDownloads = DirectorySpaceReport.Ranking()
        var installers = DirectorySpaceReport.Ranking()
        var buildProducts = DirectorySpaceReport.Ranking()
        var treeNodes: [SpaceSubtreeIndex.DirNode] = []
    }

    private final class ScanAccumulator: @unchecked Sendable {
        let lock = NSLock()
        let root: URL
        var files: Int = 0
        var bytes: Int64 = 0
        var visited: Int = 0
        var limited: Bool = false
        var lastProgressUpdate: TimeInterval = ProcessInfo.processInfo.systemUptime
        var lastSnapshotUpdate: TimeInterval = 0
        let entryLimit: Int?
        let detailed: Bool
        let reportProgress: Bool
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

        init(root: URL, entryLimit: Int?, detailed: Bool, reportProgress: Bool = false, progress: @escaping (Progress) -> Void) {
            self.root = root
            self.entryLimit = entryLimit
            self.detailed = detailed
            self.reportProgress = reportProgress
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
                initialProgress = Progress(files: files, bytes: bytes, snapshot: buildSnapshotLocked())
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
                if now - lastSnapshotUpdate >= 0.45 {
                    lastSnapshotUpdate = now
                    lastProgressUpdate = now
                    emitProgress = Progress(files: files, bytes: bytes, snapshot: buildSnapshotLocked())
                } else if now - lastProgressUpdate >= 0.20 {
                    lastProgressUpdate = now
                    emitProgress = Progress(files: files, bytes: bytes, snapshot: nil)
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
                emitProgress = Progress(files: files, bytes: bytes, snapshot: buildSnapshotLocked())
            }
            lock.unlock()
            if let emitProgress { progress(emitProgress) }
        }

        private func buildSnapshotLocked() -> DirectorySpaceReport {
            var snapshot = DirectorySpaceReport(root: root)
            snapshot.bytes = bytes
            snapshot.files = files
            snapshot.state = .partial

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
        var rootVisited = 0
        var rootLimited = false

        while !control.isCancelled, let ent = readdir(rootDir) {
            if let limit = entryLimit, rootVisited >= limit {
                rootLimited = true
                break
            }
            let name = nameString(from: ent)
            if name == "." || name == ".." { continue }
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

        let accumulator = ScanAccumulator(root: report.root, entryLimit: entryLimit, detailed: detailed, reportProgress: reportProgress, progress: progress)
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
                    let result = scanSubtree(
                        childIndex: idx,
                        child: child,
                        rootDev: rootDev,
                        isRootSlash: isRootSlash,
                        downloadPath: downloadPath,
                        cutoffSec: cutoffSec,
                        activeCutoff: activeCutoff,
                        detailed: detailed,
                        control: control,
                        accumulator: accumulator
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
        if detailed {
            report.rankings[.children] = topChildrenRanking
            report.rankings[.largeFiles] = topLargeFiles
            report.rankings[.oldDownloads] = topOldDownloads
            report.rankings[.installers] = topInstallers
        }

        for result in subtreeResults.compactMap({ $0 }) {
            report.bytes += result.bytes
            report.files += result.files
            report.errors += result.errors
            report.excludedVolumes += result.excludedVolumes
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
        if detailed {
            for category in DirectorySpaceReport.Category.allCases {
                report.rankings[category]?.finish(captureIdentity: true)
            }
            if !control.isCancelled {
                var nodesByPath: [String: SpaceSubtreeIndex.DirNode] = [:]
                let totalNodeCount = 1 + subtreeResults.compactMap({ $0?.treeNodes.count }).reduce(0, +)
                nodesByPath.reserveCapacity(totalNodeCount)
                let rootModified = Date(timeIntervalSince1970: TimeInterval(rootStat.st_mtimespec.tv_sec))
                let rootTopFiles = Array(staticTopEntries.filter { !$0.isDirectory }.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }.prefix(200))
                nodesByPath[rootPath] = SpaceSubtreeIndex.DirNode(
                    path: rootPath,
                    isPackage: false,
                    modified: rootModified,
                    bytes: report.bytes,
                    files: report.files,
                    errors: report.errors,
                    excludedVolumes: report.excludedVolumes,
                    state: report.state,
                    childDirPaths: dirChildren.map(\.path),
                    topFiles: rootTopFiles
                )
                for result in subtreeResults.compactMap({ $0 }) {
                    for node in result.treeNodes {
                        nodesByPath[node.path] = node
                    }
                }
                report.treeIndex = SpaceSubtreeIndex(
                    rootPath: rootPath,
                    nodesByPath: nodesByPath,
                    rootLargeFiles: report.ranking(.largeFiles).entries,
                    rootOldDownloads: report.ranking(.oldDownloads).entries,
                    rootInstallers: report.ranking(.installers).entries,
                    rootBuildProducts: report.ranking(.buildProducts).entries
                )
            }
        }
        return report
    }

    private final class LockedCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int {
            lock.lock()
            let current = value
            value += 1
            lock.unlock()
            return current
        }
    }

    private struct DirFrame {
        let path: String
        let insidePackage: Bool
        let buildIndex: Int? // index in localBuilds if currently inside a build product directory
        let nodeIndex: Int   // index in localNodes when detailed == true, else -1
    }

    private struct LocalDirNode {
        let parentIndex: Int
        let path: String
        let isPackage: Bool
        let modified: Date?
        var bytes: Int64 = 0
        var files: Int = 0
        var errors: Int = 0
        var excludedVolumes: Int = 0
        var state: DirectorySpaceReport.State = .complete
        var childDirPaths: [String] = []
        var topFiles: [DirectorySpaceReport.Entry] = []
        var minTopFileBytes: Int64 = 0
        static let maxTopFiles = 64

        mutating func recordFile(path: String, bytes: Int64, modified: Date?) {
            self.bytes += bytes
            self.files += 1
            guard bytes > 0 else { return }
            if topFiles.count >= Self.maxTopFiles && bytes <= minTopFileBytes { return }
            topFiles.append(DirectorySpaceReport.Entry(
                url: URL(fileURLWithPath: path),
                isDirectory: false,
                isPackage: false,
                modified: modified,
                identity: nil,
                bytes: bytes,
                state: .complete
            ))
            if topFiles.count >= Self.maxTopFiles * 2 {
                trimTopFiles()
            }
        }

        mutating func trimTopFiles() {
            guard topFiles.count > Self.maxTopFiles else { return }
            topFiles.sort { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            topFiles.removeLast(topFiles.count - Self.maxTopFiles)
            minTopFileBytes = topFiles.last?.bytes ?? 0
        }
    }

    private static func scanSubtree(
        childIndex: Int,
        child: DirectChild,
        rootDev: dev_t,
        isRootSlash: Bool,
        downloadPath: String?,
        cutoffSec: Int,
        activeCutoff: Date,
        detailed: Bool,
        control: FileOperationCancellation,
        accumulator: ScanAccumulator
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

        var localNodes: [LocalDirNode] = []
        if detailed {
            localNodes.append(LocalDirNode(
                parentIndex: -1,
                path: child.path,
                isPackage: child.isPackage,
                modified: childModified
            ))
        }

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

        var stack: [DirFrame] = [DirFrame(path: child.path, insidePackage: child.isPackage, buildIndex: initialBuildIndex, nodeIndex: detailed ? 0 : -1)]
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
            guard let dir = opendir(frame.path) else {
                result.errors += 1
                if frame.path == child.path {
                    childUnreadableAtRoot = true
                    result.childEntry.state = .unavailable
                    result.childEntry.bytes = nil
                } else if result.childEntry.state == .complete {
                    result.childEntry.state = .partial
                }
                if frame.nodeIndex >= 0 {
                    localNodes[frame.nodeIndex].errors += 1
                    localNodes[frame.nodeIndex].state = .unavailable
                }
                if let bIdx = frame.buildIndex, localBuilds[bIdx].state == .complete {
                    localBuilds[bIdx].state = .partial
                }
                continue
            }
            let fd = dirfd(dir)

            while !control.isCancelled, let ent = readdir(dir) {
                let name = nameString(from: ent)
                if name == "." || name == ".." { continue }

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
                        if frame.nodeIndex >= 0 && localNodes[frame.nodeIndex].state == .complete {
                            localNodes[frame.nodeIndex].state = .partial
                        }
                        if let bIdx = frame.buildIndex { localBuilds[bIdx].state = .partial }
                        break
                    }
                }

                let dtype = ent.pointee.d_type
                if dtype == DT_LNK { continue }

                var st = stat()
                if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                    result.errors += 1
                    if result.childEntry.state == .complete { result.childEntry.state = .partial }
                    if frame.nodeIndex >= 0 {
                        localNodes[frame.nodeIndex].errors += 1
                        if localNodes[frame.nodeIndex].state == .complete {
                            localNodes[frame.nodeIndex].state = .partial
                        }
                    }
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
                        if frame.nodeIndex >= 0 { localNodes[frame.nodeIndex].excludedVolumes += 1 }
                        continue
                    }
                    let subPath = joinPath(frame.path, name)
                    // Avoid double-counting APFS Data volume mirror when scanning Macintosh HD (/)
                    if isRootSlash && subPath == "/System/Volumes" {
                        result.excludedVolumes += 1
                        if frame.nodeIndex >= 0 { localNodes[frame.nodeIndex].excludedVolumes += 1 }
                        continue
                    }
                    let subIsPkg = frame.insidePackage || isPackageName(name)
                    var subBuildIndex = frame.buildIndex
                    let subModified: Date? = detailed ? Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)) : nil
                    if detailed && subBuildIndex == nil && !subIsPkg && isBuildProductDirectory(path: subPath, name: name) {
                        let info = projectActivityInfo(forPath: subPath, activeCutoff: activeCutoff)
                        let buildEntry = DirectorySpaceReport.Entry(
                            url: URL(fileURLWithPath: subPath), isDirectory: true, isPackage: false,
                            modified: subModified, identity: FileIdentity(st),
                            bytes: 0, state: .complete,
                            projectActivity: info.activity,
                            projectLastModified: info.lastModified
                        )
                        subBuildIndex = localBuilds.count
                        localBuilds.append(buildEntry)
                    }
                    var subNodeIndex = -1
                    if frame.nodeIndex >= 0 {
                        subNodeIndex = localNodes.count
                        localNodes[frame.nodeIndex].childDirPaths.append(subPath)
                        localNodes.append(LocalDirNode(
                            parentIndex: frame.nodeIndex,
                            path: subPath,
                            isPackage: subIsPkg,
                            modified: subModified
                        ))
                    }
                    stack.append(DirFrame(path: subPath, insidePackage: subIsPkg, buildIndex: subBuildIndex, nodeIndex: subNodeIndex))
                } else if modeType == S_IFREG {
                    let bytes = fileBytesFromStat(st, detailed: detailed)
                    result.bytes += bytes
                    result.files += 1
                    batchFiles += 1
                    batchBytes += bytes
                    if !childUnreadableAtRoot {
                        result.childEntry.bytes = (result.childEntry.bytes ?? 0) + bytes
                    }
                    if let bIdx = frame.buildIndex {
                        localBuilds[bIdx].bytes = (localBuilds[bIdx].bytes ?? 0) + bytes
                    }
                    if frame.nodeIndex >= 0 {
                        if frame.insidePackage {
                            localNodes[frame.nodeIndex].bytes += bytes
                            localNodes[frame.nodeIndex].files += 1
                        } else {
                            let filePath = joinPath(frame.path, name)
                            let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                            localNodes[frame.nodeIndex].recordFile(path: filePath, bytes: bytes, modified: modified)
                        }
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
        if detailed && !control.isCancelled && !localNodes.isEmpty {
            // O(N) bottom-up rollup from leaves to root (child index is always > parentIndex)
            if localNodes.count > 1 {
                for i in stride(from: localNodes.count - 1, through: 1, by: -1) {
                    let parent = localNodes[i].parentIndex
                    guard parent >= 0 else { continue }
                    localNodes[parent].bytes += localNodes[i].bytes
                    localNodes[parent].files += localNodes[i].files
                    localNodes[parent].errors += localNodes[i].errors
                    localNodes[parent].excludedVolumes += localNodes[i].excludedVolumes
                    if localNodes[i].state != .complete && localNodes[parent].state == .complete {
                        localNodes[parent].state = .partial
                    }
                }
            }
            result.treeNodes.reserveCapacity(localNodes.count)
            for idx in localNodes.indices {
                localNodes[idx].trimTopFiles()
                let n = localNodes[idx]
                result.treeNodes.append(SpaceSubtreeIndex.DirNode(
                    path: n.path,
                    isPackage: n.isPackage,
                    modified: n.modified,
                    bytes: n.bytes,
                    files: n.files,
                    errors: n.errors,
                    excludedVolumes: n.excludedVolumes,
                    state: n.state,
                    childDirPaths: n.childDirPaths,
                    topFiles: n.topFiles
                ))
            }
        }
        return result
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
        withUnsafePointer(to: &ent.pointee.d_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { cStr in
                String(cString: cStr)
            }
        }
    }

    @inline(__always)
    private static func joinPath(_ dir: String, _ name: String) -> String {
        dir == "/" ? "/" + name : dir + "/" + name
    }

    @inline(__always)
    private static func isPackageName(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return packageExtensions.contains(ext)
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

import Foundation

struct DirectorySpaceReport {
    enum State: Equatable {
        case complete, partial, unavailable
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
            switch self {
            case .children, .largeFiles: return nil
            case .oldDownloads: return L("下载目录中超过 90 天未修改的文件", "Files in Downloads modified over 90 days ago")
            case .installers: return L("超过 90 天未修改的磁盘映像或安装包", "Disk images or installers modified over 90 days ago")
            case .buildProducts: return L("与项目清单匹配的依赖或构建目录，请核对内容后处理", "Dependency or build folders matched to a project manifest. Review their contents before removing them.")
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

        var availableItem: FileItem? {
            guard let current = try? FileIdentity(url), identity.map({ $0 == current }) ?? false else { return nil }
            return FileItem(url: url)
        }

        var measuredSize: String {
            guard let bytes else { return L("无法测量", "Unavailable") }
            let value = FileItem.formattedSize(bytes)
            return state == .partial ? value + "+" : value
        }
    }

    struct Ranking {
        private(set) var entries: [Entry] = []
        private(set) var count = 0
        private static let maximumRows = 200

        mutating func append(_ entry: Entry) {
            count += 1
            entries.append(entry)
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
            if captureIdentity {
                for index in entries.indices where entries[index].identity == nil && entries[index].state != .unavailable {
                    let entry = entries[index]
                    let values = try? entry.url.resourceValues(forKeys: [.contentModificationDateKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey])
                    let measured = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize
                    if values?.contentModificationDate == entry.modified, measured.map(Int64.init) == entry.bytes {
                        entries[index].identity = try? FileIdentity(entry.url)
                    }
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

/// The Finder X folder-size cache and the space view share the traversal. The
/// space view gathers bounded rankings and sums the allocations reported by macOS.
enum DirectorySpaceScanner {
    private static let queue = DispatchQueue(label: "com.FinderX.directory-space", qos: .utility, attributes: .concurrent)
    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .contentModificationDateKey,
        .volumeIdentifierKey, .fileSizeKey, .totalFileSizeKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey
    ]

    struct Progress {
        let files: Int
        let bytes: Int64
    }

    static func start(
        in root: URL, control: FileOperationCancellation,
        progress: @escaping @MainActor (Progress) -> Void,
        completion: @escaping @MainActor (DirectorySpaceReport) -> Void
    ) {
        queue.async {
            // Each scan owns its result until it completes. A cancelled scan cannot publish stale rows.
            let report = scan(root, control: control, progress: { update in
                DispatchQueue.main.async { if !control.isCancelled { progress(update) } }
            })
            DispatchQueue.main.async {
                if !control.isCancelled { completion(report) }
            }
        }
    }

    static func scan(
        _ root: URL, control: FileOperationCancellation = FileOperationCancellation(),
        downloads: URL? = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
        now: Date = Date(), entryLimit: Int? = nil, detailed: Bool = true,
        progress: (Progress) -> Void = { _ in }
    ) -> DirectorySpaceReport {
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        var report = DirectorySpaceReport(root: root.standardizedFileURL)
        guard !control.isCancelled,
              let rootValues = try? canonicalRoot.resourceValues(forKeys: [.isDirectoryKey, .volumeIdentifierKey]),
              rootValues.isDirectory == true else {
            report.state = .unavailable
            return report
        }

        let rootPath = canonicalRoot.path
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        let volume = rootValues.volumeIdentifier as? NSObject
        let keySet = Set(Self.keys)
        let downloadPath = downloads?.resolvingSymlinksInPath().standardizedFileURL.path
        let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: now) ?? now
        var branch: DirectorySpaceReport.Entry?
        var build: DirectorySpaceReport.Entry?
        var packagePath: String?
        var unreadableRoot = false
        var errors = 0
        var visited = 0
        var limited = false
        var lastUpdate = ProcessInfo.processInfo.systemUptime

        func emit(_ entry: DirectorySpaceReport.Entry?, into category: DirectorySpaceReport.Category) {
            guard detailed, let entry else { return }
            report.rankings[category, default: .init()].append(entry)
        }

        guard let enumerator = FileManager.default.enumerator(
            at: canonicalRoot, includingPropertiesForKeys: Self.keys, options: [],
            errorHandler: { url, _ in
                errors += 1
                if url.standardizedFileURL.path == rootPath {
                    unreadableRoot = true
                    return false
                }
                let path = url.standardizedFileURL.path
                if let entry = branch, contains(path, in: entry.url.path) {
                    if path == entry.url.path {
                        branch?.state = .unavailable
                        branch?.bytes = nil
                    } else {
                        branch?.state = .partial
                    }
                }
                if let entry = build, contains(path, in: entry.url.path) {
                    build?.state = .partial
                }
                return !control.isCancelled
            }
        ) else {
            report.state = .unavailable
            return report
        }

        while !control.isCancelled, let url = enumerator.nextObject() as? URL {
            if let entryLimit, visited >= entryLimit {
                limited = true
                branch?.state = .partial
                build?.state = .partial
                break
            }
            visited += 1
            let itemURL = url.standardizedFileURL
            let path = itemURL.path
            if let entry = branch, !contains(path, in: entry.url.path) {
                emit(branch, into: .children)
                branch = nil
            }
            if let entry = build, !contains(path, in: entry.url.path) {
                emit(build, into: .buildProducts)
                build = nil
            }
            if let package = packagePath, !contains(path, in: package) { packagePath = nil }
            guard path.hasPrefix(prefix) else { continue }
            let direct = !path.dropFirst(prefix.count).contains("/")
            guard let values = try? url.resourceValues(forKeys: keySet) else {
                errors += 1
                branch?.state = .partial
                build?.state = .partial
                if direct, detailed {
                    emit(.init(url: itemURL, isDirectory: false, isPackage: false, modified: nil, identity: nil,
                               state: .unavailable), into: .children)
                }
                continue
            }

            if values.isSymbolicLink == true {
                continue
            }
            let isDirectory = values.isDirectory == true
            if isDirectory, let volume, let itemVolume = values.volumeIdentifier as? NSObject, itemVolume != volume {
                report.excludedVolumes += 1
                enumerator.skipDescendants()
                continue
            }
            let isPackage = values.isPackage == true
            let modified = values.contentModificationDate
            let bytes: Int64? = (detailed
                ? values.totalFileAllocatedSize ?? values.fileAllocatedSize
                : values.totalFileSize ?? values.fileSize ?? values.totalFileAllocatedSize ?? values.fileAllocatedSize)
                .map(Int64.init)
            if direct && detailed {
                branch = .init(url: itemURL, isDirectory: isDirectory, isPackage: isPackage, modified: modified,
                               identity: try? FileIdentity(itemURL), bytes: isDirectory ? 0 : bytes)
                if !isDirectory, bytes == nil { branch?.state = .unavailable }
            }
            if isDirectory {
                if detailed, build == nil, packagePath == nil, let marker = buildMarker(for: itemURL),
                   FileManager.default.fileExists(atPath: marker.path) {
                    build = branch?.url == itemURL ? branch : .init(url: itemURL, isDirectory: true, isPackage: false,
                                                                    modified: modified, identity: try? FileIdentity(itemURL), bytes: 0)
                }
                if isPackage && packagePath == nil { packagePath = path }
            }

            guard values.isRegularFile == true, !isDirectory else { continue }
            guard let bytes else {
                errors += 1
                if branch?.state == .complete { branch?.state = .partial }
                if build?.state == .complete { build?.state = .partial }
                continue
            }
            report.bytes += bytes
            report.files += 1
            if let entry = branch, entry.isDirectory { branch?.bytes = (entry.bytes ?? 0) + bytes }
            if let entry = build { build?.bytes = (entry.bytes ?? 0) + bytes }

            if detailed, packagePath == nil, build == nil {
                let old = modified.map { $0 < cutoff } ?? false
                let isOldDownload = old && downloadPath.map { contains(path, in: $0) } == true
                let isOldInstaller = old && ["dmg", "pkg", "mpkg"].contains(itemURL.pathExtension.lowercased())
                if bytes > 0 || isOldDownload || isOldInstaller {
                    let entry = DirectorySpaceReport.Entry(url: itemURL, isDirectory: false, isPackage: isPackage,
                                                           modified: modified, identity: nil, bytes: bytes)
                    if bytes > 0 { emit(entry, into: .largeFiles) }
                    if isOldDownload { emit(entry, into: .oldDownloads) }
                    if isOldInstaller { emit(entry, into: .installers) }
                }
            }

            let time = ProcessInfo.processInfo.systemUptime
            if detailed && time - lastUpdate > 0.13 {
                lastUpdate = time
                progress(Progress(files: report.files, bytes: report.bytes))
            }
        }
        emit(branch, into: .children)
        emit(build, into: .buildProducts)
        report.errors = errors
        report.state = unreadableRoot ? .unavailable : (errors > 0 || limited || control.isCancelled ? .partial : .complete)
        for category in DirectorySpaceReport.Category.allCases {
            report.rankings[category]?.finish(captureIdentity: true)
        }
        return report
    }

    private static func contains(_ path: String, in directory: String) -> Bool {
        path == directory || path.hasPrefix(directory == "/" ? "/" : directory + "/")
    }

    private static func buildMarker(for url: URL) -> URL? {
        let parent = url.deletingLastPathComponent()
        switch url.lastPathComponent {
        case ".build": return parent.appendingPathComponent("Package.swift")
        case "target": return parent.appendingPathComponent("Cargo.toml")
        case "node_modules": return parent.appendingPathComponent("package.json")
        default: return nil
        }
    }
}


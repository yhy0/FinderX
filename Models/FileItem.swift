import AppKit
import Foundation
import UniformTypeIdentifiers

enum FileSortColumn: String, CaseIterable {
    case name
    case dateModified
    case size
    case kind

    var title: String {
        switch self {
        case .name: return L("名称", "Name")
        case .dateModified: return L("修改日期", "Date Modified")
        case .size: return L("大小", "Size")
        case .kind: return L("种类", "Kind")
        }
    }
}

enum CloudSyncStatus: Equatable, Hashable {
    case none
    case synced
    case cloudOnly
    case syncing
    case excluded
    case error

    /// Only meaningful non-local / in-flight / problem states get a badge. Items that are
    /// already downloaded and synced stay clean, matching Finder's uncluttered look.
    var showsBadge: Bool {
        switch self {
        case .cloudOnly, .syncing, .excluded, .error: return true
        case .none, .synced: return false
        }
    }

    var tooltipText: String? {
        switch self {
        case .none: return nil
        case .synced: return L("已同步到本地", "Downloaded & Synced")
        case .cloudOnly: return L("仅云端（未全部下载）", "Cloud Only (Not Fully Downloaded)")
        case .syncing: return L("正在同步…", "Syncing…")
        case .excluded: return L("已排除云端同步", "Excluded from Sync")
        case .error: return L("云端同步异常", "Sync Error")
        }
    }

    private static var badgeCache: [String: NSImage] = [:]
    private static let badgeCacheLock = NSLock()

    func badgeImage(pointSize: CGFloat, isDark: Bool) -> NSImage? {
        guard showsBadge else { return nil }
        let key = "\(self)-\(Int(pointSize.rounded()))-\(isDark ? "d" : "l")"
        Self.badgeCacheLock.lock()
        if let cached = Self.badgeCache[key] {
            Self.badgeCacheLock.unlock()
            return cached
        }
        Self.badgeCacheLock.unlock()

        let symbolName: String
        let tint: NSColor
        switch self {
        case .none, .synced:
            return nil
        case .cloudOnly:
            symbolName = "icloud.and.arrow.down"
            tint = .secondaryLabelColor
        case .syncing:
            symbolName = "arrow.triangle.2.circlepath"
            tint = .controlAccentColor
        case .excluded:
            symbolName = "icloud.slash"
            tint = .tertiaryLabelColor
        case .error:
            symbolName = "exclamationmark.circle.fill"
            tint = .systemOrange
        }

        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: false) { rect in
            // Soft translucent backing keeps the glyph legible over thumbnails without a loud disc.
            let backingColor: NSColor = isDark
                ? NSColor(white: 0.12, alpha: 0.62)
                : NSColor(white: 1.0, alpha: 0.66)
            let bgPath = NSBezierPath(ovalIn: rect.insetBy(dx: 0.4, dy: 0.4))
            backingColor.setFill()
            bgPath.fill()

            let symSize = max(7, pointSize * 0.8)
            let cfg = NSImage.SymbolConfiguration(pointSize: symSize, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: self.tooltipText)?.withSymbolConfiguration(cfg) {
                let drawRect = NSRect(
                    x: (rect.width - sym.size.width) * 0.5,
                    y: (rect.height - sym.size.height) * 0.5,
                    width: sym.size.width,
                    height: sym.size.height
                )
                sym.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }
            return true
        }
        image.isTemplate = false

        Self.badgeCacheLock.lock()
        Self.badgeCache[key] = image
        Self.badgeCacheLock.unlock()
        return image
    }
}

/// Bounded, thread-safe short-lived cache for cloud sync badges so directory navigation
/// never blocks on FileProvider RPCs.
final class CloudSyncStatusCache: @unchecked Sendable {
    static let shared = CloudSyncStatusCache()
    private struct Entry {
        let status: CloudSyncStatus
        let storedAt: TimeInterval
    }
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private let ttl: TimeInterval = 15.0
    private let maxEntries = 2048

    private init() {}

    func cachedStatus(for url: URL) -> CloudSyncStatus? {
        let key = url.standardizedFileURL.path
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else { return nil }
        if now - entry.storedAt > ttl {
            entries.removeValue(forKey: key)
            return nil
        }
        return entry.status
    }

    func store(_ status: CloudSyncStatus, for url: URL) {
        let key = url.standardizedFileURL.path
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if entries.count >= maxEntries { entries.removeAll(keepingCapacity: true) }
        entries[key] = Entry(status: status, storedAt: now)
        lock.unlock()
    }

    func invalidate(under url: URL) {
        let prefix = url.standardizedFileURL.path
        let slashPrefix = prefix.hasSuffix("/") ? prefix : prefix + "/"
        lock.lock()
        entries = entries.filter { $0.key != prefix && !$0.key.hasPrefix(slashPrefix) }
        lock.unlock()
    }
}

struct FileItem: Equatable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isPackage: Bool
    let isHidden: Bool
    let isSymlink: Bool
    let modificationDate: Date?
    let creationDate: Date?
    let fileSize: Int64?
    let kindDescription: String
    let tagNames: [String]
    let isUbiquitousItem: Bool
    var cloudSyncStatus: CloudSyncStatus

    var isNavigableFolder: Bool {
        isDirectory && !isPackage
    }

    static func clearIconCache() {
        FileIconCache.shared.removeAll()
    }

    var icon: NSImage {
        // 应用包（.app）与挂载根目录使用路径专属图标；常规文件与普通文件夹优先使用纯内存 UTType 共享栅格化 16×16 图标，
        // 避免主线程对 SMB/云盘调用 NSWorkspace.shared.icon(forFile:) 导致点击卡顿。
        if isPackage || url.path == "/" || url.deletingLastPathComponent().path == "/Volumes" {
            return FileIconCache.shared.icon(forPath: url.path, pointSize: 16)
        }
        if isDirectory {
            return FileIconCache.shared.icon(for: .folder, pointSize: 16)
        }
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
            return FileIconCache.shared.icon(for: utType, pointSize: 16)
        }
        let cacheKey = ext.isEmpty ? "__file_no_ext__" : "ext:\(ext)"
        return FileIconCache.shared.icon(forKey: cacheKey, pointSize: 16) {
            NSWorkspace.shared.icon(for: .data)
        }
    }

    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .contentModificationDateKey,
        .creationDateKey,
        .fileSizeKey,
        .totalFileSizeKey
    ]

    static let cloudResourceKeys: Set<URLResourceKey> = [
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey,
        .ubiquitousItemIsDownloadingKey,
        .ubiquitousItemIsUploadingKey,
        .ubiquitousItemIsUploadedKey,
        .ubiquitousItemDownloadingErrorKey,
        .ubiquitousItemUploadingErrorKey,
        .ubiquitousItemIsExcludedFromSyncKey,
        .ubiquitousItemHasUnresolvedConflictsKey
    ]

    static func resolveCloudSyncStatus(
        isUbiquitous: Bool,
        isExcluded: Bool,
        downloadingStatus: URLUbiquitousItemDownloadingStatus?,
        isDownloading: Bool,
        isUploading: Bool,
        isUploaded: Bool?,
        hasError: Bool,
        isDirectory: Bool = false,
        isRecursivelyDownloaded: Bool? = nil
    ) -> CloudSyncStatus {
        if isExcluded { return .excluded }
        guard isUbiquitous else { return .none }
        if hasError { return .error }
        if isDownloading || isUploading || downloadingStatus == .downloaded || isUploaded == false {
            return .syncing
        }
        if isDirectory {
            guard let isRecursivelyDownloaded else { return .none }
            if !isRecursivelyDownloaded { return .cloudOnly }
            return (downloadingStatus == .current || downloadingStatus == nil) ? .synced : .cloudOnly
        }
        if downloadingStatus == .notDownloaded { return .cloudOnly }
        if downloadingStatus == .current { return .synced }
        return .none
    }

    private static var kindCache: [String: String] = [:]
    private static let kindCacheLock = NSLock()

    private static func cachedKindDescription(for url: URL, isDirectory: Bool, isPackage: Bool) -> String {
        if isDirectory && !isPackage { return L("文件夹", "Folder") }
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty {
            kindCacheLock.lock()
            let hit = kindCache[ext]
            kindCacheLock.unlock()
            if let hit = hit { return hit }
        }
        let resolved = (!ext.isEmpty ? UTType(filenameExtension: ext)?.localizedDescription : nil)
            ?? (isDirectory ? L("文件夹", "Folder") : L("文稿", "Document"))
        if !ext.isEmpty {
            kindCacheLock.lock()
            kindCache[ext] = resolved
            kindCacheLock.unlock()
        }
        return resolved
    }

    init?(url: URL) {
        self.init(url: url, skipExtendedAttributes: false, initialCloudStatus: nil)
    }

    init?(url: URL, skipExtendedAttributes: Bool, initialCloudStatus: CloudSyncStatus?) {
        self.url = url
        self.name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: Self.resourceKeys)
        self.isDirectory = values?.isDirectory ?? false
        self.isPackage = values?.isPackage ?? false
        self.isHidden = values?.isHidden ?? url.lastPathComponent.hasPrefix(".")
        self.isSymlink = values?.isSymbolicLink ?? false
        self.modificationDate = values?.contentModificationDate
        self.creationDate = values?.creationDate
        if self.isDirectory && !self.isPackage {
            self.fileSize = nil
        } else {
            let rawSize = values?.totalFileSize ?? values?.fileSize
            self.fileSize = rawSize.map { Int64($0) }
        }
        self.kindDescription = Self.cachedKindDescription(for: url, isDirectory: self.isDirectory, isPackage: self.isPackage)
        if !skipExtendedAttributes && getxattr(url.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0) > 0 {
            self.tagNames = (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
        } else {
            self.tagNames = []
        }
        self.isUbiquitousItem = initialCloudStatus != nil && initialCloudStatus != CloudSyncStatus.none
        self.cloudSyncStatus = initialCloudStatus ?? .none
    }

    @inline(never)
    private static func computeInitialCloudStatus(values: URLResourceValues?, isNavFolder: Bool) -> CloudSyncStatus {
        guard let values else { return .none }
        let hasCloudError = (values.ubiquitousItemDownloadingError != nil)
            || (values.ubiquitousItemUploadingError != nil)
            || (values.ubiquitousItemHasUnresolvedConflicts ?? false)
        return resolveCloudSyncStatus(
            isUbiquitous: values.isUbiquitousItem ?? false,
            isExcluded: values.ubiquitousItemIsExcludedFromSync ?? false,
            downloadingStatus: values.ubiquitousItemDownloadingStatus,
            isDownloading: values.ubiquitousItemIsDownloading ?? false,
            isUploading: values.ubiquitousItemIsUploading ?? false,
            isUploaded: values.ubiquitousItemIsUploaded,
            hasError: hasCloudError,
            isDirectory: isNavFolder,
            isRecursivelyDownloaded: nil
        )
    }

    static func formattedSize(_ bytes: Int64?) -> String {
        guard let bytes = bytes else { return "--" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func formattedDate(_ date: Date?) -> String {
        guard let date = date else { return "--" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return DateFormatters.timeOnly.string(from: date)
        } else if calendar.isDateInYesterday(date) {
            return L("昨天 ", "Yesterday ") + DateFormatters.timeOnly.string(from: date)
        } else {
            return DateFormatters.fullDate.string(from: date)
        }
    }

    static func sort(
        _ items: [FileItem],
        by column: FileSortColumn,
        ascending: Bool,
        foldersFirst: Bool = true,
        sizeResolver: ((FileItem) -> Int64?)? = nil
    ) -> [FileItem] {
        // 预先解析待排序字节数，避免排序比较器内对同一条目重复查询缓存加锁。
        let resolvedSizes: [URL: Int64]? = (column == .size && sizeResolver != nil)
            ? Dictionary(uniqueKeysWithValues: items.compactMap { item in
                guard let bytes = sizeResolver?(item) ?? item.fileSize else { return nil }
                return (item.url.standardizedFileURL, bytes)
            })
            : nil

        return items.sorted { lhs, rhs in
            if foldersFirst && lhs.isNavigableFolder != rhs.isNavigableFolder {
                return lhs.isNavigableFolder
            }
            if column == .size {
                let s1 = resolvedSizes?[lhs.url.standardizedFileURL] ?? lhs.fileSize
                let s2 = resolvedSizes?[rhs.url.standardizedFileURL] ?? rhs.fileSize
                switch (s1, s2) {
                case let (v1?, v2?):
                    if v1 != v2 {
                        return ascending ? (v1 < v2) : (v1 > v2)
                    }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                case (_?, nil):
                    // 无论升序还是降序，已算出真实大小的条目始终排在尚未算出或无大小的条目之前。
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            }
            let result: ComparisonResult
            switch column {
            case .name:
                result = lhs.name.localizedStandardCompare(rhs.name)
            case .dateModified:
                let d1 = lhs.modificationDate ?? .distantPast
                let d2 = rhs.modificationDate ?? .distantPast
                result = d1.compare(d2)
            case .size:
                result = .orderedSame
            case .kind:
                let cmp = lhs.kindDescription.localizedStandardCompare(rhs.kindDescription)
                result = (cmp == .orderedSame) ? lhs.name.localizedStandardCompare(rhs.name) : cmp
            }
            if result == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return ascending ? (result == .orderedAscending) : (result == .orderedDescending)
        }
    }
}

private enum DateFormatters {
    static let timeOnly: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    static let fullDate: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy/MM/dd HH:mm"
        return df
    }()
}

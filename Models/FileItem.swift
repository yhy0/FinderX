import AppKit
import Foundation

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

    var isNavigableFolder: Bool {
        isDirectory && !isPackage
    }

    private static let iconCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 128
        return c
    }()

    static func clearIconCache() {
        iconCache.removeAllObjects()
    }

    var icon: NSImage {
        // 应用包（.app）与挂载根目录使用路径专属图标；常规文件与普通文件夹按类型共享栅格化 16×16 紧凑图标，
        // 避免成百上千个同类文件各自持有包含 1024×1024 多级 ImageRep 的肥胖 NSImage。
        if isPackage || url.path == "/" || url.deletingLastPathComponent().path == "/Volumes" {
            let img = NSWorkspace.shared.icon(forFile: url.path)
            img.size = NSSize(width: 16, height: 16)
            return img
        }
        let ext = url.pathExtension.lowercased()
        let cacheKey: NSString = isDirectory
            ? "__folder__"
            : (ext.isEmpty ? "__file_no_ext__" : ("ext:" + ext) as NSString)

        if let cached = Self.iconCache.object(forKey: cacheKey) {
            return cached
        }
        let raw = NSWorkspace.shared.icon(forFile: url.path)
        let compact = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            raw.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        Self.iconCache.setObject(compact, forKey: cacheKey)
        return compact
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
        let resolved = (try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription)
            ?? (isDirectory ? L("文件夹", "Folder") : L("文稿", "Document"))
        if !ext.isEmpty {
            kindCacheLock.lock()
            kindCache[ext] = resolved
            kindCacheLock.unlock()
        }
        return resolved
    }

    init?(url: URL) {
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
        if getxattr(url.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0) > 0 {
            self.tagNames = (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
        } else {
            self.tagNames = []
        }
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

    static func sort(_ items: [FileItem], by column: FileSortColumn, ascending: Bool, foldersFirst: Bool = true) -> [FileItem] {
        items.sorted { lhs, rhs in
            if foldersFirst && lhs.isNavigableFolder != rhs.isNavigableFolder {
                return lhs.isNavigableFolder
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
                let s1 = lhs.fileSize ?? -1
                let s2 = rhs.fileSize ?? -1
                if s1 == s2 {
                    result = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    result = s1 < s2 ? .orderedAscending : .orderedDescending
                }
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

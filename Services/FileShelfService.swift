import AppKit
import Foundation

extension Notification.Name {
    static let fileShelfDidChange = Notification.Name("FinderXFileShelfDidChange")
}

struct FileShelfItem: Identifiable, Codable, Hashable {
    let id: UUID
    let path: String
    let addedAt: Date
    var isPinned: Bool
    var cachedIsDirectory: Bool?
    var cachedFileSize: Int64?

    var url: URL {
        URL(fileURLWithPath: path)
    }

    var fileName: String {
        url.lastPathComponent
    }

    var parentDisplayName: String {
        url.deletingLastPathComponent().lastPathComponent
    }

    var existsOnDisk: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    var isDirectory: Bool {
        if let cached = cachedIsDirectory { return cached }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    var fileSizeText: String {
        if isDirectory {
            return L("文件夹", "Folder")
        }
        if let size = cachedFileSize {
            return FileItem.formattedSize(size)
        }
        return "—"
    }

    static func make(url: URL) -> FileShelfItem {
        let std = url.standardizedFileURL
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir)
        let size: Int64? = (!exists || isDir.boolValue)
            ? nil
            : (try? std.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
        return FileShelfItem(
            id: UUID(),
            path: std.path,
            addedAt: Date(),
            isPinned: false,
            cachedIsDirectory: isDir.boolValue,
            cachedFileSize: size
        )
    }
}

@MainActor
final class FileShelfService {
    static let shared = FileShelfService()

    private let storageKey = "FinderX.FileShelfItems.v1"
    private(set) var items: [FileShelfItem] = []

    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }

    private init() {
        load()
    }

    @discardableResult
    func add(urls: [URL]) -> Int {
        var existingPaths = Set(items.map(\.path))
        var addedCount = 0
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { continue }
            guard existingPaths.insert(url.path).inserted else { continue }
            let item = FileShelfItem.make(url: url)
            items.insert(item, at: firstUnpinnedInsertionIndex())
            addedCount += 1
        }
        if addedCount > 0 {
            saveAndNotify()
        }
        return addedCount
    }

    func remove(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: idx)
        saveAndNotify()
    }

    func remove(ids: Set<UUID>) {
        let before = items.count
        items.removeAll { ids.contains($0.id) }
        if items.count != before {
            saveAndNotify()
        }
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: idx)
        item.isPinned.toggle()
        if item.isPinned {
            items.insert(item, at: 0)
        } else {
            items.insert(item, at: firstUnpinnedInsertionIndex())
        }
        saveAndNotify()
    }

    func clearUnpinned() {
        let before = items.count
        items.removeAll { !$0.isPinned }
        if items.count != before {
            saveAndNotify()
        }
    }

    func clearAll() {
        guard !items.isEmpty else { return }
        items.removeAll()
        saveAndNotify()
    }

    func pruneMissingFiles() {
        let before = items.count
        var updated = false
        items = items.compactMap { item in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDir) else {
                return nil
            }
            if item.cachedIsDirectory == nil || (!isDir.boolValue && item.cachedFileSize == nil) {
                var copy = item
                copy.cachedIsDirectory = isDir.boolValue
                if !isDir.boolValue {
                    copy.cachedFileSize = (try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
                }
                updated = true
                return copy
            }
            return item
        }
        if items.count != before || updated {
            saveAndNotify()
        }
    }

    func copyAllToPasteboard() {
        let validURLs = items.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !validURLs.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(validURLs as [NSURL])
    }

    private func firstUnpinnedInsertionIndex() -> Int {
        items.firstIndex(where: { !$0.isPinned }) ?? items.count
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([FileShelfItem].self, from: data) else {
            return
        }
        items = decoded.filter(\.existsOnDisk)
    }

    private func saveAndNotify() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: .fileShelfDidChange, object: self)
    }
}

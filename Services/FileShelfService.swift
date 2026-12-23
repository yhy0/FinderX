import AppKit
import Foundation

extension Notification.Name {
    static let fileShelfDidChange = Notification.Name("FinderXFileShelfDidChange")
    static let fileShelfCountdownDidTick = Notification.Name("FinderXFileShelfCountdownDidTick")
}

struct FileShelfItem: Identifiable, Codable, Hashable {
    let id: UUID
    let path: String
    var addedAt: Date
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

    /// 倒计时是否处于暂停状态（暂停时冻结所有未固定条目的剩余时间）。
    private(set) var isCountdownPaused: Bool = false
    private var pausedAt: Date?
    private var lifecycleTimer: Timer?

    /// 记录由暂存架主动写入系统剪贴板时的 changeCount，避免自动收束监听产生自我回环。
    private(set) var lastSelfPasteboardChangeCount: Int = -1

    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }
    var hasUnpinnedItems: Bool { items.contains { !$0.isPinned } }

    var configuredTTLSeconds: Int {
        AppSettings.shared.fileShelfTTLSeconds
    }

    private init() {
        load()
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
        pruneExpiredItemsIfNeeded(notify: false)
        syncLifecycleTimer()
    }

    deinit {
        lifecycleTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange() {
        pruneExpiredItemsIfNeeded(notify: true)
        syncLifecycleTimer()
        NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
    }

    /// 返回距离下一条未固定项目到期自动清理还剩的秒数；若已设为「永不自动清理」或当前无未固定条目，则返回 nil。
    func remainingSecondsForNextExpiration(now: Date = Date()) -> Int? {
        let ttl = configuredTTLSeconds
        guard ttl > 0 else { return nil }
        guard let oldestUnpinned = items.filter({ !$0.isPinned }).map(\.addedAt).min() else {
            return nil
        }
        let referenceTime = (isCountdownPaused ? (pausedAt ?? now) : now)
        let elapsed = max(0, referenceTime.timeIntervalSince(oldestUnpinned))
        let remaining = max(0, TimeInterval(ttl) - elapsed)
        return Int(ceil(remaining))
    }

    /// 返回单条未固定条目的剩余秒数（供界面提示使用）。
    func remainingSeconds(for item: FileShelfItem, now: Date = Date()) -> Int? {
        let ttl = configuredTTLSeconds
        guard ttl > 0, !item.isPinned else { return nil }
        let referenceTime = (isCountdownPaused ? (pausedAt ?? now) : now)
        let elapsed = max(0, referenceTime.timeIntervalSince(item.addedAt))
        let remaining = max(0, TimeInterval(ttl) - elapsed)
        return Int(ceil(remaining))
    }

    func toggleCountdownPause() {
        setCountdownPaused(!isCountdownPaused)
    }

    func setCountdownPaused(_ paused: Bool) {
        guard isCountdownPaused != paused else { return }
        if paused {
            isCountdownPaused = true
            pausedAt = Date()
            lifecycleTimer?.invalidate()
            lifecycleTimer = nil
        } else {
            if let pausedAt {
                let now = Date()
                var updated = false
                for idx in items.indices where !items[idx].isPinned {
                    let effectivePauseStart = max(pausedAt, items[idx].addedAt)
                    let shift = max(0, now.timeIntervalSince(effectivePauseStart))
                    if shift > 0 {
                        items[idx].addedAt = min(now, items[idx].addedAt.addingTimeInterval(shift))
                        updated = true
                    }
                }
                if updated {
                    persistOnly()
                }
            }
            self.pausedAt = nil
            isCountdownPaused = false
            pruneExpiredItemsIfNeeded(notify: true)
            syncLifecycleTimer()
        }
        NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
    }

    /// 重置当前所有未固定条目的生命周期倒计时（重新从完整时长开始计时）。
    func resetAllUnpinnedTimers() {
        let now = Date()
        var touched = false
        for idx in items.indices where !items[idx].isPinned {
            items[idx].addedAt = now
            touched = true
        }
        if isCountdownPaused {
            pausedAt = now
        }
        if touched {
            persistOnly()
        }
        syncLifecycleTimer()
        NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
    }

    @discardableResult
    func add(urls: [URL]) -> Int {
        var existingPaths = Set(items.map(\.path))
        var addedCount = 0
        let now = Date()
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { continue }
            if existingPaths.contains(url.path) {
                // 若文件已在暂存架中且未固定，刷新其生命周期计时，避免刚重新拖入就马上过期
                if let idx = items.firstIndex(where: { $0.path == url.path && !$0.isPinned }) {
                    items[idx].addedAt = now
                }
                continue
            }
            existingPaths.insert(url.path)
            var item = FileShelfItem.make(url: url)
            item.addedAt = now
            items.insert(item, at: firstUnpinnedInsertionIndex())
            addedCount += 1
        }
        if addedCount > 0 {
            saveAndNotify()
        } else {
            persistOnly()
            NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
        }
        syncLifecycleTimer()
        return addedCount
    }

    func remove(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: idx)
        saveAndNotify()
        syncLifecycleTimer()
    }

    func remove(ids: Set<UUID>) {
        let before = items.count
        items.removeAll { ids.contains($0.id) }
        if items.count != before {
            saveAndNotify()
            syncLifecycleTimer()
        }
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: idx)
        item.isPinned.toggle()
        if item.isPinned {
            items.insert(item, at: 0)
        } else {
            // 取消固定时重新开始计算生命周期，避免刚取消固定就立即被清理
            item.addedAt = Date()
            items.insert(item, at: firstUnpinnedInsertionIndex())
        }
        saveAndNotify()
        syncLifecycleTimer()
    }

    func clearUnpinned() {
        let before = items.count
        items.removeAll { !$0.isPinned }
        if items.count != before {
            saveAndNotify()
            syncLifecycleTimer()
        }
    }

    func clearAll() {
        guard !items.isEmpty else { return }
        items.removeAll()
        saveAndNotify()
        syncLifecycleTimer()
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
            syncLifecycleTimer()
        }
    }

    func markSelfPasteboardWrite() {
        lastSelfPasteboardChangeCount = NSPasteboard.general.changeCount
    }

    func copyAllToPasteboard() {
        let validURLs = items.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !validURLs.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(validURLs as [NSURL])
        markSelfPasteboardWrite()
    }

    // MARK: - Lifecycle Timer (Strictly clears shelf list entries ONLY; never touches files on disk)

    private func syncLifecycleTimer() {
        let shouldRun = !isCountdownPaused && configuredTTLSeconds > 0 && hasUnpinnedItems
        if shouldRun {
            guard lifecycleTimer == nil else { return }
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleLifecycleTick()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            lifecycleTimer = timer
        } else {
            lifecycleTimer?.invalidate()
            lifecycleTimer = nil
        }
    }

    private func handleLifecycleTick() {
        pruneExpiredItemsIfNeeded(notify: true)
        syncLifecycleTimer()
        NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
    }

    private func pruneExpiredItemsIfNeeded(notify: Bool) {
        let ttl = configuredTTLSeconds
        guard ttl > 0, !isCountdownPaused else { return }
        let now = Date()
        let before = items.count
        // 仅从暂存架内存与持久化列表中移除超时未固定条目，绝不触碰磁盘原文件
        items.removeAll { item in
            !item.isPinned && now.timeIntervalSince(item.addedAt) >= TimeInterval(ttl)
        }
        if items.count != before {
            if notify {
                saveAndNotify()
            } else {
                persistOnly()
            }
        }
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

    private func persistOnly() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func saveAndNotify() {
        persistOnly()
        NotificationCenter.default.post(name: .fileShelfDidChange, object: self)
        NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
    }
}

import AppKit
import Foundation

extension Notification.Name {
    static let fileShelfDidChange = Notification.Name("FinderXFileShelfDidChange")
    static let fileShelfCountdownDidTick = Notification.Name("FinderXFileShelfCountdownDidTick")
}

/// Identity captured while validating a shelf item, not during every frame/cell render.
/// Missing metadata intentionally disables stable preview caching for that item.
struct ShelfPreviewIdentity: Codable, Hashable, Sendable {
    let path: String
    let modificationDate: Date
    let size: Int64
    let fileNumber: UInt64?
    let volumeNumber: UInt64?

    var cacheKey: String {
        "\(path)|\(modificationDate.timeIntervalSinceReferenceDate.bitPattern)|\(size)|\(fileNumber.map(String.init) ?? "-")|\(volumeNumber.map(String.init) ?? "-")"
    }

    static func read(_ path: String) -> ShelfPreviewIdentity? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? NSNumber else { return nil }
        return Self(path: path, modificationDate: date, size: size.int64Value,
                    fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
                    volumeNumber: (attributes[.systemNumber] as? NSNumber)?.uint64Value)
    }
}

enum ShelfLifecycleSchedule {
    static func oldestUnpinned(in items: [FileShelfItem]) -> Date? {
        items.lazy.filter { !$0.isPinned }.map(\.addedAt).min()
    }

    static func deadline(oldest: Date?, ttl: Int, paused: Bool) -> Date? {
        guard !paused, ttl > 0, let oldest else { return nil }
        return oldest.addingTimeInterval(TimeInterval(ttl))
    }
}

/// Existing lifecycle deadline represented for display only. This never
/// expires a file or guesses a countdown for a pinned/keep-forever shelf.
enum FileShelfCountdownTone: Equatable, Sendable {
    case neutral, accent, warning
}

enum FileShelfCountdownState: Equatable, Sendable {
    case keeping, pinned, running(Int), paused(Int?)

    /// The shelf header, collapsed shelf and Dock countdown all describe the
    /// same deadline. A paused shelf uses the same amber reminder as the
    /// final minute, but neither is a reason to reorder Dock activities.
    var tone: FileShelfCountdownTone {
        switch self {
        case .keeping, .pinned: return .neutral
        case .paused: return .warning
        case .running(let remaining): return remaining <= 60 ? .warning : .accent
        }
    }

    static func duration(_ seconds:Int)->String {
        let clamped=max(0,seconds),h=clamped/3600,m=(clamped%3600)/60,s=clamped%60
        return h > 0 ? String(format:"%d:%02d:%02d",h,m,s) : String(format:"%02d:%02d",m,s)
    }
}

struct FileShelfItem: Identifiable, Codable, Hashable {
    let id: UUID
    let path: String
    var addedAt: Date
    var isPinned: Bool
    var cachedIsDirectory: Bool?
    var cachedFileSize: Int64?
    var cachedPreviewIdentity: ShelfPreviewIdentity?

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
            cachedFileSize: size,
            cachedPreviewIdentity: ShelfPreviewIdentity.read(std.path)
        )
    }
}

@MainActor
final class FileShelfService {
    #if DEBUG
    private static let liveShared = FileShelfService()
    private static var performanceShared: FileShelfService?
    static var shared: FileShelfService { performanceShared ?? liveShared }
    static var isPerformanceFixtureActive: Bool { performanceShared != nil }

    /// An opt-in benchmark receives an empty, in-memory service restricted
    /// to its own disposable temporary directory, never the user's shelf.
    static func beginPerformanceFixture(root: URL, tableLayoutOnly: Bool = false) -> FileShelfService? {
        guard tableLayoutOnly || ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1",
              performanceShared == nil, root.isFileURL else { return nil }
        let safe = root.standardizedFileURL
        let temp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        guard safe.path.hasPrefix(temp.hasSuffix("/") ? temp : temp + "/"),
              FileManager.default.fileExists(atPath: safe.path) else { return nil }
        let fixture = FileShelfService(fixtureRoot: safe)
        performanceShared = fixture
        return fixture
    }

    static func endPerformanceFixture(_ fixture: FileShelfService) {
        guard performanceShared === fixture else { return }
        fixture.lifecycleTimer?.invalidate(); fixture.lifecycleTimer=nil
        fixture.scheduledExpiration=nil
        fixture.countdownDisplayTimer?.invalidate();fixture.countdownDisplayTimer=nil
        fixture.countdownDisplayConsumers.removeAll()
        performanceShared=nil
    }
    #else
    static let shared = FileShelfService()
    #endif

    private let fixtureRoot: URL?
    private let storageKey = "FinderX.FileShelfItems.v1"
    private(set) var items: [FileShelfItem] = []
    private var oldestUnpinnedAddedAt: Date?
    private var itemIndexByPath: [String: Int] = [:]
    private(set) var itemsRevision: UInt64 = 0

    /// 倒计时是否处于暂停状态（暂停时冻结所有未固定条目的剩余时间）。
    private(set) var isCountdownPaused: Bool = false
    private var pausedAt: Date?
    private var lifecycleTimer: Timer?
    private var scheduledExpiration: Date?
    private var countdownDisplayTimer: Timer?
    private var countdownDisplayConsumers = Set<UUID>()
    private var dragSessionActive = false

    func setDragSessionActive(_ active: Bool) {
        guard active != dragSessionActive else { return }
        dragSessionActive = active
        if !active { pruneExpiredItemsIfNeeded(notify: true) }
        syncLifecycleTimer()
    }

    /// 记录由暂存架主动写入系统剪贴板时的 changeCount，避免自动收束监听产生自我回环。
    private(set) var lastSelfPasteboardChangeCount: Int = -1

    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }
    var hasUnpinnedItems: Bool { oldestUnpinnedAddedAt != nil }

    func indexForPath(_ path: String) -> Int? { itemIndexByPath[path] }

    var configuredTTLSeconds: Int {
        fixtureRoot == nil ? AppSettings.shared.fileShelfTTLSeconds : 300
    }

    private init(fixtureRoot: URL? = nil) {
        self.fixtureRoot = fixtureRoot
        if fixtureRoot == nil { load() }
        rebuildDerivedState()
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(didWake), name: .NSSystemClockDidChange, object: nil)
        pruneExpiredItemsIfNeeded(notify: false)
        syncLifecycleTimer()
    }

    deinit {
        lifecycleTimer?.invalidate()
        countdownDisplayTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        guard notification.affectsSettingsDomain(.shelf) else { return }
        pruneExpiredItemsIfNeeded(notify: true)
        syncLifecycleTimer()
        NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
    }

    @objc private func didWake() {
        lifecycleTimer?.invalidate()
        lifecycleTimer = nil
        scheduledExpiration = nil
        pruneExpiredItemsIfNeeded(notify: true)
        syncLifecycleTimer()
        NotificationCenter.default.post(name: .fileShelfCountdownDidTick, object: self)
    }

    /// 返回距离下一条未固定项目到期自动清理还剩的秒数；若已设为「永不自动清理」或当前无未固定条目，则返回 nil。
    func remainingSecondsForNextExpiration(now: Date = Date()) -> Int? {
        let ttl = configuredTTLSeconds
        guard ttl > 0 else { return nil }
        guard let oldestUnpinned = oldestUnpinnedAddedAt else {
            return nil
        }
        let referenceTime = (isCountdownPaused ? (pausedAt ?? now) : now)
        let elapsed = max(0, referenceTime.timeIntervalSince(oldestUnpinned))
        let remaining = max(0, TimeInterval(ttl) - elapsed)
        return Int(ceil(remaining))
    }

    func countdownDisplayState(now:Date = Date())->FileShelfCountdownState? {
        guard !items.isEmpty else { return nil }
        if configuredTTLSeconds <= 0 { return .keeping }
        if !hasUnpinnedItems { return .pinned }
        let remaining=remainingSecondsForNextExpiration(now:now)
        if isCountdownPaused { return .paused(remaining) }
        return remaining.map(FileShelfCountdownState.running)
    }

    /// Both visible shelf surfaces lease the same one-second display clock.
    /// The existing one-shot expiration timer is separate and authoritative.
    @discardableResult
    func beginCountdownDisplay()->UUID {
        let token=UUID()
        countdownDisplayConsumers.insert(token)
        syncCountdownDisplayClock()
        return token
    }

    func endCountdownDisplay(_ token:UUID) {
        countdownDisplayConsumers.remove(token)
        syncCountdownDisplayClock()
    }

    private func syncCountdownDisplayClock() {
        let active = !countdownDisplayConsumers.isEmpty && configuredTTLSeconds > 0 &&
            hasUnpinnedItems && !isCountdownPaused
        guard active else {
            countdownDisplayTimer?.invalidate();countdownDisplayTimer=nil
            return
        }
        guard countdownDisplayTimer == nil else { return }
        let timer=Timer(timeInterval:1,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                NotificationCenter.default.post(name:.fileShelfCountdownDidTick,object:self)
            }
        }
        timer.tolerance=0.15
        countdownDisplayTimer=timer
        RunLoop.main.add(timer,forMode:.common)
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
            scheduledExpiration = nil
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
        syncCountdownDisplayClock()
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
        // Existing indices remain stable while we collect new objects. Insert the batch in
        // reverse order once, matching the old most-recent-first insertion semantics.
        var newItems: [FileShelfItem] = []
        var seenNew = Set<String>()
        var didTouch = false
        var metadataChanged = false
        let now = Date()
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            if let fixtureRoot, !url.path.hasPrefix(fixtureRoot.path.hasSuffix("/") ? fixtureRoot.path : fixtureRoot.path + "/") { continue }
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { continue }
            if let idx = itemIndexByPath[url.path], items.indices.contains(idx) {
                // A matching path can now point at a different file. Refresh the preview
                // identity even when pinned; pinned lifetime remains untouched.
                do {
                    if !items[idx].isPinned { items[idx].addedAt = now; didTouch = true }
                    let identity = ShelfPreviewIdentity.read(url.path)
                    if identity != items[idx].cachedPreviewIdentity {
                        items[idx].cachedPreviewIdentity = identity
                        if items[idx].cachedIsDirectory == false {
                            items[idx].cachedFileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
                        }
                        metadataChanged = true
                    }
                }
                continue
            }
            guard seenNew.insert(url.path).inserted else { continue }
            var item = FileShelfItem.make(url: url)
            item.addedAt = now
            newItems.append(item)
        }
        let addedCount = newItems.count
        if addedCount > 0 { items.insert(contentsOf: newItems.reversed(), at: firstUnpinnedInsertionIndex()) }
        if addedCount > 0 || metadataChanged {
            saveAndNotify()
        } else if didTouch {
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
            let identity = ShelfPreviewIdentity.read(item.path)
            let size: Int64? = isDir.boolValue ? nil
                : ((identity != item.cachedPreviewIdentity || item.cachedFileSize == nil)
                    ? (try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
                    : item.cachedFileSize)
            if item.cachedIsDirectory != isDir.boolValue || item.cachedFileSize != size || item.cachedPreviewIdentity != identity {
                var copy = item
                copy.cachedIsDirectory = isDir.boolValue
                copy.cachedFileSize = size
                copy.cachedPreviewIdentity = identity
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

    /// Exactly one wakeup at the nearest expiration. The display clock
    /// ticks separately only while a visible surface requests live countdown.
    private func syncLifecycleTimer() {
        defer { syncCountdownDisplayClock() }
        let deadline = ShelfLifecycleSchedule.deadline(oldest: oldestUnpinnedAddedAt,
                                                       ttl: configuredTTLSeconds, paused: isCountdownPaused || dragSessionActive)
        if deadline == scheduledExpiration, lifecycleTimer != nil { return }
        lifecycleTimer?.invalidate()
        lifecycleTimer = nil
        scheduledExpiration = nil
        guard let deadline else { return }
        let timer = Timer(fire: max(deadline, Date()), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleExpiration() }
        }
        // Never wake earlier than expiry. A small positive tolerance coalesces idle wakes.
        timer.tolerance = min(0.2, max(0, deadline.timeIntervalSinceNow * 0.02))
        scheduledExpiration = deadline
        lifecycleTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func handleExpiration() {
        lifecycleTimer = nil
        scheduledExpiration = nil
        pruneExpiredItemsIfNeeded(notify: true)
        syncLifecycleTimer()
    }

    private func pruneExpiredItemsIfNeeded(notify: Bool) {
        let ttl = configuredTTLSeconds
        guard ttl > 0, !isCountdownPaused, !dragSessionActive else { return }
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

    private func rebuildDerivedState() {
        oldestUnpinnedAddedAt = ShelfLifecycleSchedule.oldestUnpinned(in: items)
        itemIndexByPath.removeAll(keepingCapacity: true)
        for (index, item) in items.enumerated() { itemIndexByPath[item.path] = index }
        itemsRevision &+= 1
    }

    private func persistOnly() {
        rebuildDerivedState()
        guard fixtureRoot == nil else { return }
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

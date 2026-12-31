import Darwin
import Foundation

/// Resolves cloud sync statuses off the main thread so directory clicks on CloudStorage /
/// iCloud Drive never block on FileProvider RPCs.
enum CloudSyncStatusResolver {
    private static let loadOnce: Void = {
        _ = dlopen("/System/Library/Frameworks/FileProvider.framework/FileProvider", RTLD_LAZY)
    }()
    private static let queue = DispatchQueue(label: "FinderX.cloud.status", qos: .utility, attributes: .concurrent)

    static func resolveAsync(
        items: [FileItem],
        maxItems: Int = 80,
        timeout: TimeInterval = 1.2,
        completion: @escaping @MainActor ([URL: CloudSyncStatus]) -> Void
    ) {
        let targets = Array(items.prefix(maxItems))
        guard !targets.isEmpty else { return }

        queue.async {
            let lock = NSLock()
            var results: [URL: CloudSyncStatus] = [:]
            var folderURLs: [URL] = []

            for item in targets {
                if item.isNavigableFolder {
                    folderURLs.append(item.url)
                    continue
                }
                if let values = try? item.url.resourceValues(forKeys: FileItem.cloudResourceKeys) {
                    let hasError = (values.ubiquitousItemDownloadingError != nil) || (values.ubiquitousItemUploadingError != nil)
                    let status = FileItem.resolveCloudSyncStatus(
                        isUbiquitous: values.isUbiquitousItem ?? false,
                        isExcluded: values.ubiquitousItemIsExcludedFromSync ?? false,
                        downloadingStatus: values.ubiquitousItemDownloadingStatus,
                        isDownloading: values.ubiquitousItemIsDownloading ?? false,
                        isUploading: values.ubiquitousItemIsUploading ?? false,
                        isUploaded: values.ubiquitousItemIsUploaded,
                        hasError: hasError,
                        isDirectory: false,
                        isRecursivelyDownloaded: nil
                    )
                    CloudSyncStatusCache.shared.store(status, for: item.url)
                    lock.lock()
                    results[item.url] = status
                    lock.unlock()
                }
            }

            if !folderURLs.isEmpty {
                let folderStatuses = resolveFolderStatuses(for: folderURLs, timeout: timeout)
                lock.lock()
                for (url, status) in folderStatuses {
                    CloudSyncStatusCache.shared.store(status, for: url)
                    results[url] = status
                }
                lock.unlock()
            }

            lock.lock()
            let snapshot = results
            lock.unlock()
            guard !snapshot.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(snapshot)
                }
            }
        }
    }

    static func resolveFolderStatuses(for urls: [URL], timeout: TimeInterval = 1.2) -> [URL: CloudSyncStatus] {
        guard !urls.isEmpty else { return [:] }
        _ = loadOnce
        guard let cls = NSClassFromString("FPItemManager") as? NSObject.Type else { return [:] }
        let defaultSel = NSSelectorFromString("defaultManager")
        let fetchSel = NSSelectorFromString("fetchItemForURL:completionHandler:")
        guard let mgr = cls.perform(defaultSel)?.takeUnretainedValue() as AnyObject?,
              mgr.responds(to: fetchSel) else {
            return [:]
        }

        typealias FetchIMP = @convention(c) (AnyObject, Selector, NSURL, @escaping (NSObject?, NSError?) -> Void) -> Void
        let imp = unsafeBitCast(mgr.method(for: fetchSel), to: FetchIMP.self)

        let lock = NSLock()
        var results: [URL: CloudSyncStatus] = [:]
        let group = DispatchGroup()

        func boolValue(_ item: NSObject, key: String) -> Bool? {
            guard item.responds(to: NSSelectorFromString(key)) else { return nil }
            return item.value(forKey: key) as? Bool
        }

        for url in urls {
            group.enter()
            imp(mgr, fetchSel, url as NSURL) { item, _ in
                defer { group.leave() }
                guard let item else { return }
                let excluded = boolValue(item, key: "isExcludedFromSync") ?? false
                let downloading = boolValue(item, key: "isDownloading") ?? false
                let uploading = boolValue(item, key: "isUploading") ?? false
                let uploaded = boolValue(item, key: "isUploaded")
                let recDownloaded = boolValue(item, key: "isRecursivelyDownloaded")
                let status = FileItem.resolveCloudSyncStatus(
                    isUbiquitous: true,
                    isExcluded: excluded,
                    downloadingStatus: .current,
                    isDownloading: downloading,
                    isUploading: uploading,
                    isUploaded: uploaded,
                    hasError: false,
                    isDirectory: true,
                    isRecursivelyDownloaded: recDownloaded
                )
                lock.lock()
                results[url] = status
                lock.unlock()
            }
        }

        _ = group.wait(timeout: .now() + timeout)
        lock.lock()
        let snapshot = results
        lock.unlock()
        return snapshot
    }
}

enum DirectoryReader {
    static func items(at directory: URL) throws -> [FileItem] {
        let isRemote = NetworkServerService.isRemoteVolume(directory)
        let isCloud = NetworkServerService.isCloudManagedPath(directory)
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(FileItem.resourceKeys)
        )
        return urls.compactMap { url in
            let cachedCloud: CloudSyncStatus? = isCloud ? CloudSyncStatusCache.shared.cachedStatus(for: url) : CloudSyncStatus.none
            return FileItem(url: url, skipExtendedAttributes: isRemote, initialCloudStatus: cachedCloud)
        }
    }
}

/// One watcher and one scan per open directory, shared by all of its panes.
@MainActor
final class DirectoryContents {
    static let shared = DirectoryContents()
    typealias Snapshot = Result<[FileItem], Error>

    private final class Entry {
        let id = UUID()
        let url: URL
        var observers: [UUID: (Snapshot) -> Void] = [:]
        var watcher: DirectoryWatcher?
        var snapshot: Snapshot?
        var pending: DispatchWorkItem?
        var settleWork: DispatchWorkItem?
        var revision = 0
        var reading = false

        init(url: URL) { self.url = url }
    }

    private struct CachedSnapshot {
        let items: [FileItem]
        let storedAt: TimeInterval
        var lastAccessedAt: TimeInterval
    }
    private var recentSnapshots: [String: CachedSnapshot] = [:]
    private static let maxCachedSnapshots = 64

    private let read: (URL) throws -> [FileItem]
    private let observeDisk: Bool
    private let notifications: NotificationCenter
    private var notification: NSObjectProtocol?
    private var entries: [String: Entry] = [:]

    func cachedItems(for url: URL) -> [FileItem]? {
        let key = url.standardizedFileURL.path
        let now = ProcessInfo.processInfo.systemUptime
        let isRemoteOrCloud = NetworkServerService.isRemoteVolume(url) || NetworkServerService.isCloudManagedPath(url)
        let ttl: TimeInterval = isRemoteOrCloud ? 120 : 15
        guard var cached = recentSnapshots[key], now - cached.storedAt <= ttl else {
            recentSnapshots.removeValue(forKey: key)
            return nil
        }
        cached.lastAccessedAt = now
        recentSnapshots[key] = cached
        return cached.items
    }

    private func storeCachedSnapshot(_ items: [FileItem], for url: URL) {
        let key = url.standardizedFileURL.path
        let now = ProcessInfo.processInfo.systemUptime
        if recentSnapshots.count >= Self.maxCachedSnapshots, recentSnapshots[key] == nil,
           let oldest = recentSnapshots.min(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt })?.key {
            recentSnapshots.removeValue(forKey: oldest)
        }
        recentSnapshots[key] = CachedSnapshot(items: items, storedAt: now, lastAccessedAt: now)
    }

    private func revalidateThreshold(for url: URL) -> TimeInterval {
        if NetworkServerService.isRemoteVolume(url) { return 4.0 }
        if NetworkServerService.isCloudManagedPath(url) { return 3.0 }
        return 0.5
    }

    init(read: @escaping (URL) throws -> [FileItem] = DirectoryReader.items,
         observeDisk: Bool = true, notifications: NotificationCenter = .default) {
        self.read = read
        self.observeDisk = observeDisk
        self.notifications = notifications
        notification = notifications.addObserver(forName: .directoryContentsDidChange, object: nil, queue: .main) { [weak self] note in
            guard let url = note.object as? URL else { return }
            Task { @MainActor in self?.refreshIncludingObservedAncestors(url) }
        }
    }

    deinit {
        if let notification { notifications.removeObserver(notification) }
    }

    func observe(_ url: URL, _ observer: @escaping (Snapshot) -> Void) -> UUID {
        let key = url.standardizedFileURL.path
        let token = UUID()
        if let entry = entries[key] {
            entry.observers[token] = observer
            if let snapshot = entry.snapshot { observer(snapshot) }
            return token
        }

        let entry = Entry(url: URL(fileURLWithPath: key, isDirectory: true))
        entry.observers[token] = observer
        entries[key] = entry
        attachWatcher(to: entry)

        if let cached = cachedItems(for: entry.url) {
            let snapshot: Snapshot = .success(cached)
            entry.snapshot = snapshot
            observer(snapshot)
            let age = ProcessInfo.processInfo.systemUptime - (recentSnapshots[key]?.storedAt ?? 0)
            if age > revalidateThreshold(for: entry.url) {
                schedule(entry, delay: 0.05)
            }
            return token
        }

        schedule(entry, delay: 0)
        return token
    }

    func removeObserver(_ token: UUID, from url: URL) {
        let key = url.standardizedFileURL.path
        guard let entry = entries[key] else { return }
        entry.observers.removeValue(forKey: token)
        if entry.observers.isEmpty {
            entry.pending?.cancel()
            entry.settleWork?.cancel()
            entry.watcher?.stop()
            entries.removeValue(forKey: key)
        }
    }

    func isObserved(_ url: URL) -> Bool {
        guard let entry = entries[url.standardizedFileURL.path] else { return false }
        return !entry.observers.isEmpty
    }

    func refresh(_ url: URL) {
        let key = url.standardizedFileURL.path
        recentSnapshots.removeValue(forKey: key)
        guard let entry = entries[key] else { return }
        entry.revision += 1
        if !entry.reading { schedule(entry) }
    }

    /// Event batches may contain thousands of nested paths; only active
    /// directory readers need a new direct-list snapshot.
    func refreshObservedDirectories(_ paths: Set<String>) {
        for key in Array(entries.keys) where paths.contains(key) {
            if let entry = entries[key] { refresh(entry.url) }
        }
    }

    private func refreshIncludingObservedAncestors(_ url: URL) {
        var cursor = url.standardizedFileURL
        var visited = Set<String>()
        while visited.insert(cursor.path).inserted {
            if entries[cursor.path] != nil {
                refresh(cursor)
            }
            if cursor.path == "/" { break }
            cursor.deleteLastPathComponent()
        }
    }

    private func attachWatcher(to entry: Entry) {
        guard observeDisk else { return }
        let url = entry.url
        // Skip synchronous open(O_EVTONLY) on SMB/network volumes to avoid main-thread stalls.
        if NetworkServerService.isRemoteVolume(url) { return }
        let isCloud = NetworkServerService.isCloudManagedPath(url)
        let id = entry.id
        entry.watcher?.stop()
        entry.watcher = DirectoryWatcher(url: url, debounce: isCloud ? 0.6 : 0) { [weak self] in
            guard let self, self.entries[url.path]?.id == id else { return }
            if !isCloud { FolderSizeCalculator.shared.invalidate(containing: url) }
            self.refresh(url)
        }
    }

    private func schedule(_ entry: Entry, delay: TimeInterval = 0.12) {
        entry.pending?.cancel()
        let work = DispatchWorkItem { [weak self, weak entry] in
            guard let self, let entry else { return }
            self.load(entry)
        }
        entry.pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func load(_ entry: Entry) {
        let url = entry.url
        let key = url.path
        let id = entry.id
        guard entries[key] === entry, !entry.reading else { return }
        entry.pending = nil
        entry.reading = true
        let revision = entry.revision
        let read = read
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = Result { try read(url) }
            DispatchQueue.main.async { [weak self] in
                guard let self, let entry = self.entries[key], entry.id == id else { return }
                entry.reading = false
                guard entry.revision == revision else {
                    self.schedule(entry)
                    return
                }
                let previousSnapshot = entry.snapshot
                if case .failure? = previousSnapshot, case .success = snapshot {
                    self.attachWatcher(to: entry)
                }
                entry.snapshot = snapshot
                if case .success(let newItems) = snapshot {
                    self.storeCachedSnapshot(newItems, for: entry.url)
                }
                if self.observeDisk,
                   case .success(let oldItems)? = previousSnapshot,
                   case .success(let newItems) = snapshot {
                    let oldPaths = Set(oldItems.map { $0.url.standardizedFileURL.path })
                    let added = newItems.filter { !oldPaths.contains($0.url.standardizedFileURL.path) }
                    if !added.isEmpty {
                        for item in added where item.isDirectory {
                            FolderSizeCalculator.shared.invalidate(containing: item.url, includingDescendants: true)
                        }
                        self.scheduleSettleCheck(for: entry, items: Array(added.prefix(32)), attempt: 0)
                    }
                }
                for observer in Array(entry.observers.values) { observer(snapshot) }
            }
        }
    }

    private struct ItemProbe {
        let url: URL
        let isDirectory: Bool
        let size: Int64?
        let modified: Date?
    }

    private func scheduleSettleCheck(for entry: Entry, items: [FileItem], attempt: Int) {
        let probes = items.map {
            ItemProbe(url: $0.url.standardizedFileURL, isDirectory: $0.isDirectory, size: $0.fileSize, modified: $0.modificationDate)
        }
        scheduleSettleCheck(for: entry, probes: probes, attempt: attempt)
    }

    private func scheduleSettleCheck(for entry: Entry, probes: [ItemProbe], attempt: Int) {
        guard observeDisk, !probes.isEmpty, attempt < 4 else { return }
        entry.settleWork?.cancel()
        let key = entry.url.path
        let id = entry.id
        let delay: TimeInterval = attempt == 0 ? 1.0 : 2.0
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.entries[key]?.id == id else { return }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var changed = false
                var changedDirs: [URL] = []
                var updatedProbes: [ItemProbe] = []
                updatedProbes.reserveCapacity(probes.count)
                for probe in probes {
                    let keys: Set<URLResourceKey> = [.totalFileSizeKey, .fileSizeKey, .contentModificationDateKey]
                    guard let vals = try? probe.url.resourceValues(forKeys: keys) else { continue }
                    let currentMod = vals.contentModificationDate
                    let currentSize: Int64? = probe.isDirectory ? nil : (vals.totalFileSize ?? vals.fileSize).map(Int64.init)
                    let itemChanged = (currentMod != probe.modified) || (!probe.isDirectory && currentSize != probe.size)
                    if itemChanged {
                        changed = true
                        if probe.isDirectory { changedDirs.append(probe.url) }
                    }
                    updatedProbes.append(ItemProbe(url: probe.url, isDirectory: probe.isDirectory, size: currentSize, modified: currentMod))
                }
                guard changed else { return }
                for dir in changedDirs {
                    FolderSizeCalculator.shared.invalidate(containing: dir, includingDescendants: true)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, let entry = self.entries[key], entry.id == id else { return }
                    self.refresh(entry.url)
                    self.scheduleSettleCheck(for: entry, probes: updatedProbes, attempt: attempt + 1)
                }
            }
        }
        entry.settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

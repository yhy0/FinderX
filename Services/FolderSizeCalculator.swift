import Foundation

extension Notification.Name {
    static let folderSizeDidInvalidate = Notification.Name("FinderX.folderSizeDidInvalidate")
}

/// Asynchronously computes directory and package (.app/.bundle) sizes on a bounded background queue with in-memory caching
/// and throttled live incremental progress callbacks.
final class FolderSizeCalculator {
    static let shared = FolderSizeCalculator()

    struct Measurement {
        let bytes: Int64
        let state: DirectorySpaceReport.State
    }

    private struct CachedSize {
        let measurement: Measurement
        let modificationDate: Date?
        let expiresAt: TimeInterval
        var refreshAfter: TimeInterval = 0
        var dirty = false
    }

    private struct WatchScope {
        let watcher: FolderSizeEventWatcher
        var touched: TimeInterval
        var owners: Set<UUID>
    }

    // Watch lifecycle runs on the main thread, separate from the scan lock.
    private var watches: [String: WatchScope] = [:]
    private static let maxWatchScopes = 16

    private struct Scan {
        let id = UUID()
        let control = FileOperationCancellation()
        var progressCallbacks: [(URL, Int64) -> Void]
        var callbacks: [(URL, Int64) -> Void]
        var subscribers: [UUID: ((URL, Int64) -> Void, ((URL, Int64) -> Void)?)] = [:]
        var latestBytes: Int64 = 0
        var needsRescan = false
        var attempts = 0
        var started = false
        var hasDemand: Bool { !subscribers.isEmpty || !callbacks.isEmpty }
    }

    private let workQueue: OperationQueue
    private let lock = NSLock()
    private let cacheLifetime: TimeInterval
    private let uptime: () -> TimeInterval
    private let measure: (URL, FileOperationCancellation, @escaping (Int64) -> Void) -> Measurement
    private var cache: [String: CachedSize] = [:]
    private var watchedRoots: Set<String> = [] // protected by lock
    private var changeRevision: UInt64 = 0
    private var cancellationEpoch: UInt64 = 0
    private var inFlight: [String: Scan] = [:]
    private static let maxCacheEntries = 512

    var maxConcurrentOperations: Int {
        workQueue.maxConcurrentOperationCount
    }

    init(
        cacheLifetime: TimeInterval = 300,
        maxConcurrentOperations: Int = 2,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        scanEntryLimit: Int = 200_000,
        measure: ((URL) -> Int64)? = nil
    ) {
        let queue = OperationQueue()
        queue.name = "com.quadfinder.foldersize"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = max(1, maxConcurrentOperations)
        self.workQueue = queue
        self.cacheLifetime = cacheLifetime
        self.uptime = uptime
        if let measure {
            self.measure = { url, _, _ in Measurement(bytes: measure(url), state: .complete) }
        } else {
            self.measure = { url, control, onProgress in
                FolderSizeCalculator.computeDirectorySize(at: url, control: control, entryLimit: max(1,scanEntryLimit), onProgress: onProgress)
            }
        }
    }

    func cachedSize(for url: URL, modifiedAt date: Date? = nil) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        let result = freshMeasurement(at: url.standardizedFileURL.path, modifiedAt: date)
        return result?.state == .complete ? result?.bytes : nil
    }

    func inFlightProgress(for url: URL) -> Int64? {
        let path = url.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        guard let scan = inFlight[path], scan.latestBytes > 0 else { return nil }
        return scan.latestBytes
    }

    func seedRevision() -> UInt64 { lock.withLock { changeRevision } }

    /// Do not let a longer-running space analysis overwrite a newer list
    /// measurement. Only the scanner's exact logical seeds are compatible
    /// with the ordinary list walk, never an allocated-space report total.
    func seedCache(from report: DirectorySpaceReport, ifUnchangedSince revision: UInt64) {
        guard !report.excludedTrash, !report.logicalFolderSizeSeeds.isEmpty else { return }
        let expires = uptime() + max(cacheLifetime, 60)
        lock.lock()
        defer { lock.unlock() }
        guard changeRevision == revision else { return }
        for seed in report.logicalFolderSizeSeeds {
            let path = seed.url.standardizedFileURL.path
            if inFlight[path] == nil, cache[path] == nil {
                cache[path] = CachedSize(measurement: Measurement(bytes: seed.bytes, state: .complete),
                                         modificationDate: seed.modified, expiresAt: expires)
            }
        }
        trimCacheLocked()
    }

    func cachedMeasurement(for url: URL, modifiedAt date: Date? = nil) -> Measurement? {
        lock.withLock { freshMeasurement(at: url.standardizedFileURL.path, modifiedAt: date) }
    }

    /// Retain the last measured value during an incremental refresh, but never
    /// present it as a current exact value.
    func lastMeasurement(for url: URL) -> Measurement? {
        lock.withLock {
            guard let entry = cache[url.standardizedFileURL.path], entry.expiresAt > uptime() else { return nil }
            return entry.measurement
        }
    }

    private func freshMeasurement(at path: String, modifiedAt date: Date?) -> Measurement? {
        guard let entry = cache[path], entry.expiresAt > uptime(), !entry.dirty else { return nil }
        guard date.map({ $0 == entry.modificationDate }) ?? true else {
            cache[path]?.dirty = true
            return nil
        }
        return entry.measurement
    }

    func invalidate(containing url: URL, includingDescendants: Bool = false) {
        _ = invalidate(changes: [.init(path: url.standardizedFileURL.path, subtree: includingDescendants, unreliable: false)])
    }

    @discardableResult
    private func invalidate(changes: [FolderSizeEventWatcher.Change]) -> Set<String> {
        // Build the event-side path sets before taking the cache lock. A large
        // batch must not hold up visible-cell cache lookups on the main thread.
        var ancestors = Set<String>()
        var subtrees = Set<String>()
        for change in changes {
            if change.subtree { subtrees.insert(change.path) }
            var path = change.path
            while ancestors.insert(path).inserted, path != "/" {
                path = (path as NSString).deletingLastPathComponent
                if path.isEmpty { path = "/" }
            }
        }
        return lock.withLock {
            changeRevision &+= 1
            let tracked = Set(cache.keys).union(inFlight.keys)
            let affected = tracked.filter { key in
                if ancestors.contains(key) { return true }
                guard !subtrees.isEmpty else { return false }
                var path = key
                while true {
                    if subtrees.contains(path) { return true }
                    if path == "/" { return false }
                    path = (path as NSString).deletingLastPathComponent
                    if path.isEmpty { path = "/" }
                }
            }
            for key in affected {
                cache[key]?.dirty = true
                inFlight[key]?.needsRescan = true
            }
            return affected
        }
    }

    /// Keep recently browsed scopes alive across Tab switches. An evicted scope
    /// loses its freshness guarantee; its cached measurements become estimates.
    @MainActor
    func watchDirectory(_ directory: URL, owner: UUID) {
        let root = directory.standardizedFileURL.path
        let now = uptime()
        if watches[root] != nil {
            watches[root]?.touched = now
            watches[root]?.owners.insert(owner)
            return
        }
        pruneWatches(now: now)
        if watches.count >= Self.maxWatchScopes {
            guard let oldest = watches.filter({ $0.value.owners.isEmpty }).min(by: { $0.value.touched < $1.value.touched })?.key else { return }
            removeWatch(oldest)
        }
        let watcher = FolderSizeEventWatcher(directory: directory) { [weak self] changes in
            guard let self else { return }
            let affected = self.invalidate(changes: changes)
            // A direct file write need not change its containing directory's
            // mtime. Refresh only observed direct parents, not the entire tree.
            var parents = Set<String>()
            for change in changes {
                parents.insert((change.path as NSString).deletingLastPathComponent)
                if change.subtree { parents.insert(change.path) }
            }
            let watchLost = changes.contains { $0.watchLost }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if watchLost { self.removeWatch(root) }
                if !affected.isEmpty {
                    NotificationCenter.default.post(name: .folderSizeDidInvalidate, object: self, userInfo: ["paths": affected])
                }
                DirectoryContents.shared.refreshObservedDirectories(parents)
            }
        }
        if watcher.isActive {
            watches[root] = WatchScope(watcher: watcher, touched: now, owners: [owner])
            lock.withLock {
                // A cache created without an event source cannot claim freshness
                // across the gap before the watcher was installed.
                for path in Array(cache.keys) where path == root || path.hasPrefix(root + "/") {
                    if !watchedRoots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { cache[path]?.dirty = true }
                }
                watchedRoots.insert(root)
            }
        }
    }

    @MainActor
    private func removeWatch(_ root: String) {
        watches.removeValue(forKey: root)?.watcher.stop()
        _ = lock.withLock { watchedRoots.remove(root) }
        _ = invalidate(changes: [.init(path: root, subtree: true, unreliable: true)])
    }

    @MainActor
    func releaseWatch(owner: UUID) {
        for path in Array(watches.keys) where watches[path]?.owners.contains(owner) == true {
            watches[path]?.owners.remove(owner)
            watches[path]?.touched = uptime()
        }
    }

    @MainActor
    private func pruneWatches(now: TimeInterval) {
        for (path, scope) in watches where scope.owners.isEmpty && now - scope.touched > cacheLifetime {
            removeWatch(path)
        }
    }

    func invalidateAll() {
        lock.lock()
        cache.removeAll()
        cancellationEpoch &+= 1
        changeRevision &+= 1
        let controls = inFlight.values.map(\.control)
        inFlight.removeAll()
        lock.unlock()
        for control in controls { control.cancel() }
    }

    private func trimCacheLocked() {
        let now = uptime()
        cache = cache.filter { $0.value.expiresAt > now }
        if cache.count > Self.maxCacheEntries {
            let excess = cache.count - Self.maxCacheEntries
            for key in cache.sorted(by: { $0.value.expiresAt < $1.value.expiresAt }).prefix(excess).map(\.key) {
                cache.removeValue(forKey: key)
            }
        }
    }

    func pruneExpired() {
        let now = uptime()
        lock.withLock { trimCacheLocked() }
        Task { @MainActor [weak self] in self?.pruneWatches(now: now) }
    }

    /// Explicit cancellation; navigation must only unsubscribe its own listener.
    func cancelPending(under directory: URL) {
        let prefix = directory.standardizedFileURL.path
        let normalizedPrefix = prefix.hasSuffix("/") ? prefix : prefix + "/"
        var toCancel: [FileOperationCancellation] = []
        lock.lock()
        for (key, scan) in inFlight {
            if key == prefix || key.hasPrefix(normalizedPrefix) {
                toCancel.append(scan.control)
                inFlight.removeValue(forKey: key)
            }
        }
        lock.unlock()
        for control in toCancel {
            control.cancel()
        }
    }

    func cancelAll() {
        lock.lock()
        let activeControls = inFlight.values.map(\.control)
        cancellationEpoch &+= 1
        changeRevision &+= 1
        cache.removeAll()
        watchedRoots.removeAll()
        inFlight.removeAll()
        lock.unlock()
        for control in activeControls {
            control.cancel()
        }
        workQueue.cancelAllOperations()
    }

    @MainActor
    func stopWatches() {
        for root in Array(watches.keys) { removeWatch(root) }
    }

    /// A pane owns demand for its visible paths, not the completed cache or
    /// other panes' requests. Finish at most the walk already on a worker;
    /// never start a detached queued walk (including a delayed retry).
    func unsubscribe(_ subscriber: UUID, keepingPaths: Set<String> = []) {
        let cancelled: [FileOperationCancellation] = lock.withLock {
            for path in Array(inFlight.keys) where !keepingPaths.contains(path) {
                inFlight[path]?.subscribers.removeValue(forKey: subscriber)
            }
            let detached = inFlight.filter { !$0.value.started && !$0.value.hasDemand }
            return detached.keys.compactMap { inFlight.removeValue(forKey: $0)?.control }
        }
        cancelled.forEach { $0.cancel() }
    }

    func calculateSize(
        for url: URL,
        modifiedAt date: Date? = nil,
        subscriber: UUID? = nil,
        onProgress: ((URL, Int64) -> Void)? = nil,
        completion: @escaping (URL, Int64) -> Void
    ) {
        let path = url.standardizedFileURL.path
        let directory = URL(fileURLWithPath: path, isDirectory: true)

        lock.lock()
        if let existing = freshMeasurement(at: path, modifiedAt: date) {
            let epoch = cancellationEpoch
            lock.unlock()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lock.withLock({ self.cancellationEpoch == epoch }) else { return }
                completion(directory, existing.bytes)
            }
            return
        }
        if inFlight[path] != nil {
            if let subscriber {
                inFlight[path]?.subscribers[subscriber] = (completion, onProgress)
            } else {
                if let onProgress { inFlight[path]?.progressCallbacks.append(onProgress) }
                inFlight[path]?.callbacks.append(completion)
            }
            lock.unlock()
            return
        }
        var scan = Scan(
            progressCallbacks: subscriber == nil ? onProgress.map { [$0] } ?? [] : [],
            callbacks: subscriber == nil ? [completion] : []
        )
        if let subscriber { scan.subscribers[subscriber] = (completion, onProgress) }
        inFlight[path] = scan
        let delay = max(0, (cache[path]?.refreshAfter ?? 0) - uptime())
        lock.unlock()
        if delay > 0 {
            let id = scan.id, control = scan.control
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.measureSize(at: path, scanID: id, control: control)
            }
        } else {
            measureSize(at: path, scanID: scan.id, control: scan.control)
        }
    }

    private func measureSize(at path: String, scanID: UUID, control: FileOperationCancellation) {
        guard !control.isCancelled else { return }
        workQueue.addOperation { [weak self] in
            guard let self = self, !control.isCancelled else { return }
            self.lock.lock()
            guard self.inFlight[path]?.id == scanID, self.inFlight[path]?.hasDemand == true else {
                self.lock.unlock()
                return
            }
            self.inFlight[path]?.needsRescan = false
            self.inFlight[path]?.latestBytes = 0
            self.inFlight[path]?.attempts += 1
            self.inFlight[path]?.started = true
            self.lock.unlock()

            let directory = URL(fileURLWithPath: path, isDirectory: true)
            let scanStart = self.uptime()
            let date = (try? directory.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let size = DebugLog.withWorkScope("FolderSize") {
                self.measure(directory, control) { [weak self] partialBytes in
                    guard let self, !control.isCancelled, partialBytes > 0 else { return }
                    self.lock.lock()
                    guard var scan = self.inFlight[path], scan.id == scanID else {
                        self.lock.unlock()
                        return
                    }
                    scan.latestBytes = partialBytes
                    let listeners = scan.progressCallbacks + scan.subscribers.values.compactMap { $0.1 }
                    self.inFlight[path] = scan
                    self.lock.unlock()
                    guard !listeners.isEmpty else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.lock.withLock({ self.inFlight[path]?.id == scanID }) else { return }
                        for callback in listeners {
                            callback(directory, partialBytes)
                        }
                    }
                }
            }
            guard !control.isCancelled else { return }

            self.lock.lock()
            guard let scan = self.inFlight[path], scan.id == scanID else {
                self.lock.unlock()
                return
            }
            let watched = self.watchedRoots.contains { path == $0 || path.hasPrefix($0 + "/") }
            // Cap the duty cycle of continuously changing large directories.
            // Cheap scans refresh quickly; expensive ones back off while showing
            // the last measurement as an estimate.
            let cooldown = watched ? max(1.25, min(30, (self.uptime() - scanStart) * 4)) : 0
            let lifetime = size.state == .complete ? (watched ? max(self.cacheLifetime, 1800) : self.cacheLifetime) : min(self.cacheLifetime, 60)
            // Keep the completed walk as an estimate while another pass is
            // pending. If the last visible consumer leaves during cooldown,
            // the pending pass can be cancelled without throwing away work.
            self.cache[path] = CachedSize(measurement: size, modificationDate: date, expiresAt: self.uptime() + lifetime, refreshAfter: self.uptime() + cooldown, dirty: scan.needsRescan)
            if self.cache.count > Self.maxCacheEntries { self.trimCacheLocked() }
            if scan.needsRescan, scan.attempts < 2, scan.hasDemand {
                self.inFlight[path]?.started = false
                self.lock.unlock()
                // Coalesce continuous writes instead of spinning the utility queue.
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(0.75, cooldown)) { [weak self] in
                    self?.measureSize(at: path, scanID: scanID, control: control)
                }
                return
            }
            let epoch = self.cancellationEpoch
            self.inFlight.removeValue(forKey: path)
            self.lock.unlock()

            DispatchQueue.main.async { [weak self] in
                guard let self, self.lock.withLock({ self.cancellationEpoch == epoch }) else { return }
                for callback in scan.callbacks + scan.subscribers.values.map({ $0.0 }) {
                    callback(directory, size.bytes)
                }
                // A second invalidation during an active scan may leave an
                // estimate. Retry only if a visible consumer actually requests
                // it after the cooldown, never run a perpetual background scan.
                if scan.needsRescan, !scan.subscribers.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + max(1.25, cooldown)) { [weak self] in
                        guard let self, self.lock.withLock({ self.cancellationEpoch == epoch && self.cache[path]?.dirty == true && self.inFlight[path] == nil }) else { return }
                        NotificationCenter.default.post(name: .folderSizeDidInvalidate, object: self, userInfo: ["paths": Set([path])])
                    }
                }
            }
        }
    }

    private static func computeDirectorySize(
        at url: URL,
        control: FileOperationCancellation,
        entryLimit: Int,
        onProgress: @escaping (Int64) -> Void
    ) -> Measurement {
        let report = DirectorySpaceScanner.scan(
            url,
            control: control,
            entryLimit: entryLimit,
            detailed: false,
            reportProgress: true,
            progress: { update in
                onProgress(update.bytes)
            }
        )
        return Measurement(bytes: report.bytes, state: report.state)
    }
}

import Foundation

/// Asynchronously computes directory and package (.app/.bundle) sizes on a bounded background queue with in-memory caching
/// and throttled live incremental progress callbacks.
final class FolderSizeCalculator {
    static let shared = FolderSizeCalculator()

    private struct CachedSize {
        let bytes: Int64
        let modificationDate: Date?
        let expiresAt: TimeInterval
    }

    private struct Scan {
        let id = UUID()
        let control = FileOperationCancellation()
        var progressCallbacks: [(URL, Int64) -> Void]
        var callbacks: [(URL, Int64) -> Void]
        var latestBytes: Int64 = 0
        var needsRescan = false
    }

    private let workQueue: OperationQueue
    private let lock = NSLock()
    private let cacheLifetime: TimeInterval
    private let uptime: () -> TimeInterval
    private let measure: (URL, FileOperationCancellation, @escaping (Int64) -> Void) -> Int64
    private var cache: [String: CachedSize] = [:]
    private var inFlight: [String: Scan] = [:]
    private static let maxCacheEntries = 512

    var maxConcurrentOperations: Int {
        workQueue.maxConcurrentOperationCount
    }

    init(
        cacheLifetime: TimeInterval = 300,
        maxConcurrentOperations: Int = 2,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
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
            self.measure = { url, _, _ in measure(url) }
        } else {
            self.measure = { url, control, onProgress in
                FolderSizeCalculator.computeDirectorySize(at: url, control: control, onProgress: onProgress)
            }
        }
    }

    func cachedSize(for url: URL, modifiedAt date: Date? = nil) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return cachedSize(at: url.standardizedFileURL.path, modifiedAt: date)
    }

    func inFlightProgress(for url: URL) -> Int64? {
        let path = url.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        guard let scan = inFlight[path], scan.latestBytes > 0 else { return nil }
        return scan.latestBytes
    }

    /// Seeds the in-memory folder size cache from a completed DirectorySpaceReport so list views show sizes instantly.
    func seedCache(from report: DirectorySpaceReport) {
        let expires = uptime() + max(cacheLifetime, 60)
        lock.lock()
        defer { lock.unlock() }
        if report.state == .complete {
            let rootPath = report.root.standardizedFileURL.path
            let rootMod = (try? report.root.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            cache[rootPath] = CachedSize(bytes: report.bytes, modificationDate: rootMod, expiresAt: expires)
        }
        for entry in report.ranking(.children).entries where entry.isDirectory && entry.state == .complete {
            guard let bytes = entry.bytes else { continue }
            let path = entry.url.standardizedFileURL.path
            cache[path] = CachedSize(bytes: bytes, modificationDate: entry.modified, expiresAt: expires)
        }
    }

    private func cachedSize(at path: String, modifiedAt date: Date?) -> Int64? {
        guard let entry = cache[path] else { return nil }
        let changed = date.map { $0 > (entry.modificationDate ?? .distantPast) } ?? false
        guard entry.expiresAt > uptime(), !changed else {
            cache.removeValue(forKey: path)
            return nil
        }
        return entry.bytes
    }

    func invalidate(containing url: URL, includingDescendants: Bool = false) {
        let directory = url.standardizedFileURL
        let path = directory.path
        lock.lock()
        defer { lock.unlock() }
        var affected = Set<String>()
        var ancestor = directory
        while affected.insert(ancestor.path).inserted {
            if ancestor.path == "/" { break }
            ancestor.deleteLastPathComponent()
        }
        if includingDescendants {
            let prefix = path.hasSuffix("/") ? path : path + "/"
            affected.formUnion(cache.keys.filter { $0.hasPrefix(prefix) })
            affected.formUnion(inFlight.keys.filter { $0.hasPrefix(prefix) })
        }
        for key in affected {
            cache.removeValue(forKey: key)
            inFlight[key]?.needsRescan = true
        }
    }

    func invalidateAll() {
        lock.lock()
        cache.removeAll()
        inFlight.removeAll()
        lock.unlock()
    }

    func pruneExpired() {
        let now = uptime()
        lock.lock()
        cache = cache.filter { $0.value.expiresAt > now }
        if cache.count > Self.maxCacheEntries {
            let excess = cache.count - Self.maxCacheEntries
            for key in cache.sorted(by: { $0.value.expiresAt < $1.value.expiresAt }).prefix(excess).map(\.key) {
                cache.removeValue(forKey: key)
            }
        }
        lock.unlock()
    }

    /// Cancels only in-flight scans under a specific directory (safe for multi-pane & multi-tab workspaces).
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
        cache.removeAll()
        inFlight.removeAll()
        lock.unlock()
        for control in activeControls {
            control.cancel()
        }
        workQueue.cancelAllOperations()
    }

    func calculateSize(
        for url: URL,
        modifiedAt date: Date? = nil,
        onProgress: ((URL, Int64) -> Void)? = nil,
        completion: @escaping (URL, Int64) -> Void
    ) {
        let path = url.standardizedFileURL.path
        let directory = URL(fileURLWithPath: path, isDirectory: true)

        lock.lock()
        if let existing = cachedSize(at: path, modifiedAt: date) {
            lock.unlock()
            DispatchQueue.main.async { completion(directory, existing) }
            return
        }
        if inFlight[path] != nil {
            if let onProgress { inFlight[path]?.progressCallbacks.append(onProgress) }
            inFlight[path]?.callbacks.append(completion)
            lock.unlock()
            return
        }
        let scan = Scan(
            progressCallbacks: onProgress.map { [$0] } ?? [],
            callbacks: [completion]
        )
        inFlight[path] = scan
        lock.unlock()
        measureSize(at: path, scanID: scan.id, control: scan.control)
    }

    private func measureSize(at path: String, scanID: UUID, control: FileOperationCancellation) {
        workQueue.addOperation { [weak self] in
            guard let self = self, !control.isCancelled else { return }
            self.lock.lock()
            guard self.inFlight[path]?.id == scanID else {
                self.lock.unlock()
                return
            }
            self.inFlight[path]?.needsRescan = false
            self.inFlight[path]?.latestBytes = 0
            self.lock.unlock()

            let directory = URL(fileURLWithPath: path, isDirectory: true)
            let date = (try? directory.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let size = self.measure(directory, control) { [weak self] partialBytes in
                guard let self, !control.isCancelled, partialBytes > 0 else { return }
                self.lock.lock()
                guard var scan = self.inFlight[path], scan.id == scanID else {
                    self.lock.unlock()
                    return
                }
                scan.latestBytes = partialBytes
                let listeners = scan.progressCallbacks
                self.inFlight[path] = scan
                self.lock.unlock()
                guard !listeners.isEmpty else { return }
                DispatchQueue.main.async {
                    for callback in listeners {
                        callback(directory, partialBytes)
                    }
                }
            }
            guard !control.isCancelled else { return }

            self.lock.lock()
            guard let scan = self.inFlight[path], scan.id == scanID else {
                self.lock.unlock()
                return
            }
            if scan.needsRescan {
                self.lock.unlock()
                self.measureSize(at: path, scanID: scanID, control: control)
                return
            }
            self.cache[path] = CachedSize(bytes: size, modificationDate: date, expiresAt: self.uptime() + self.cacheLifetime)
            if self.cache.count > Self.maxCacheEntries {
                let now = self.uptime()
                self.cache = self.cache.filter { $0.value.expiresAt > now }
                if self.cache.count > Self.maxCacheEntries {
                    let excess = self.cache.count - Self.maxCacheEntries
                    for key in self.cache.sorted(by: { $0.value.expiresAt < $1.value.expiresAt }).prefix(excess).map(\.key) {
                        self.cache.removeValue(forKey: key)
                    }
                }
            }
            self.inFlight.removeValue(forKey: path)
            self.lock.unlock()

            DispatchQueue.main.async {
                for callback in scan.callbacks {
                    callback(directory, size)
                }
            }
        }
    }

    private static func computeDirectorySize(
        at url: URL,
        control: FileOperationCancellation,
        onProgress: @escaping (Int64) -> Void
    ) -> Int64 {
        DirectorySpaceScanner.scan(
            url,
            control: control,
            entryLimit: 200_000,
            detailed: false,
            reportProgress: true,
            progress: { update in
                onProgress(update.bytes)
            }
        ).bytes
    }
}

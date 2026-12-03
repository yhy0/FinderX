import Foundation

/// Asynchronously computes directory and package (.app/.bundle) sizes on a background queue with in-memory caching.
final class FolderSizeCalculator {
    static let shared = FolderSizeCalculator()

    private struct CachedSize {
        let bytes: Int64
        let modificationDate: Date?
        let expiresAt: TimeInterval
    }

    private struct Scan {
        let id = UUID()
        var callbacks: [(URL, Int64) -> Void]
        var needsRescan = false
    }

    private let workQueue = DispatchQueue(label: "com.quadfinder.foldersize", qos: .utility, attributes: .concurrent)
    private let lock = NSLock()
    private let cacheLifetime: TimeInterval
    private let uptime: () -> TimeInterval
    private let measure: (URL) -> Int64
    private var cache: [String: CachedSize] = [:]
    private var inFlight: [String: Scan] = [:]

    init(
        cacheLifetime: TimeInterval = 30,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        measure: @escaping (URL) -> Int64 = FolderSizeCalculator.computeDirectorySize
    ) {
        self.cacheLifetime = cacheLifetime
        self.uptime = uptime
        self.measure = measure
    }

    func cachedSize(for url: URL, modifiedAt date: Date? = nil) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return cachedSize(at: url.standardizedFileURL.path, modifiedAt: date)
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

    func calculateSize(for url: URL, modifiedAt date: Date? = nil, completion: @escaping (URL, Int64) -> Void) {
        let path = url.standardizedFileURL.path
        let directory = URL(fileURLWithPath: path, isDirectory: true)

        lock.lock()
        if let existing = cachedSize(at: path, modifiedAt: date) {
            lock.unlock()
            DispatchQueue.main.async { completion(directory, existing) }
            return
        }
        if inFlight[path] != nil {
            inFlight[path]?.callbacks.append(completion)
            lock.unlock()
            return
        }
        let scan = Scan(callbacks: [completion])
        inFlight[path] = scan
        lock.unlock()
        measureSize(at: path, scanID: scan.id)
    }

    private func measureSize(at path: String, scanID: UUID) {
        workQueue.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            guard self.inFlight[path]?.id == scanID else {
                self.lock.unlock()
                return
            }
            self.inFlight[path]?.needsRescan = false
            self.lock.unlock()

            let directory = URL(fileURLWithPath: path, isDirectory: true)
            let date = (try? directory.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let size = self.measure(directory)
            self.lock.lock()
            guard let scan = self.inFlight[path], scan.id == scanID else {
                self.lock.unlock()
                return
            }
            if scan.needsRescan {
                self.lock.unlock()
                self.measureSize(at: path, scanID: scanID)
                return
            }
            self.cache[path] = CachedSize(bytes: size, modificationDate: date, expiresAt: self.uptime() + self.cacheLifetime)
            self.inFlight.removeValue(forKey: path)
            self.lock.unlock()

            DispatchQueue.main.async {
                for callback in scan.callbacks {
                    callback(directory, size)
                }
            }
        }
    }

    private static func computeDirectorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileSizeKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        let keySet = Set(keys)
        // Do NOT pass .skipsPackageDescendants: folders like /Applications/Utilities or iOA contain .app packages
        // whose contents must be counted, and .app packages themselves are enumerated here too.
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }

        var total: Int64 = 0
        var fileCount = 0
        let maxFilesPerFolder = 200_000

        for case let fileURL as URL in enumerator {
            fileCount += 1
            if fileCount > maxFilesPerFolder { break }
            guard let values = try? fileURL.resourceValues(forKeys: keySet),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true else { continue }
            if let size = values.totalFileSize ?? values.fileSize ?? values.totalFileAllocatedSize ?? values.fileAllocatedSize {
                total += Int64(size)
            }
        }
        return total
    }
}

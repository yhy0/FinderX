import Foundation

/// Asynchronously computes directory and package (.app/.bundle) sizes on a background queue with in-memory caching.
final class FolderSizeCalculator {
    static let shared = FolderSizeCalculator()

    private let workQueue = DispatchQueue(label: "com.quadfinder.foldersize", qos: .utility, attributes: .concurrent)
    private let lock = NSLock()
    private var cache: [URL: Int64] = [:]
    private var inFlight: [URL: [(URL, Int64) -> Void]] = [:]

    private init() {}

    func cachedSize(for url: URL) -> Int64? {
        let key = url.standardizedFileURL
        lock.lock()
        defer { lock.unlock() }
        return cache[key]
    }

    func invalidate(url: URL) {
        let key = url.standardizedFileURL
        lock.lock()
        cache.removeValue(forKey: key)
        lock.unlock()
    }

    func invalidateAll() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    func calculateSize(for url: URL, completion: @escaping (URL, Int64) -> Void) {
        let key = url.standardizedFileURL

        lock.lock()
        if let existing = cache[key] {
            lock.unlock()
            DispatchQueue.main.async { completion(key, existing) }
            return
        }
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[key] = [completion]
        lock.unlock()

        workQueue.async { [weak self] in
            guard let self = self else { return }
            let size = Self.computeDirectorySize(at: key)
            self.lock.lock()
            self.cache[key] = size
            let callbacks = self.inFlight.removeValue(forKey: key) ?? []
            self.lock.unlock()

            DispatchQueue.main.async {
                for cb in callbacks {
                    cb(key, size)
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

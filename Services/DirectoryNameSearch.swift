import Darwin
import Foundation
import UniformTypeIdentifiers

enum DirectoryNameSearch {
    struct Result {
        let matches: [URL]
        let hasMore: Bool
        let unreadable: Int
    }

    private static let queue = DispatchQueue(label: "com.FinderX.directory-name-search", qos: .userInitiated, attributes: .concurrent)
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "kext", "plugin", "appex", "xpc",
        "xcodeproj", "xcworkspace", "playground", "photoslibrary", "fcpbundle",
        "logicx", "garageband", "rtfd", "pages", "numbers", "key", "pkg", "mpkg"
    ]

    static func start(
        in directory: URL,
        keyword: String,
        types: [UTType],
        limit: Int,
        control: FileOperationCancellation,
        onProgress: (@MainActor (Result) -> Void)? = nil,
        completion: @escaping @MainActor (Result) -> Void
    ) {
        queue.async {
            guard !control.isCancelled else { return }
            let progressBridge: ((Result) -> Void)? = onProgress.map { handler in
                { partial in
                    DispatchQueue.main.async {
                        guard !control.isCancelled else { return }
                        handler(partial)
                    }
                }
            }
            let result = scan(
                in: directory,
                keyword: keyword,
                types: types,
                limit: limit,
                control: control,
                onProgress: progressBridge
            )
            DispatchQueue.main.async {
                guard !control.isCancelled else { return }
                completion(result)
            }
        }
    }

    private final class SearchState: @unchecked Sendable {
        let lock = NSLock()
        let limit: Int
        let onProgress: ((Result) -> Void)?
        var matches: [URL] = []
        var hasMore = false
        var unreadable = 0
        var lastEmit: TimeInterval = 0
        var emittedCount = 0

        init(limit: Int, onProgress: ((Result) -> Void)?) {
            self.limit = limit
            self.onProgress = onProgress
        }

        var isDone: Bool {
            lock.withLock { hasMore }
        }

        func recordUnreadable() {
            lock.lock()
            unreadable += 1
            lock.unlock()
        }

        /// Returns true if limit has been reached and workers should stop.
        func recordMatch(_ url: URL) -> Bool {
            var emitSnapshot: Result?
            lock.lock()
            if matches.count >= limit {
                hasMore = true
                lock.unlock()
                return true
            }
            matches.append(url)
            if onProgress != nil {
                let now = ProcessInfo.processInfo.systemUptime
                let isFirstBatch = emittedCount == 0
                if isFirstBatch || (matches.count > emittedCount && now - lastEmit >= 0.10) {
                    lastEmit = now
                    emittedCount = matches.count
                    emitSnapshot = Result(matches: matches, hasMore: false, unreadable: unreadable)
                }
            }
            let done = hasMore
            lock.unlock()
            if let emitSnapshot { onProgress?(emitSnapshot) }
            return done
        }

        func finish() -> Result {
            lock.withLock {
                Result(matches: matches, hasMore: hasMore, unreadable: unreadable)
            }
        }
    }

    private final class LockedCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int {
            lock.lock()
            let current = value
            value += 1
            lock.unlock()
            return current
        }
    }

    static func scan(
        in directory: URL,
        keyword: String,
        types: [UTType],
        limit: Int,
        control: FileOperationCancellation,
        onProgress: ((Result) -> Void)? = nil
    ) -> Result {
        let rootURL = directory.standardizedFileURL
        let rootPath = rootURL.path
        guard let rootDir = opendir(rootPath) else {
            return Result(matches: [], hasMore: false, unreadable: 1)
        }
        let rootFD = dirfd(rootDir)
        let state = SearchState(limit: max(0, limit), onProgress: onProgress)
        var topSubdirs: [String] = []

        while !control.isCancelled && !state.isDone, let ent = readdir(rootDir) {
            let name = nameString(from: ent)
            if name == "." || name == ".." { continue }
            let childPath = joinPath(rootPath, name)
            let isDir = isDirectoryEntry(ent, fd: rootFD, name: name)

            if matchesKeyword(name, keyword: keyword) {
                let url = URL(fileURLWithPath: childPath, isDirectory: isDir)
                if matchesTypes(url: url, name: name, isDirectory: isDir, types: types) {
                    if state.recordMatch(url) { break }
                }
            }
            if isDir && !isPackageName(name) {
                topSubdirs.append(childPath)
            }
        }
        closedir(rootDir)

        if !topSubdirs.isEmpty && !control.isCancelled && !state.isDone {
            let workerCount = topSubdirs.count <= 1
                ? 1
                : min(topSubdirs.count, max(2, min(ProcessInfo.processInfo.activeProcessorCount, 6)))
            let nextIndex = LockedCounter()
            let runWorker = {
                while !control.isCancelled && !state.isDone {
                    let idx = nextIndex.next()
                    guard idx < topSubdirs.count else { break }
                    scanSubtree(
                        rootPath: topSubdirs[idx],
                        keyword: keyword,
                        types: types,
                        control: control,
                        state: state
                    )
                }
            }

            if workerCount == 1 {
                runWorker()
            } else {
                DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
                    runWorker()
                }
            }
        }

        return state.finish()
    }

    private static func scanSubtree(
        rootPath: String,
        keyword: String,
        types: [UTType],
        control: FileOperationCancellation,
        state: SearchState
    ) {
        var stack: [String] = [rootPath]
        while !stack.isEmpty && !control.isCancelled && !state.isDone {
            let dirPath = stack.removeLast()
            guard let dir = opendir(dirPath) else {
                state.recordUnreadable()
                continue
            }
            let fd = dirfd(dir)
            while !control.isCancelled && !state.isDone, let ent = readdir(dir) {
                let name = nameString(from: ent)
                if name == "." || name == ".." { continue }
                let dtype = ent.pointee.d_type
                let isDir: Bool
                if dtype == DT_DIR {
                    isDir = true
                } else if dtype == DT_REG || dtype == DT_LNK {
                    isDir = false
                } else {
                    isDir = isDirectoryEntry(ent, fd: fd, name: name)
                }

                if matchesKeyword(name, keyword: keyword) {
                    let childPath = joinPath(dirPath, name)
                    let url = URL(fileURLWithPath: childPath, isDirectory: isDir)
                    if matchesTypes(url: url, name: name, isDirectory: isDir, types: types) {
                        if state.recordMatch(url) { break }
                    }
                }
                if isDir && !isPackageName(name) {
                    stack.append(joinPath(dirPath, name))
                }
            }
            closedir(dir)
        }
    }

    @inline(__always)
    private static func matchesKeyword(_ name: String, keyword: String) -> Bool {
        name.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private static func matchesTypes(url: URL, name: String, isDirectory: Bool, types: [UTType]) -> Bool {
        guard !types.isEmpty else { return true }
        if isDirectory && !isPackageName(name) {
            return types.contains { UTType.folder.conforms(to: $0) }
        }
        if let dot = name.lastIndex(of: ".") {
            let ext = String(name[name.index(after: dot)...])
            if !ext.isEmpty, let fastType = UTType(filenameExtension: ext) {
                return types.contains { fastType.conforms(to: $0) }
            }
        }
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return types.contains { type.conforms(to: $0) }
    }

    @inline(__always)
    private static func isDirectoryEntry(_ ent: UnsafeMutablePointer<dirent>, fd: Int32, name: String) -> Bool {
        let dtype = ent.pointee.d_type
        if dtype == DT_DIR { return true }
        if dtype != DT_UNKNOWN { return false }
        var st = stat()
        guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    @inline(__always)
    private static func nameString(from ent: UnsafeMutablePointer<dirent>) -> String {
        withUnsafePointer(to: &ent.pointee.d_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { cStr in
                String(cString: cStr)
            }
        }
    }

    @inline(__always)
    private static func joinPath(_ dir: String, _ name: String) -> String {
        dir == "/" ? "/" + name : dir + "/" + name
    }

    @inline(__always)
    private static func isPackageName(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return packageExtensions.contains(ext)
    }
}

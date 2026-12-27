import Darwin
import Foundation
import CryptoKit

/// Space Analysis explicitly starts this content-verification phase after its
/// metadata scan. This is the only worker that reads file contents.
struct DuplicateSpaceFile: Equatable {
    let url: URL
    let identity: FileIdentity
    let bytes: Int64
    let allocatedBytes: Int64
    let modified: Date
    fileprivate let version: DuplicateFileVersion
}

struct DuplicateSpaceGroup: Equatable {
    let files: [DuplicateSpaceFile]
    var logicalDuplicateBytes: Int64 {
        guard let first = files.first else { return 0 }
        return DuplicateSpaceScanner.saturatingMultiply(first.bytes, Int64(max(0, files.count - 1)))
    }
}

struct DuplicateSpaceReport {
    enum State: Equatable { case complete, partial, cancelled, unavailable }
    let scope: URL?
    let state: State
    let groups: [DuplicateSpaceGroup]
    let visited: Int
    let candidates: Int
    let inaccessible: Int
    let protected: Int
    let bytesRead: Int64
    /// A drilled view only shows groups with at least two retained copies
    /// inside that view. Keep the original verified scan scope for the
    /// scanner's revalidation; never invent equivalence outside it.
    func restricting(to directory: URL) -> DuplicateSpaceReport {
        let root = DuplicateSpacePolicy.canonicalSystemAlias(directory.standardized.path)
        // Root views may have been narrowed to the user's home. An unrelated
        // drilled directory must not look like a verified zero-result scan.
        guard let scope, DuplicateSpacePolicy.contains(root, in: scope.path)
                || DuplicateSpacePolicy.contains(scope.path, in: root) else {
            return .init(scope: nil, state: .unavailable, groups: [], visited: 0, candidates: 0,
                         inaccessible: 0, protected: 0, bytesRead: 0)
        }
        let projected = groups.compactMap { group -> DuplicateSpaceGroup? in
            let copies = group.files.filter { DuplicateSpacePolicy.contains($0.url.path, in: root) }
            return copies.count > 1 ? DuplicateSpaceGroup(files: copies) : nil
        }
        return replacingGroups(projected)
    }

    func removing(_ paths: Set<String>) -> DuplicateSpaceReport {
        replacingGroups(groups.compactMap { group in
            let copies = group.files.filter { file in
                // Check path ancestors against the removal set instead of
                // comparing every candidate with every removed file.
                var path = file.url.path
                while true {
                    if paths.contains(path) { return false }
                    if path == "/" { return true }
                    path = (path as NSString).deletingLastPathComponent
                    if path.isEmpty { path = "/" }
                }
            }
            return copies.count > 1 ? DuplicateSpaceGroup(files: copies) : nil
        })
    }

    private func replacingGroups(_ groups: [DuplicateSpaceGroup]) -> DuplicateSpaceReport {
        .init(scope: scope, state: state, groups: groups, visited: visited, candidates: candidates,
              inaccessible: inaccessible, protected: protected, bytesRead: bytesRead)
    }

    var logicalDuplicateBytes: Int64 {
        groups.reduce(0) { DuplicateSpaceScanner.saturatingAdd($0, $1.logicalDuplicateBytes) }
    }
}

struct DuplicateSpaceProgress {
    enum Phase { case discovering, verifying }
    let phase: Phase
    let visited: Int
    let verified: Int
    let bytesRead: Int64
}

struct DuplicateSpaceOptions {
    var minimumBytes: Int64 = 4 * 1024
    var maxEntries = 500_000
    var maxCandidates = 120_000
    var maxReadBytes: Int64 = 24 * 1024 * 1024 * 1024
    var maxSeconds: TimeInterval = 90
    var maxResultFiles = 12_000
}

/// Paths are compared lexically under a trusted user root AND opened
/// component by component with O_NOFOLLOW; path strings are not a sandbox.
/// Unknown mounts, system directories, cloud placeholders, symlinks, hidden
/// state, packages, and Git worktrees are never followed or cleaned.
struct DuplicateSpacePolicy {
    let home: URL
    let owner: uid_t
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, owner: uid_t = getuid()) {
        // Foundation may intentionally normalize /private/var back to
        // /var. realpath gives the actual trusted home root, without asking
        // the scan walker to follow arbitrary symlink ancestors.
        if let physical = realpath(home.path, nil) {
            self.home = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
            free(physical)
        } else {
            self.home = home.standardized
        }
        self.owner = owner
    }

    /// A default Macintosh HD selection is intentionally scoped to this
    /// user's files. External storage must be an explicitly selected local
    /// mount (no network mount, cross-volume traversal or read-only volume).
    func scope(for requested: URL) -> URL? {
        guard requested.isFileURL else { return nil }
        let lexical = requested.standardized
        let root: URL
        if lexical.path == "/" || lexical.path == "/System/Volumes/Data" {
            root = home
        } else {
            // Foundation's standardizedFileURL can normalize the system
            // /private/var and /private/tmp aliases back to /var and /tmp.
            // Normalize only these known OS aliases, never arbitrary symlink
            // ancestors; checkedDirectory still opens every component safely.
            root = URL(fileURLWithPath: Self.canonicalSystemAlias(lexical.path), isDirectory: true)
        }
        guard allowed(root.path), let fd = checkedDirectory(root.path) else { return nil }
        defer { close(fd) }
        var fs = statfs()
        guard fstatfs(fd, &fs) == 0, (fs.f_flags & UInt32(MNT_LOCAL)) != 0,
              (fs.f_flags & UInt32(MNT_RDONLY)) == 0 else { return nil }
        return root
    }

    static func canonicalSystemAlias(_ path: String) -> String {
        if path == "/var" || path.hasPrefix("/var/") || path == "/tmp" || path.hasPrefix("/tmp/") {
            return "/private" + path
        }
        return path
    }

    func allowed(_ path: String) -> Bool {
        let base: String
        if Self.contains(path, in: home.path) {
            base = home.path
        } else {
            // /Volumes itself is not a scan root; the next component must
            // identify a particular mounted volume.
            let parts = path.split(separator: "/")
            guard parts.count >= 2, parts[0] == "Volumes" else { return false }
            base = "/Volumes/" + parts[1]
        }
        let lower = path.lowercased()
        // A provider may expose a local-looking POSIX path.
        guard !JunkCleanupScanner.isCloudSyncPath(path),
              !lower.contains("/google drive"), !lower.contains("/googledrive"),
              !lower.contains("/box sync"), !lower.contains("/synologydrive"),
              !lower.contains("/nextcloud"), !lower.contains("/icloud drive") else { return false }

        if path == base { return true }
        let excluded: Set<String> = [
            "library", "applications", "system", "private", "usr", "bin", "sbin", "cores",
            "node_modules", "deriveddata", "venv", "__pycache__",
            "mobile documents", "cloudstorage", "lost+found", "backups.backupdb",
            "windows", "program files", "system volume information", "recycler",
            "desktop.ini", "thumbs.db"
        ]
        for part in path.dropFirst(base.count + 1).split(separator: "/") {
            let item = String(part), normalized = item.lowercased()
            if item.hasPrefix(".") || excluded.contains(normalized) || POSIXDirectoryHelpers.isPackageName(item) {
                return false
            }
        }
        return true
    }

    static func contains(_ path: String, in root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }

    /// The trusted root's parent components are checked too; this prevents a
    /// symlink inserted into a folder after discovery from exposing a secret
    /// or moving an unrelated file.
    static func openDirectory(_ path: String) -> Int32? {
        guard path.hasPrefix("/") else { return nil }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = open("/", flags)
        guard fd >= 0 else { return nil }
        for part in path.split(separator: "/") {
            let next = openat(fd, String(part), flags)
            close(fd)
            guard next >= 0 else { return nil }
            fd = next
        }
        return fd
    }

    /// Revalidate every user-owned ancestor, not just the final parent.
    /// Directory file descriptors bind renames to the same physical parent.
    func checkedDirectory(_ path: String) -> Int32? {
        guard allowed(path) else { return nil }
        let base = Self.contains(path, in: home.path) ? home.path : "/Volumes/" + path.split(separator: "/")[1]
        guard var fd = Self.openDirectory(base) else { return nil }
        var current = base
        guard directoryEligible(current, fd: fd) else { close(fd); return nil }
        if path != base {
            for part in path.dropFirst(base.count + 1).split(separator: "/") {
                let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                close(fd)
                guard next >= 0 else { return nil }
                fd = next
                current += "/" + part
                guard directoryEligible(current, fd: fd) else { close(fd); return nil }
            }
        }
        return fd
    }

    func directoryEligible(_ path: String, fd: Int32) -> Bool {
        guard allowed(path) else { return false }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              (info.st_flags & UInt32(SF_DATALESS)) == 0 else { return false }
        // A repo can contain repeated source and dependency files that are
        // nevertheless semantically required. Never suggest its contents as
        // garbage. The project build-candidate category has its own policy.
        var git = stat()
        if fstatat(fd, ".git", &git, AT_SYMLINK_NOFOLLOW) == 0 { return false }
        if errno != ENOENT { return false }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.isPackageKey, .isUbiquitousItemKey]),
              values.isPackage != true, values.isUbiquitousItem != true else { return false }
        return true
    }

    func fileEligible(_ info: stat) -> Bool {
        let unsafeFlags = UInt32(SF_DATALESS | UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND)
        return (info.st_mode & S_IFMT) == S_IFREG && info.st_uid == owner
            && info.st_nlink == 1 && info.st_size > 0 && (info.st_flags & unsafeFlags) == 0
    }
}

fileprivate struct DuplicateFileVersion: Equatable {
    let identity: FileIdentity
    let size: Int64
    let mtimeSec: Int
    let mtimeNS: Int
    let ctimeSec: Int
    let ctimeNS: Int
    let owner: uid_t
    let mode: mode_t
    let flags: UInt32
    let links: UInt16
    init(_ info: stat) {
        identity = FileIdentity(info); size = Int64(info.st_size)
        mtimeSec = info.st_mtimespec.tv_sec; mtimeNS = info.st_mtimespec.tv_nsec
        ctimeSec = info.st_ctimespec.tv_sec; ctimeNS = info.st_ctimespec.tv_nsec
        owner = info.st_uid; mode = info.st_mode; flags = info.st_flags; links = info.st_nlink
    }

    func matchesAfterRename(_ other: Self) -> Bool {
        identity == other.identity && size == other.size
            && mtimeSec == other.mtimeSec && mtimeNS == other.mtimeNS
            && owner == other.owner && mode == other.mode && flags == other.flags && links == other.links
    }
}

/// A separate, per-invocation budget prevents long content reads or path
/// collections from monopolizing the app. On timeout or cancellation no
/// unfinished equivalence class is presented as verified.
enum DuplicateSpaceScanner {
    private enum ScanError: Error, Equatable { case changed, exhausted, unreadable, protected }
    private static let chunk = 1024 * 1024
    private static let sampleSize = 64 * 1024

    private final class Budget {
        let control: FileOperationCancellation
        let options: DuplicateSpaceOptions
        let start = ProcessInfo.processInfo.systemUptime
        var bytesRead: Int64 = 0
        var visited = 0
        var candidateCount = 0
        var inaccessible = 0
        var protected = 0
        var verified = 0
        var limited = false
        var lastProgress: TimeInterval = 0

        init(_ control: FileOperationCancellation, _ options: DuplicateSpaceOptions) {
            self.control = control; self.options = options
        }

        func check(_ bytes: Int64 = 0) throws {
            try control.checkCancellation()
            if ProcessInfo.processInfo.systemUptime - start >= options.maxSeconds
                || bytes > max(0, options.maxReadBytes - bytesRead) {
                limited = true
                throw ScanError.exhausted
            }
        }

        func publish(_ phase: DuplicateSpaceProgress.Phase, force: Bool = false,
                     _ progress: (DuplicateSpaceProgress) -> Void) {
            let now = ProcessInfo.processInfo.systemUptime
            if force || now - lastProgress >= 0.10 {
                lastProgress = now
                progress(.init(phase: phase, visited: visited, verified: verified, bytesRead: bytesRead))
            }
        }
    }

    static func saturatingAdd(_ a: Int64, _ b: Int64) -> Int64 {
        let (value, overflow) = a.addingReportingOverflow(b)
        return overflow ? Int64.max : value
    }

    static func saturatingMultiply(_ a: Int64, _ b: Int64) -> Int64 {
        let (value, overflow) = a.multipliedReportingOverflow(by: b)
        return overflow ? Int64.max : value
    }

    nonisolated static func scan(_ requested: URL,
                                 policy: DuplicateSpacePolicy = .init(),
                                 options: DuplicateSpaceOptions = .init(),
                                 control: FileOperationCancellation = .init(),
                                 progress: (DuplicateSpaceProgress) -> Void = { _ in }) -> DuplicateSpaceReport {
        let budget = Budget(control, options)
        var groups = [DuplicateSpaceGroup]()
        func finish(_ state: DuplicateSpaceReport.State, _ scope: URL?) -> DuplicateSpaceReport {
            .init(scope: scope, state: state,
                  groups: groups.sorted { a, b in
                      if a.logicalDuplicateBytes != b.logicalDuplicateBytes { return a.logicalDuplicateBytes > b.logicalDuplicateBytes }
                      return (a.files.first?.url.path ?? "") < (b.files.first?.url.path ?? "")
                  },
                  visited: budget.visited, candidates: budget.candidateCount,
                  inaccessible: budget.inaccessible, protected: budget.protected, bytesRead: budget.bytesRead)
        }
        guard !control.isCancelled else { return finish(.cancelled, nil) }
        guard let scope = policy.scope(for: requested),
              let fd = DuplicateSpacePolicy.openDirectory(scope.path) else { return finish(.unavailable, nil) }
        var rootStatus = stat()
        let rootOK = fstat(fd, &rootStatus) == 0
        close(fd)
        guard rootOK else { return finish(.unavailable, nil) }

        var buckets: [Int64: [DuplicateSpaceFile]] = [:]
        // Keep discovery memory bounded even if the user chooses an enormous
        // directory tree. Each visited entry counts, not just candidate files.
        var pending = [(scope.path, 0)]
        var discoveryStopped = false
        budget.publish(.discovering, force: true, progress)
        while !pending.isEmpty && !discoveryStopped && !control.isCancelled {
            let (path, depth) = pending.removeLast()
            do { try budget.check() } catch { break }
            guard depth < 128 else { budget.limited = true; continue }
            guard let dirFD = policy.checkedDirectory(path) else { budget.inaccessible += 1; continue }
            var dirStatus = stat()
            guard fstat(dirFD, &dirStatus) == 0, dirStatus.st_dev == rootStatus.st_dev,
                  policy.directoryEligible(path, fd: dirFD) else {
                close(dirFD); budget.protected += 1; continue
            }
            guard let directory = fdopendir(dirFD) else { close(dirFD); budget.inaccessible += 1; continue }
            while !control.isCancelled {
                errno = 0
                guard let entry = readdir(directory) else {
                    if errno != 0 { budget.inaccessible += 1 }
                    break
                }
                let name = POSIXDirectoryHelpers.nameString(from: entry)
                if name == "." || name == ".." { continue }
                if budget.visited >= max(0, options.maxEntries) {
                    budget.limited = true; discoveryStopped = true; break
                }
                budget.visited += 1
                if budget.visited % 128 == 0 {
                    do { try budget.check() } catch { discoveryStopped = true; break }
                    budget.publish(.discovering, progress)
                }
                let fullPath = POSIXDirectoryHelpers.joinPath(path, name)
                guard policy.allowed(fullPath) else { budget.protected += 1; continue }
                var st = stat()
                guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { budget.inaccessible += 1; continue }
                guard st.st_dev == rootStatus.st_dev, (st.st_flags & UInt32(SF_DATALESS)) == 0 else {
                    budget.protected += 1; continue
                }
                if (st.st_mode & S_IFMT) == S_IFDIR {
                    if pending.count >= options.maxCandidates { budget.limited = true; discoveryStopped = true; break }
                    pending.append((fullPath, depth + 1))
                } else {
                    guard policy.fileEligible(st) else { budget.protected += 1; continue }
                    let size = Int64(st.st_size)
                    guard size >= max(1, options.minimumBytes) else { continue }
                    if budget.candidateCount >= max(0, options.maxCandidates) {
                        budget.limited = true; discoveryStopped = true; break
                    }
                    let version = DuplicateFileVersion(st)
                    let file = DuplicateSpaceFile(url: URL(fileURLWithPath: fullPath),
                                                 identity: version.identity, bytes: size,
                                                 allocatedBytes: max(0, Int64(st.st_blocks) * 512),
                                                 modified: Date(timeIntervalSince1970: Double(version.mtimeSec) + Double(version.mtimeNS) / 1e9),
                                                 version: version)
                    buckets[size, default: []].append(file)
                    budget.candidateCount += 1
                }
            }
            closedir(directory)
        }

        guard !control.isCancelled else { return finish(.cancelled, scope) }
        budget.publish(.verifying, force: true, progress)
        var resultCount = 0
        // Process largest potential groups first; bounded, partial reports
        // still contain meaningful confirmed groups rather than arbitrary rows.
        let sizes = buckets.keys.filter { (buckets[$0]?.count ?? 0) > 1 }.sorted(by: >)
        candidateLoop: for size in sizes {
            guard let candidates = buckets.removeValue(forKey: size) else { continue }
            do { try budget.check() } catch { break }
            var sampled: [Data: [DuplicateSpaceFile]] = [:]
            for file in candidates {
                do {
                    let signature = try digest(file, scope: scope, policy: policy, budget: budget, sampled: true)
                    sampled[signature, default: []].append(file)
                } catch {
                    if budget.control.isCancelled || budget.limited && (error as? ScanError) == .exhausted { break candidateLoop }
                    if (error as? ScanError) == .protected { budget.protected += 1 }
                    else { budget.inaccessible += 1 }
                }
                budget.publish(.verifying, progress)
            }
            for candidates in sampled.values where candidates.count > 1 {
                var full: [Data: [DuplicateSpaceFile]] = [:]
                for file in candidates {
                    do {
                        let signature = try digest(file, scope: scope, policy: policy, budget: budget, sampled: false)
                        full[signature, default: []].append(file)
                    } catch {
                        if budget.control.isCancelled || budget.limited && (error as? ScanError) == .exhausted { break candidateLoop }
                        if (error as? ScanError) == .protected { budget.protected += 1 }
                        else { budget.inaccessible += 1 }
                    }
                    budget.verified += 1
                    budget.publish(.verifying, progress)
                }
                for matches in full.values where matches.count > 1 {
                    // Byte-for-byte confirmation, not just a digest. A hash
                    // collision cannot classify distinct files as duplicates.
                    var classes = [[DuplicateSpaceFile]]()
                    for file in matches.sorted(by: { $0.url.path < $1.url.path }) {
                        do {
                            try budget.check()
                            var matched = false
                            for index in classes.indices {
                                guard let representative = classes[index].first else { continue }
                                if try sameContent(representative, file, scope: scope, policy: policy, budget: budget) {
                                    classes[index].append(file); matched = true; break
                                }
                            }
                            if !matched { classes.append([file]) }
                        } catch {
                            if budget.control.isCancelled || budget.limited && (error as? ScanError) == .exhausted { break candidateLoop }
                            if (error as? ScanError) == .protected { budget.protected += 1 }
                            else { budget.inaccessible += 1 }
                        }
                        budget.publish(.verifying, progress)
                    }
                    // Every member is checked against its unchanged anchor;
                    // check paths again at publication to avoid stale groups.
                    for item in classes where item.count > 1 {
                        let fresh = item.filter { current($0, scope: scope, policy: policy) }
                        guard fresh.count == item.count else { budget.inaccessible += item.count - fresh.count; continue }
                        guard resultCount + fresh.count <= options.maxResultFiles else {
                            budget.limited = true; break candidateLoop
                        }
                        groups.append(.init(files: fresh))
                        resultCount += fresh.count
                    }
                }
            }
        }
        budget.publish(.verifying, force: true, progress)
        if control.isCancelled { groups.removeAll(); return finish(.cancelled, scope) }
        return finish(budget.limited || budget.inaccessible > 0 ? .partial : .complete, scope)
    }

    private static func withFile<T>(_ file: DuplicateSpaceFile, scope: URL, policy: DuplicateSpacePolicy,
                                    _ body: (Int32) throws -> T) throws -> T {
        let path = file.url.path
        guard DuplicateSpacePolicy.contains(path, in: scope.path), policy.allowed(path),
              let parent = policy.checkedDirectory(file.url.deletingLastPathComponent().path)
        else { throw ScanError.changed }
        defer { close(parent) }
        guard policy.directoryEligible(file.url.deletingLastPathComponent().path, fd: parent),
              let values = try? file.url.resourceValues(forKeys: [.isUbiquitousItemKey, .isAliasFileKey]),
              values.isUbiquitousItem != true, values.isAliasFile != true
        else { throw ScanError.protected }
        let fd = openat(parent, file.url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw ScanError.unreadable }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, policy.fileEligible(before), DuplicateFileVersion(before) == file.version
        else { throw ScanError.changed }
        // Resource forks represent additional file content. Do not classify
        // them as identical using just the ordinary data fork.
        let forkLength = fgetxattr(fd, "com.apple.ResourceFork", nil, 0, 0, 0)
        guard forkLength == 0 || (forkLength < 0 && errno == ENOATTR) else { throw ScanError.protected }
        let result = try body(fd)
        var after = stat()
        guard fstat(fd, &after) == 0, DuplicateFileVersion(after) == file.version,
              current(file, scope: scope, policy: policy) else { throw ScanError.changed }
        return result
    }

    private static func current(_ file: DuplicateSpaceFile, scope: URL, policy: DuplicateSpacePolicy) -> Bool {
        let path = file.url.path
        guard DuplicateSpacePolicy.contains(path, in: scope.path), policy.allowed(path),
              let parent = policy.checkedDirectory(file.url.deletingLastPathComponent().path) else { return false }
        defer { close(parent) }
        var info = stat()
        return fstatat(parent, file.url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0
            && policy.fileEligible(info) && DuplicateFileVersion(info) == file.version
    }

    private static func read(_ fd: Int32, at offset: Int64, count: Int, budget: Budget) throws -> Data {
        try budget.check(Int64(count))
        var data = Data(count: count)
        let readCount: Int = data.withUnsafeMutableBytes { buffer in
            var completed = 0
            while completed < count {
                if budget.control.isCancelled { break }
                let amount = pread(fd, buffer.baseAddress!.advanced(by: completed), count - completed, off_t(offset + Int64(completed)))
                if amount < 0 && errno == EINTR { continue }
                if amount <= 0 { break }
                completed += amount
            }
            return completed
        }
        budget.bytesRead = saturatingAdd(budget.bytesRead, Int64(readCount))
        try budget.control.checkCancellation()
        guard readCount == count else { throw ScanError.unreadable }
        return data
    }

    private static func digest(_ file: DuplicateSpaceFile, scope: URL, policy: DuplicateSpacePolicy,
                               budget: Budget, sampled: Bool) throws -> Data {
        try withFile(file, scope: scope, policy: policy) { fd in
            var hash = SHA256()
            let size = file.bytes
            if sampled && size > Int64(sampleSize * 3) {
                let offsets = [Int64(0), (size - Int64(sampleSize)) / 2, size - Int64(sampleSize)]
                for offset in offsets { hash.update(data: try read(fd, at: offset, count: sampleSize, budget: budget)) }
            } else {
                var offset: Int64 = 0
                while offset < size {
                    let count = Int(min(Int64(chunk), size - offset))
                    hash.update(data: try read(fd, at: offset, count: count, budget: budget))
                    offset += Int64(count)
                }
            }
            return Data(hash.finalize())
        }
    }

    private static func sameContent(_ a: DuplicateSpaceFile, _ b: DuplicateSpaceFile,
                                    scope: URL, policy: DuplicateSpacePolicy, budget: Budget) throws -> Bool {
        guard a.bytes == b.bytes, a.identity != b.identity else { return false }
        return try withFile(a, scope: scope, policy: policy) { fdA in
            try withFile(b, scope: scope, policy: policy) { fdB in
                try compare(fdA, fdB, bytes: a.bytes, budget: budget)
            }
        }
    }

    private static func compare(_ fdA: Int32, _ fdB: Int32, bytes: Int64, budget: Budget) throws -> Bool {
        var offset: Int64 = 0
        while offset < bytes {
            let count = Int(min(Int64(chunk), bytes - offset))
            let left = try read(fdA, at: offset, count: count, budget: budget)
            let right = try read(fdB, at: offset, count: count, budget: budget)
            if left != right { return false }
            offset += Int64(count)
        }
        return true
    }

    /// Every checkbox operation uses the same selection invariant as the
    /// backend. A programmatic caller cannot bypass the last-copy safeguard.
    static func canSelect(_ urls: Set<URL>, in groups: [DuplicateSpaceGroup]) -> Bool {
        var remaining = urls
        for group in groups {
            let paths = Set(group.files.map(\.url))
            let selected = remaining.intersection(paths)
            if !selected.isEmpty && selected.count >= paths.count { return false }
            remaining.subtract(selected)
        }
        return remaining.isEmpty
    }

    struct TrashReceipt {
        fileprivate let change: FileChange
        fileprivate let version: DuplicateFileVersion
        fileprivate let parentIdentity: FileIdentity
    }

    struct TrashResult {
        var moved: [URL] = []
        var receipts: [TrashReceipt] = []
        var removedPaths: Set<String> = []
        var skipped: [URL] = []
        var errors: [String] = []
        var cancelled = false
        var rejectedSelection = false
    }

    /// The injected native provider is used exclusively by isolated
    /// regression fixtures. The app always invokes the system Trash.
    nonisolated static func trashSelected(_ selection: Set<URL>, report: DuplicateSpaceReport,
                                          policy: DuplicateSpacePolicy = .init(),
                                          control: FileOperationCancellation = .init(),
                                          trash: (URL) throws -> URL? = { url in
                                              var result: NSURL?
                                              try FileManager.default.trashItem(at: url, resultingItemURL: &result)
                                              return result as URL?
                                          }) -> TrashResult {
        var result = TrashResult()
        guard !control.isCancelled else { result.cancelled = true; return result }
        guard let scope = report.scope, report.state == .complete || report.state == .partial,
              policy.scope(for: scope) == scope, !selection.isEmpty,
              canSelect(selection, in: report.groups) else { result.rejectedSelection = true; return result }

        var options = DuplicateSpaceOptions()
        options.maxSeconds = 120
        options.maxReadBytes = 48 * 1024 * 1024 * 1024
        let budget = Budget(control, options)
        for group in report.groups {
            let targets = group.files.filter { selection.contains($0.url) }
            guard !targets.isEmpty else { continue }
            // Never choose a retained copy from outside the scanned group.
            guard let kept = group.files.first(where: { !selection.contains($0.url) && current($0, scope: scope, policy: policy) }) else {
                result.skipped.append(contentsOf: targets.map(\.url)); continue
            }
            for target in targets {
                if control.isCancelled { result.cancelled = true; break }
                do {
                    // Content + scanned stat version (including ctime, birth
                    // and link count) are checked against the kept copy
                    // immediately before the existing safe Trash pathway.
                    guard try sameContent(kept, target, scope: scope, policy: policy, budget: budget),
                          current(kept, scope: scope, policy: policy),
                          current(target, scope: scope, policy: policy)
                    else { throw ScanError.changed }
                    try budget.control.checkCancellation()
                    let change = try stageAndTrash(target, kept: kept, scope: scope, policy: policy,
                                                   budget: budget, trash: trash)
                    result.moved.append(target.url)
                    result.removedPaths.insert(target.url.path)
                    if let change { result.receipts.append(change) }
                    else { result.errors.append(L("已移到废纸篓，但无法验证撤销目标：\(target.url.lastPathComponent)", "Moved to Trash, but undo destination could not be verified: \(target.url.lastPathComponent)")) }
                } catch {
                    result.skipped.append(target.url)
                    if !(error is ScanError) && !control.isCancelled { result.errors.append(error.localizedDescription) }
                    if control.isCancelled { result.cancelled = true; break }
                }
            }
            if result.cancelled { break }
        }
        if control.isCancelled { result.cancelled = true }
        return result
    }

    /// Rename into a random, private same-parent directory through the
    /// verified directory descriptor, then re-check the staged identity and
    /// bytes. A replacement between preflight and rename is restored, never
    /// trashed. The staging directory is removed ONLY if empty.
    private static func stageAndTrash(_ target: DuplicateSpaceFile, kept: DuplicateSpaceFile,
                                      scope: URL, policy: DuplicateSpacePolicy, budget: Budget,
                                      trash: (URL) throws -> URL?) throws -> TrashReceipt? {
        let parentURL = target.url.deletingLastPathComponent()
        guard let parent = policy.checkedDirectory(parentURL.path) else { throw ScanError.changed }
        defer { close(parent) }
        let stageName = ".FinderX-duplicate-" + UUID().uuidString
        let stageURL = parentURL.appendingPathComponent(stageName, isDirectory: true)
        let name = target.url.lastPathComponent
        guard mkdirat(parent, stageName, 0o700) == 0 else { throw fileSystemError(errno, at: stageURL) }
        // No recursive removal, even when a Trash provider does nothing or
        // another process deposits unreviewed content at the stage path.
        let stage = openat(parent, stageName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard stage >= 0 else {
            _ = unlinkat(parent, stageName, AT_REMOVEDIR)
            throw ScanError.changed
        }
        defer { close(stage) }
        var stageInfo = stat()
        var parentInfo = stat()
        guard fstat(stage, &stageInfo) == 0, fstat(parent, &parentInfo) == 0 else { throw ScanError.changed }
        let stageID = FileIdentity(stageInfo), parentID = FileIdentity(parentInfo)
        func stageStillBound() -> Bool {
            var atParent = stat()
            guard fstatat(parent, stageName, &atParent, AT_SYMLINK_NOFOLLOW) == 0,
                  FileIdentity(atParent) == stageID,
                  let actual = policy.checkedDirectory(parentURL.path) else { return false }
            defer { close(actual) }
            var actualInfo = stat()
            return fstat(actual, &actualInfo) == 0 && FileIdentity(actualInfo) == parentID
        }
        defer {
            if stageStillBound() { _ = unlinkat(parent, stageName, AT_REMOVEDIR) }
        }
        try budget.control.checkCancellation()
        var original = stat()
        guard stageStillBound(), fstatat(parent, name, &original, AT_SYMLINK_NOFOLLOW) == 0,
              DuplicateFileVersion(original) == target.version, current(kept, scope: scope, policy: policy)
        else { throw ScanError.changed }

        guard renameatx_np(parent, name, stage, name, UInt32(RENAME_EXCL)) == 0
        else { throw fileSystemError(errno, at: target.url) }
        let stagedURL = stageURL.appendingPathComponent(name)
        do {
            let staged = openat(stage, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard staged >= 0 else { throw ScanError.changed }
            defer { close(staged) }
            var before = stat()
            guard fstat(staged, &before) == 0, policy.fileEligible(before),
                  target.version.matchesAfterRename(DuplicateFileVersion(before)) else { throw ScanError.changed }
            let version = DuplicateFileVersion(before)
            let forkLength = fgetxattr(staged, "com.apple.ResourceFork", nil, 0, 0, 0)
            guard forkLength == 0 || (forkLength < 0 && errno == ENOATTR) else { throw ScanError.protected }
            let equal = try withFile(kept, scope: scope, policy: policy) { keptFD in
                try compare(staged, keptFD, bytes: target.bytes, budget: budget)
            }
            var after = stat(), stagedPath = stat()
            guard equal, fstat(staged, &after) == 0, DuplicateFileVersion(after) == version,
                  fstatat(stage, name, &stagedPath, AT_SYMLINK_NOFOLLOW) == 0,
                  DuplicateFileVersion(stagedPath) == version, stageStillBound(),
                  current(kept, scope: scope, policy: policy) else { throw ScanError.changed }
            try budget.control.checkCancellation()
            let receipt = try trash(stagedURL)
            var remaining = stat()
            guard fstatat(stage, name, &remaining, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else { throw ScanError.changed }
            // The provider's returned URL is only a receipt candidate. Bind
            // it to a real Trash directory, an unchanged inode and a
            // non-following parent identity before offering Restore.
            if let receipt = receipt?.standardized, receipt != target.url, receipt != stagedURL {
                let trashParent = receipt.deletingLastPathComponent()
                let name = trashParent.lastPathComponent
                let nativeTrash = name == ".Trash" || (name == String(policy.owner)
                    && trashParent.deletingLastPathComponent().lastPathComponent == ".Trashes")
                if nativeTrash, let trashFD = DuplicateSpacePolicy.openDirectory(trashParent.path) {
                    defer { close(trashFD) }
                    var trashParentStat = stat(), trashVersion = stat()
                    if fstat(trashFD, &trashParentStat) == 0,
                       fstatat(trashFD, receipt.lastPathComponent, &trashVersion, AT_SYMLINK_NOFOLLOW) == 0,
                       policy.fileEligible(trashVersion),
                       target.version.matchesAfterRename(DuplicateFileVersion(trashVersion)) {
                        let change = FileChange(original: target.url, current: receipt, identity: target.identity)
                        return TrashReceipt(change: change, version: DuplicateFileVersion(trashVersion),
                                            parentIdentity: FileIdentity(trashParentStat))
                    }
                }
            }
            return nil
        } catch {
            // Restore without overwrite. If the original path is now occupied
            // or the native provider already moved the staged item, preserve
            // anything left in staging and surface recovery instructions.
            if renameatx_np(stage, name, parent, name, UInt32(RENAME_EXCL)) != 0 {
                // No recursive delete in defer; the visible path is given to
                // the user for manual recovery.
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: L("无法确认还原，请检查原路径、废纸篓及暂存位置：\(stagedURL.path)",
                                                 "Could not confirm restoration. Check the original path, Trash and recovery location: \(stagedURL.path)")
                ])
            }
            throw error
        }
    }

    struct RestoreResult {
        var restored: [URL] = []
        var remaining: [TrashReceipt] = []
        var errors: [String] = []
    }

    /// Only receipts issued by the native Trash provider are offered.
    /// No redo is registered: any later clean must re-scan and prove that
    /// another retained copy still exists.
    nonisolated static func restore(_ receipts: [TrashReceipt],
                                    policy: DuplicateSpacePolicy = .init(),
                                    control: FileOperationCancellation = .init()) -> RestoreResult {
        var result = RestoreResult()
        for receipt in receipts {
            let change = receipt.change
            do {
                try control.checkCancellation()
                guard policy.allowed(change.original.path),
                      let destination = policy.checkedDirectory(change.original.deletingLastPathComponent().path)
                else { throw ScanError.changed }
                defer { close(destination) }
                guard let source = DuplicateSpacePolicy.openDirectory(change.current.deletingLastPathComponent().path)
                else { throw ScanError.changed }
                defer { close(source) }
                var st = stat(), sourceInfo = stat()
                guard fstat(source, &sourceInfo) == 0, FileIdentity(sourceInfo) == receipt.parentIdentity,
                      fstatat(source, change.current.lastPathComponent, &st, AT_SYMLINK_NOFOLLOW) == 0,
                      DuplicateFileVersion(st) == receipt.version, policy.fileEligible(st) else { throw ScanError.changed }
                guard renameatx_np(source, change.current.lastPathComponent, destination, change.original.lastPathComponent,
                                   UInt32(RENAME_EXCL)) == 0 else { throw fileSystemError(errno, at: change.original) }
                var moved = stat()
                guard fstatat(destination, change.original.lastPathComponent, &moved, AT_SYMLINK_NOFOLLOW) == 0,
                      FileIdentity(moved) == change.identity else {
                    _ = renameatx_np(destination, change.original.lastPathComponent, source, change.current.lastPathComponent, UInt32(RENAME_EXCL))
                    throw ScanError.changed
                }
                result.restored.append(change.original)
            } catch {
                result.remaining.append(receipt)
                result.errors.append(change.original.lastPathComponent + " · " + error.localizedDescription)
            }
        }
        return result
    }

}

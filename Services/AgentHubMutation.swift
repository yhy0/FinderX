import Darwin
import Foundation

/// Filesystem transactions for Agent Hub. Every original (including dangling
/// symlinks) is backed up under a unique, never-overwritten sibling name. Staging
/// and backup paths live on the same volume so their publication uses an atomic,
/// exclusive rename. On rollback we preserve even our published objects if they
/// may have been observed/edited by another process.
struct AgentHubEntryStamp: Equatable {
    let device: UInt64
    let inode: UInt64
    let mode: UInt32
    let size: Int64
    let seconds: Int64
    let nanoseconds: Int64
    var isLink: Bool { mode & UInt32(S_IFMT) == UInt32(S_IFLNK) }
    var isDirectory: Bool { mode & UInt32(S_IFMT) == UInt32(S_IFDIR) }
    var isRegular: Bool { mode & UInt32(S_IFMT) == UInt32(S_IFREG) }
    func sameObject(_ other: Self) -> Bool { device == other.device && inode == other.inode }
}

struct AgentHubMutationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class AgentHubMutation {
    typealias Publisher = (URL, URL) throws -> Void
    private struct Receipt {
        let destination: URL
        let backup: URL?
        let originalStamp: AgentHubEntryStamp?
        let publishedStamp: AgentHubEntryStamp
    }
    private let fm: FileManager
    private let publish: Publisher
    private let allowedRoot: URL?
    private var receipts: [Receipt] = []
    private(set) var backups: [URL] = []

    init(fileManager: FileManager = .default, root: URL? = nil, publish: Publisher? = nil) {
        self.fm = fileManager
        self.allowedRoot = root
        self.publish = publish ?? Self.renameExclusive
    }

    /// A mutation may not traverse an unexpected symlink in its parent path. Paths
    /// already canonicalized to the allowed root are supported (e.g. /var -> /private/var).
    static func assertDestination(_ url: URL, under root: URL) throws {
        let lexicalRoot = root.standardizedFileURL.path
        let actualRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let prefix = [lexicalRoot, actualRoot].first(where: { path.hasPrefix($0 + "/") })
        guard let prefix else {
            throw AgentHubMutationError(message: L("拒绝修改工作范围外路径：\(path)", "Refusing mutation outside allowed root: \(path)"))
        }
        let relative = path.dropFirst(prefix.count + 1).split(separator: "/")
        var parent = URL(fileURLWithPath: actualRoot, isDirectory: true)
        for component in relative.dropLast() {
            parent.appendPathComponent(String(component), isDirectory: true)
            if let entry = try stamp(parent), !entry.isDirectory || entry.isLink {
                throw AgentHubMutationError(message: L("父路径包含软链或非目录，请先检查：\(parent.path)", "Unexpected symlink or non-directory ancestor: \(parent.path)"))
            }
        }
    }

    static func stamp(_ url: URL) throws -> AgentHubEntryStamp? {
        var st = stat()
        let status = url.path.withCString { lstat($0, &st) }
        if status != 0 {
            let code = errno
            if code == ENOENT { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: url.path])
        }
        return AgentHubEntryStamp(device: UInt64(bitPattern: Int64(st.st_dev)), inode: UInt64(st.st_ino),
                                  mode: UInt32(st.st_mode), size: Int64(st.st_size),
                                  seconds: Int64(st.st_mtimespec.tv_sec), nanoseconds: Int64(st.st_mtimespec.tv_nsec))
    }

    static func renameExclusive(_ from: URL, _ to: URL) throws {
        let result = from.path.withCString { a in to.path.withCString { b in renamex_np(a, b, UInt32(RENAME_EXCL)) } }
        if result != 0 {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: to.path])
        }
    }

    static func canonicalEntryPath(_ url: URL) -> String {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
    }

    static func sameLink(_ path: URL, target: URL) -> Bool {
        guard let raw = try? FileManager.default.destinationOfSymbolicLink(atPath: path.path) else { return false }
        let destination = raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : path.deletingLastPathComponent().appendingPathComponent(raw)
        return destination.standardizedFileURL.path == target.standardizedFileURL.path
    }

    /// Exact byte comparison and recursive directory comparison, without following
    /// nested symlinks. Divergent source entries are conflicts, never overwritten.
    static func equivalent(_ a: URL, _ b: URL) throws -> Bool {
        guard let first = try stamp(a), let second = try stamp(b) else { return false }
        if first.device == second.device && first.inode == second.inode { return true }
        if first.isLink || second.isLink {
            guard first.isLink && second.isLink else { return false }
            let x = try FileManager.default.destinationOfSymbolicLink(atPath: a.path)
            let y = try FileManager.default.destinationOfSymbolicLink(atPath: b.path)
            return x == y
        }
        if first.isDirectory || second.isDirectory {
            guard first.isDirectory && second.isDirectory else { return false }
            let fm = FileManager.default
            let left = try fm.contentsOfDirectory(atPath: a.path).sorted()
            let right = try fm.contentsOfDirectory(atPath: b.path).sorted()
            guard left == right else { return false }
            for name in left {
                guard try equivalent(a.appendingPathComponent(name), b.appendingPathComponent(name)) else { return false }
            }
            return true
        }
        guard first.isRegular && second.isRegular, first.size == second.size else { return false }
        return FileManager.default.contentsEqual(atPath: a.path, andPath: b.path)
    }

    static func resolveExisting(_ url: URL, directory: Bool? = nil) throws -> URL {
        let resolved = url.resolvingSymlinksInPath()
        guard let entry = try stamp(resolved), !entry.isLink,
              directory.map({ $0 ? entry.isDirectory : entry.isRegular }) ?? (entry.isRegular || entry.isDirectory) else {
            throw AgentHubMutationError(message: L("来源不存在、类型错误或软链失效：\(url.path)", "Missing, invalid or dangling source: \(url.path)"))
        }
        return resolved
    }

    /// Never delete or reuse an older backup, even if it is a dangling symlink.
    private func moveToUniqueBackup(_ url: URL) throws -> URL {
        for i in 0..<10_000 {
            let candidate = i == 0 ? url.appendingPathExtension("bak")
                : url.appendingPathExtension("bak.\(i)")
            do {
                try Self.renameExclusive(url, candidate)
                return candidate
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
                continue
            }
        }
        throw AgentHubMutationError(message: L("无法为 \(url.path) 分配唯一备份名", "Could not allocate unique backup: \(url.path)"))
    }

    private func stagedDirectory(for destination: URL) throws -> (URL, AgentHubEntryStamp) {
        let directory = destination.deletingLastPathComponent().appendingPathComponent(".finderx-stage-\(UUID().uuidString)", isDirectory: true)
        let status = directory.path.withCString { mkdir($0, mode_t(0o700)) }
        guard status == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: directory.path]) }
        guard let identity = try Self.stamp(directory), identity.isDirectory else { throw AgentHubMutationError(message: "Unable to verify private staging directory") }
        return (directory, identity)
    }

    func installLink(at destination: URL, target: URL, expected: AgentHubEntryStamp?) throws {
        guard Self.canonicalEntryPath(destination) != Self.canonicalEntryPath(target) else {
            throw AgentHubMutationError(message: L("不能建立指向自身的软链：\(destination.path)", "Cannot install a self-referential link: \(destination.path)"))
        }
        let resolvedTarget = try Self.resolveExisting(target)
        if Self.sameLink(destination, target: target) { return }
        let canonicalDestination = Self.canonicalEntryPath(destination)
        let finalTarget = resolvedTarget.standardizedFileURL.path
        guard finalTarget != canonicalDestination, !finalTarget.hasPrefix(canonicalDestination + "/") else {
            throw AgentHubMutationError(message: L("软链将指向被替换对象或其子项，已取消：\(destination.path)", "Symlink would refer to the replaced object or its child: \(destination.path)"))
        }
        try replace(at: destination, expected: expected) { temp in
            try fm.createSymbolicLink(atPath: temp.path, withDestinationPath: target.path)
        }
    }

    func installCopy(from source: URL, at destination: URL) throws {
        guard try Self.stamp(destination) == nil else {
            throw AgentHubMutationError(message: L("统一中心已存在同名内容：\(destination.path)", "Hub destination already exists: \(destination.path)"))
        }
        let resolved = try Self.resolveExisting(source)
        try replace(at: destination, expected: nil) { temp in
            try fm.copyItem(at: resolved, to: temp)
            guard try Self.equivalent(resolved, temp) else {
                throw AgentHubMutationError(message: L("复制期间来源内容已变化，请重试：\(source.path)", "Source changed during copy; retry: \(source.path)"))
            }
        }
    }

    func installData(_ data: Data, at destination: URL, expected: AgentHubEntryStamp?) throws {
        if let expected, !expected.isRegular {
            throw AgentHubMutationError(message: L("拒绝替换非普通文件：\(destination.path)", "Refusing to overwrite a non-regular file: \(destination.path)"))
        }
        try replace(at: destination, expected: expected) { temp in
            // The staging file starts private even before writes complete.
            let fd = temp.path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600)) }
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: temp.path]) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            let permissions = mode_t(expected.map { $0.mode & 0o777 } ?? 0o600)
            guard fchmod(fd, permissions) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: temp.path]) }
            try handle.close()
        }
    }

    private func replace(at destination: URL, expected: AgentHubEntryStamp?, prepare: (URL) throws -> Void) throws {
        if let allowedRoot { try Self.assertDestination(destination, under: allowedRoot) }
        guard try Self.stamp(destination) == expected else {
            throw AgentHubMutationError(message: L("文件在确认后已变化，请刷新重试：\(destination.path)", "File changed after preflight; refresh and retry: \(destination.path)"))
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let parentIdentity = try Self.stamp(destination.deletingLastPathComponent()), parentIdentity.isDirectory else {
            throw AgentHubMutationError(message: "Unable to verify destination directory")
        }
        let (stage, stageIdentity) = try stagedDirectory(for: destination)
        let temporary = stage.appendingPathComponent("payload")
        defer {
            if let current = try? Self.stamp(stage), current.sameObject(stageIdentity) { try? fm.removeItem(at: stage) }
        }
        try prepare(temporary)
        guard let staged = try Self.stamp(temporary), try Self.stamp(destination) == expected else {
            throw AgentHubMutationError(message: L("提交前内容已变化：\(destination.path)", "Destination changed before publication: \(destination.path)"))
        }
        var backup: URL?
        var movedStamp: AgentHubEntryStamp?
        do {
            if let allowedRoot { try Self.assertDestination(destination, under: allowedRoot) }
            guard let parentNow = try Self.stamp(destination.deletingLastPathComponent()), parentNow.sameObject(parentIdentity) else {
                throw AgentHubMutationError(message: "Destination directory changed before commit: \(destination.path)")
            }
            if let expected {
                backup = try moveToUniqueBackup(destination)
                if let backup { movedStamp = try Self.stamp(backup) }
                guard movedStamp == expected else {
                    throw AgentHubMutationError(message: L("原对象在提交时已变化，取消发布：\(destination.path)", "Original changed at commit; publication cancelled: \(destination.path)"))
                }
            }
            if let allowedRoot { try Self.assertDestination(destination, under: allowedRoot) }
            guard let parentNow = try Self.stamp(destination.deletingLastPathComponent()), parentNow.sameObject(parentIdentity),
                  try Self.stamp(temporary) == staged else { throw AgentHubMutationError(message: "Staged payload changed before publication") }
            try publish(temporary, destination)
        } catch {
            if let backup {
                do {
                    if let allowedRoot { try Self.assertDestination(destination, under: allowedRoot) }
                    guard try Self.stamp(backup) == movedStamp else { throw AgentHubMutationError(message: "Backup changed during rollback") }
                    try Self.renameExclusive(backup, destination)
                }
                catch let rollbackError {
                    throw AgentHubMutationError(message: L("发布失败且原路径已被占用；原对象保留在 \(backup.path)：\(rollbackError.localizedDescription)",
                                                           "Publication failed and original cannot be restored; retained at \(backup.path): \(rollbackError.localizedDescription)"))
                }
            }
            throw error
        }
        receipts.append(Receipt(destination: destination, backup: backup, originalStamp: expected, publishedStamp: staged))
        if let backup { backups.append(backup) }
    }

    /// Undo only objects we published. A destination changed by another process
    /// remains untouched, and its original backup remains recoverable.
    func rollback() -> [String] {
        var notes: [String] = []
        for receipt in receipts.reversed() {
            do {
                if let allowedRoot { try Self.assertDestination(receipt.destination, under: allowedRoot) }
                if let backup = receipt.backup {
                    guard try Self.stamp(backup) == receipt.originalStamp else { notes.append(backup.path); continue }
                }
                let current = try Self.stamp(receipt.destination)
                if let current {
                    guard current == receipt.publishedStamp else {
                        notes.append(receipt.backup?.path ?? receipt.destination.path)
                        continue
                    }
                    if let allowedRoot { try Self.assertDestination(receipt.destination, under: allowedRoot) }
                    // Keep the publication too, avoiding deletion races entirely.
                    let retained = try moveToUniqueBackup(receipt.destination)
                    guard try Self.stamp(retained) == current else {
                        // Restore an intervening write instead of overwriting it with our backup.
                        try Self.renameExclusive(retained, receipt.destination)
                        notes.append(receipt.backup?.path ?? receipt.destination.path)
                        continue
                    }
                    notes.append(retained.path)
                }
                if let backup = receipt.backup { try Self.renameExclusive(backup, receipt.destination) }
            } catch {
                notes.append(receipt.backup?.path ?? receipt.destination.path)
            }
        }
        receipts.removeAll()
        return notes
    }

    static func transaction<T>(root: URL? = nil, _ body: (AgentHubMutation) throws -> T) throws -> T {
        let tx = AgentHubMutation(root: root)
        do { return try body(tx) }
        catch {
            let notes = tx.rollback()
            guard !notes.isEmpty else { throw error }
            throw AgentHubMutationError(message: L("\(error.localizedDescription)\n保留的可恢复对象：\(notes.joined(separator: "\n"))", "\(error.localizedDescription)\nRetained recoverable objects: \(notes.joined(separator: "\n"))"))
        }
    }
}

/// Pure JSON merge surface; never suppress malformed roots or divergent server
/// definitions. Unknown existing hub keys remain unchanged.
struct AgentHubMCPMergePlan {
    let root: [String: Any]
    let originalHub: [String: Any]
    let addedCount: Int
    var serverCount: Int { (root["mcpServers"] as? [String: Any])?.count ?? 0 }
    var changed: Bool { !Self.equalJSON(root, originalHub) }
    var encoded: Data { get throws { try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) } }

    struct Source {
        let url: URL
        let data: Data
        let mergeRootExtras: Bool
    }

    static func parse(_ data: Data, at url: URL) throws -> [String: Any] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["mcpServers"] == nil || root["mcpServers"] is [String: Any] else {
            throw AgentHubMutationError(message: L("MCP 配置 JSON 无效，未修改任何文件：\(url.path)", "Invalid MCP JSON; no files changed: \(url.path)"))
        }
        return root
    }

    static func equalJSON(_ a: Any, _ b: Any) -> Bool {
        guard let first = try? JSONSerialization.data(withJSONObject: a, options: [.sortedKeys, .fragmentsAllowed]),
              let second = try? JSONSerialization.data(withJSONObject: b, options: [.sortedKeys, .fragmentsAllowed]) else { return false }
        return first == second
    }

    static func build(hub: Source?, sources: [Source]) throws -> Self {
        let original = try hub.map { try parse($0.data, at: $0.url) } ?? [:]
        var root = original
        var servers = original["mcpServers"] as? [String: Any] ?? [:]
        var locations = Dictionary(uniqueKeysWithValues: servers.keys.map { ($0, hub?.url.path ?? "hub") })
        var added = 0
        for source in sources {
            let parsed = try parse(source.data, at: source.url)
            if let sourceServers = parsed["mcpServers"] as? [String: Any] {
                for (key, value) in sourceServers.sorted(by: { $0.key < $1.key }) {
                    if let current = servers[key] {
                        guard equalJSON(current, value) else {
                            throw AgentHubMutationError(message: L("MCP 同名服务冲突「\(key)」：\(locations[key] ?? "hub") 与 \(source.url.path)。未修改任何文件。", "Conflicting MCP server '\(key)': \(locations[key] ?? "hub") and \(source.url.path). No files changed."))
                        }
                    } else { servers[key] = value; locations[key] = source.url.path; added += 1 }
                }
            }
            if source.mergeRootExtras {
                for (key, value) in parsed where key != "mcpServers" {
                    if let current = root[key] {
                        guard equalJSON(current, value) else {
                            throw AgentHubMutationError(message: L("MCP 顶层字段冲突「\(key)」：\(source.url.path)。未修改任何文件。", "Conflicting MCP top-level field '\(key)' in \(source.url.path). No files changed."))
                        }
                    } else { root[key] = value }
                }
            }
        }
        root["mcpServers"] = servers
        return Self(root: root, originalHub: original, addedCount: added)
    }
}

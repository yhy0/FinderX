import Darwin
import Foundation

struct FileIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    let birthSeconds: Int
    let birthNanoseconds: Int

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec
        birthNanoseconds = info.st_birthtimespec.tv_nsec
    }

    init(_ url: URL) throws {
        self.init(try fileStatus(at: url))
    }
}

// lstat also detects dangling symlinks. The entry itself is moved or copied.
func fileStatus(at url: URL) throws -> stat {
    var info = stat()
    let result = url.withUnsafeFileSystemRepresentation { path in
        path.map { lstat($0, &info) } ?? -1
    }
    guard result == 0 else { throw fileSystemError(errno, at: url) }
    return info
}

func fileSystemError(_ code: Int32, at url: URL) -> NSError {
    NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSURLErrorKey: url])
}

func renameExclusive(_ source: URL, to destination: URL) throws {
    let result = source.withUnsafeFileSystemRepresentation { sourcePath in
        destination.withUnsafeFileSystemRepresentation { destinationPath in
            guard let sourcePath, let destinationPath else {
                errno = EINVAL
                return Int32(-1)
            }
            return renamex_np(sourcePath, destinationPath, UInt32(RENAME_EXCL))
        }
    }
    guard result == 0 else { throw fileSystemError(errno, at: destination) }
}

func makeFileStagingDirectory(in directory: URL) throws -> URL {
    let staging = directory.appendingPathComponent(".FinderX-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    return staging
}

struct FileChange {
    let original: URL
    let current: URL
    let identity: FileIdentity

    func validate() throws {
        guard try FileIdentity(current) == identity else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSURLErrorKey: current,
                NSLocalizedDescriptionKey: L("“\(current.lastPathComponent)”已被替换。", "“\(current.lastPathComponent)” was replaced.")
            ])
        }
    }
}

enum FileConflictChoice {
    case keepBoth, replace, skip, cancel
}

struct FileConflict {
    let source: URL
    let destination: URL
}

final class FileOperationCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() { lock.withLock { cancelled = true } }

    func checkCancellation() throws {
        if isCancelled { throw CocoaError(.userCancelled) }
    }
}

struct FileTransferProgress {
    let processed: Int
    let currentFile: String
    var bytes: Int64 = 0
    var totalBytes: Int64?
}

struct FileTransferReport {
    var destinations: [URL] = []
    var moves: [FileChange] = []
    var skipped: [URL] = []
    var cleanupWarnings: [String] = []
}

private struct FileVersion: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified: timespec
    let changed: timespec

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec
        changed = info.st_ctimespec
    }

    static func == (lhs: FileVersion, rhs: FileVersion) -> Bool {
        lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.size == rhs.size
            && lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec
            && lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
    }
}

/// The destructive choice is scoped to the object presented in the conflict
/// dialog, not just its path. A rename changes ctime, so the detached check
/// still compares identity and content-relevant version fields.
private struct ReplacementTarget {
    let identity: FileIdentity
    let version: FileVersion

    init(_ info: stat) {
        identity = FileIdentity(info)
        version = FileVersion(info)
    }

    func validate(at url: URL) throws {
        guard let status = try? fileStatus(at: url),
              FileIdentity(status) == identity, FileVersion(status) == version else {
            throw Self.changedError(at: url)
        }
    }

    func validateDetached(_ status: stat, originalURL: URL) throws {
        let actual = FileVersion(status)
        guard FileIdentity(status) == identity,
              actual.size == version.size,
              actual.modified.tv_sec == version.modified.tv_sec,
              actual.modified.tv_nsec == version.modified.tv_nsec else {
            throw Self.changedError(at: originalURL)
        }
    }

    static func changedError(at url: URL) -> CocoaError {
        CocoaError(.fileWriteUnknown, userInfo: [
            NSURLErrorKey: url,
            NSLocalizedDescriptionKey: L("覆盖目标“\(url.lastPathComponent)”已变化，未使用之前的覆盖授权。请重新确认。",
                                          "The replacement target “\(url.lastPathComponent)” changed. Previous confirmation was not reused. Confirm again.")
        ])
    }
}

private final class CopyProgress {
    let control: FileOperationCancellation
    let report: (String, Int64, Int64?) -> Void
    var currentPath: String?
    var currentSize: Int64?
    var errorCode: Int32?
    var errorPath: String?
    var sourceVersions: [String: FileVersion]?
    let sourceDevice: dev_t

    init(source: URL, control: FileOperationCancellation, verifySource: Bool,
         report: @escaping (String, Int64, Int64?) -> Void) throws {
        self.control = control
        self.report = report
        let info = try fileStatus(at: source)
        sourceDevice = info.st_dev
        if verifySource { sourceVersions = [source.path: FileVersion(info)] }
    }

    func checkEntry(at source: UnsafePointer<CChar>) -> Bool {
        guard sourceVersions != nil else { return true }
        var info = stat()
        let path = String(cString: source)
        if lstat(source, &info) != 0 {
            errorCode = errno
        } else if info.st_dev != sourceDevice {
            errorCode = EXDEV
        } else {
            if sourceVersions?[path] == nil { sourceVersions?[path] = FileVersion(info) }
            return true
        }
        errorPath = path
        return false
    }

    func validateSource() throws {
        guard let sourceVersions else { return }
        for (path, original) in sourceVersions {
            try control.checkCancellation()
            let url = URL(fileURLWithPath: path)
            guard FileVersion(try fileStatus(at: url)) == original else {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSURLErrorKey: url,
                    NSLocalizedDescriptionKey: L("传输期间“\(url.lastPathComponent)”发生了变化。", "“\(url.lastPathComponent)” changed during the transfer.")
                ])
            }
        }
    }

    func update(path: String, bytes: Int64) {
        if currentPath != path {
            currentPath = path
            currentSize = (try? fileStatus(at: URL(fileURLWithPath: path))).map(\.st_size)
        }
        report((path as NSString).lastPathComponent, bytes, currentSize)
    }
}

enum FileTransfer {
    private static let fm = FileManager.default

    static func perform(
        _ request: FileTransferRequest,
        control: FileOperationCancellation,
        resolveConflict: (FileConflict) -> FileConflictChoice,
        progress: @escaping (FileTransferProgress) -> Void
    ) throws -> FileTransferReport {
        let directory = request.destination.resolvingSymlinksInPath().standardizedFileURL
        var report = FileTransferReport()
        var affectedDirectories: Set<URL> = [request.destination.standardizedFileURL]
        let urls = request.urls
        defer {
            for dest in report.destinations {
                FolderSizeCalculator.shared.invalidate(containing: dest, includingDescendants: true)
            }
            affectedDirectories.forEach { FileOperations.notifyChange(in: $0) }
        }

        for (index, source) in urls.enumerated() {
            let parent = source.deletingLastPathComponent()
            let canonicalParent = parent.resolvingSymlinksInPath().standardizedFileURL
            let canonicalSource = canonicalParent.appendingPathComponent(source.lastPathComponent)
            var update = FileTransferProgress(processed: index, currentFile: source.lastPathComponent)
            do {
                try control.checkCancellation()
                if directory.path == canonicalSource.path || directory.path.hasPrefix(canonicalSource.path + "/")
                    || (!request.copy && directory.path == canonicalParent.path) {
                    report.skipped.append(source)
                    continue
                }

                let identity = try FileIdentity(source)
                let originalDestination = directory.appendingPathComponent(source.lastPathComponent)
                var destination = originalDestination
                var disposition: FileConflictChoice?
                var stage: URL?
                defer { if let stage { try? fm.removeItem(at: stage) } }
                progress(update)

                while true {
                    try control.checkCancellation()
                    var replacement: ReplacementTarget?
                    if let existing = try? fileStatus(at: destination) {
                        // Capture before waiting on the user's confirmation.
                        // A competing writer must not inherit an earlier Replace.
                        let target = ReplacementTarget(existing)
                        let choice = disposition ?? resolveConflict(FileConflict(source: source, destination: originalDestination))
                        switch choice {
                        case .cancel:
                            control.cancel()
                            try control.checkCancellation()
                        case .skip:
                            report.skipped.append(source)
                        case .keepBoth:
                            disposition = choice
                            destination = availableName(for: originalDestination)
                            continue
                        case .replace:
                            try control.checkCancellation()
                            try target.validate(at: destination)
                            if target.identity == identity {
                                report.skipped.append(source)
                            } else {
                                replacement = target
                            }
                        }
                        if replacement == nil { break }
                    }

                    do {
                        if request.copy {
                            let output: URL
                            if let staging = stage {
                                output = staging.appendingPathComponent("item")
                            } else {
                                let staging = try makeFileStagingDirectory(in: directory)
                                stage = staging
                                output = staging.appendingPathComponent("item")
                                try copy(source, to: output, control: control) { name, bytes, total in
                                    progress(FileTransferProgress(processed: index, currentFile: name, bytes: bytes, totalBytes: total))
                                }
                            }
                            try control.checkCancellation()
                            if let replacement {
                                try publishReplacing(at: destination, expected: replacement, in: directory, control: control, warning: { report.cleanupWarnings.append($0) }) {
                                    try renameExclusive(output, to: destination)
                                }
                            } else {
                                try renameExclusive(output, to: destination)
                            }
                        } else {
                            affectedDirectories.insert(parent.standardizedFileURL)
                            let change: FileChange
                            if let replacement {
                                change = try publishReplacing(at: destination, expected: replacement, in: directory, control: control, warning: { report.cleanupWarnings.append($0) }) {
                                    try move(source, identity: identity, to: destination, control: control,
                                             warning: { report.cleanupWarnings.append($0) }) { name, bytes, total in
                                        progress(FileTransferProgress(processed: index, currentFile: name, bytes: bytes, totalBytes: total))
                                    }
                                }
                            } else {
                                change = try move(source, identity: identity, to: destination, control: control,
                                                  warning: { report.cleanupWarnings.append($0) }) { name, bytes, total in
                                    progress(FileTransferProgress(processed: index, currentFile: name, bytes: bytes, totalBytes: total))
                                }
                            }
                            report.moves.append(change)
                        }
                        report.destinations.append(destination)
                        update = FileTransferProgress(processed: index + 1, currentFile: source.lastPathComponent)
                        progress(update)
                        break
                    } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST)
                        && (try? FileIdentity(destination)) != nil {
                        // A competing writer occupied the candidate after the check. Resolve it on the next pass.
                        continue
                    }
                }
            } catch {
                if (error as? CocoaError)?.code == .userCancelled {
                    DebugLog.info("FileTransfer", "Transfer cancelled src=\(source.path) dst=\(request.destination.path) copy=\(request.copy)")
                } else {
                    DebugLog.error("FileTransfer", "Transfer failed src=\(source.path) dst=\(request.destination.path) copy=\(request.copy) err=\(error.localizedDescription)")
                }
                throw FileTransferFailure(report: report, pendingSources: report.skipped + urls[index...],
                                          failedSource: source, destination: request.destination, copy: request.copy, cause: error)
            }
        }
        return report
    }

    static func move(
        _ source: URL,
        identity: FileIdentity,
        to destination: URL,
        control: FileOperationCancellation,
        warning: (String) -> Void,
        progress: @escaping (String, Int64, Int64?) -> Void
    ) throws -> FileChange {
        let change = FileChange(original: destination, current: source, identity: identity)
        try change.validate()
        try control.checkCancellation()
        do {
            try renameExclusive(source, to: destination)
            return FileChange(original: source, current: destination, identity: identity)
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EXDEV) {
            let stage = try makeFileStagingDirectory(in: destination.deletingLastPathComponent())
            defer { try? fm.removeItem(at: stage) }
            let copied = stage.appendingPathComponent("item")
            try copy(source, to: copied, control: control, verifySource: true, progress: progress)
            let copiedIdentity = try FileIdentity(copied)
            try change.validate()
            try control.checkCancellation()

            // Detach the original atomically on its own volume. It remains recoverable until publication.
            let holding = try makeFileStagingDirectory(in: source.deletingLastPathComponent())
            let original = holding.appendingPathComponent(source.lastPathComponent)
            do {
                try renameExclusive(source, to: original)
            } catch {
                try? fm.removeItem(at: holding)
                throw error
            }
            do {
                try renameExclusive(copied, to: destination)
            } catch let publicationError {
                do {
                    try renameExclusive(original, to: source)
                    try? fm.removeItem(at: holding)
                } catch {
                    throw recoveryError(at: original, cause: publicationError)
                }
                throw publicationError
            }
            do {
                try fm.removeItem(at: holding)
            } catch {
                warning(recoveryError(at: holding, cause: error).localizedDescription)
            }
            return FileChange(original: source, current: destination, identity: copiedIdentity)
        }
    }

    /// Detaches an existing destination into a same-volume staging directory before publishing
    /// the replacement. If publication fails, the original destination is restored atomically.
    private static func publishReplacing<T>(
        at destination: URL,
        expected: ReplacementTarget,
        in directory: URL,
        control: FileOperationCancellation,
        warning: (String) -> Void,
        publish: () throws -> T
    ) throws -> T {
        let holding = try makeFileStagingDirectory(in: directory)
        let backup = holding.appendingPathComponent(destination.lastPathComponent)
        do {
            try control.checkCancellation()
            try expected.validate(at: destination)
            try renameExclusive(destination, to: backup)
        } catch {
            try? fm.removeItem(at: holding)
            throw error
        }
        do {
            // The target may have changed between lstat and rename. Never
            // trash an unconfirmed entry, even if it occupied the same path.
            let detached = try fileStatus(at: backup)
            try expected.validateDetached(detached, originalURL: destination)
            let detachedVersion = FileVersion(detached)
            try control.checkCancellation()
            let result = try publish()
            do {
                let current = try fileStatus(at: backup)
                // An open writer may still edit the detached inode while a
                // cross-volume move runs. Preserve it for review if changed.
                guard FileIdentity(current) == expected.identity,
                      FileVersion(current) == detachedVersion else {
                    throw ReplacementTarget.changedError(at: destination)
                }
                try fm.removeItem(at: holding)
            } catch {
                warning(recoveryError(at: holding, cause: error).localizedDescription)
            }
            return result
        } catch let publicationError {
            do {
                try renameExclusive(backup, to: destination)
                try? fm.removeItem(at: holding)
            } catch {
                throw recoveryError(at: backup, cause: publicationError)
            }
            throw publicationError
        }
    }

    private static func recoveryError(at url: URL, cause: Error) -> NSError {
        NSError(domain: "FinderX.FileTransfer", code: 1, userInfo: [
            NSUnderlyingErrorKey: cause,
            NSURLErrorKey: url,
            NSLocalizedDescriptionKey: L("请检查保留的文件：\(url.path)", "Check the retained files at \(url.path).")
        ])
    }

    private static func availableName(for destination: URL) -> URL {
        let ext = destination.pathExtension
        let base = ext.isEmpty ? destination.lastPathComponent : destination.deletingPathExtension().lastPathComponent
        let directory = destination.deletingLastPathComponent()
        var index = 2
        while true {
            let name = "\(base) (\(index))" + (ext.isEmpty ? "" : ".\(ext)")
            let candidate = directory.appendingPathComponent(name)
            if (try? FileIdentity(candidate)) == nil { return candidate }
            index += 1
        }
    }

    static func copy(
        _ source: URL, to destination: URL, control: FileOperationCancellation, verifySource: Bool = false,
        progress: @escaping (String, Int64, Int64?) -> Void
    ) throws {
        guard let state = copyfile_state_alloc() else { throw fileSystemError(ENOMEM, at: source) }
        defer { copyfile_state_free(state) }
        let context = try CopyProgress(source: source, control: control, verifySource: verifySource, report: progress)
        let callback: copyfile_callback_t = { what, stage, state, source, _, rawContext in
            guard let rawContext else { return COPYFILE_QUIT }
            let context = Unmanaged<CopyProgress>.fromOpaque(rawContext).takeUnretainedValue()
            if context.control.isCancelled { return COPYFILE_QUIT }
            if stage == COPYFILE_ERR || what == COPYFILE_RECURSE_ERROR {
                if context.errorCode == nil { context.errorCode = errno == 0 ? EIO : errno }
                return COPYFILE_QUIT
            }
            if stage == COPYFILE_START, what == COPYFILE_RECURSE_FILE || what == COPYFILE_RECURSE_DIR,
               let source, !context.checkEntry(at: source) {
                return COPYFILE_QUIT
            }
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS, let source {
                var bytes: off_t = 0
                if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &bytes) == 0 {
                    context.update(path: String(cString: source), bytes: bytes)
                }
            }
            return COPYFILE_CONTINUE
        }
        guard copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self)) == 0,
              copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(context).toOpaque()) == 0 else {
            throw fileSystemError(errno, at: source)
        }
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_EXCL | COPYFILE_DATA_SPARSE)
        let result = withExtendedLifetime(context) {
            source.withUnsafeFileSystemRepresentation { from in
                destination.withUnsafeFileSystemRepresentation { to in copyfile(from, to, state, flags) }
            }
        }
        let error = context.errorCode ?? errno
        try control.checkCancellation()
        guard result == 0, context.errorCode == nil else {
            let failed = context.errorPath.map { URL(fileURLWithPath: $0) } ?? source
            throw fileSystemError(error == 0 ? EIO : error, at: failed)
        }
        try context.validateSource()
    }
}

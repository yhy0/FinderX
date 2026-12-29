import Darwin
import Foundation

struct ArchiveRequest {
    let action: ArchiveAction
    let sources: [URL]
    let directory: URL
    let settings: ArchiveSettings
    let archiveName: String
    var password: String? = nil
    var selectedEntryPaths: Set<String>? = nil
    var candidatePasswords: [String]? = nil

    var separatesItems: Bool {
        action == .compress && sources.count > 1 && settings.flags.includes(.separateItems)
    }

    static func baseName(for url: URL, isDirectory: Bool, flags: ArchiveFlags) -> String {
        if isDirectory || !flags.includes(.omitOriginalExtension) { return url.lastPathComponent }
        return url.deletingPathExtension().lastPathComponent
    }

    static func validatedName(_ name: String, format: ArchiveFormat) throws -> String {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = "." + format.rawValue
        if name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw ArchiveError.invalidName
        }
        return name
    }
}

struct ArchiveActivity {
    let index: Int
    let total: Int
    var bytesWritten: Int64? = nil
}

private enum ArchiveError: LocalizedError {
    case invalidName
    case emptySelection
    case emptyExtraction
    case emptyCompression
    case invalidSourcePath
    case sourceContainsScratchDirectory
    case archiverFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidName: return L("请输入有效的压缩包名称。", "Enter a valid archive name.")
        case .emptySelection: return L("请选择要处理的项目。", "Select items to archive or extract.")
        case .invalidSourcePath: return L("无法解析归档源目录。", "Could not resolve the archive source directory.")
        case .emptyCompression: return L("所选项目均已按 .gitignore 排除。", "The .gitignore rules exclude every selected item.")
        case .emptyExtraction: return L("归档中没有符合当前筛选条件的项目。", "The archive has no items matching the current filters.")
        case .sourceContainsScratchDirectory:
            return L("请选择临时目录之外的项目。", "Select items outside the archive’s temporary directory.")
        case .archiverFailed(let detail):
            return detail.isEmpty ? L("系统归档工具未能完成操作。", "The system archiver could not complete the operation.") : detail
        }
    }
}

extension FileOperations {
    @discardableResult
    static func runArchive(
        _ request: ArchiveRequest,
        onActivity: @escaping @MainActor (ArchiveActivity) -> Void,
        completion: @escaping @MainActor (Result<[URL], Error>) -> Void
    ) -> Progress {
        let progress = Progress()
        progress.isCancellable = true
        DispatchQueue.main.async { beginArchiveOperation() }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try buildArchives(request, progress: progress, onActivity: onActivity) }
            DispatchQueue.main.async {
                endArchiveOperation()
                switch result {
                case .success:
                    notifyChange(in: request.directory)
                case .failure(let error) where error is PartialArchivePublication:
                    notifyChange(in: request.directory)
                default: break
                }
                completion(result)
            }
        }
        return progress
    }

    private static func buildArchives(
        _ request: ArchiveRequest, progress: Progress, onActivity: @escaping @MainActor (ArchiveActivity) -> Void
    ) throws -> [URL] {
        let sources = try request.sources.map { source in
            let path = source.standardizedFileURL
            let parent = path.deletingLastPathComponent()
            guard let resolved = parent.withUnsafeFileSystemRepresentation({ realpath($0, nil) }) else {
                throw ArchiveError.invalidSourcePath
            }
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
                .appendingPathComponent(path.lastPathComponent, isDirectory: path.hasDirectoryPath)
        }
        guard !sources.isEmpty else { throw ArchiveError.emptySelection }
        let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: request.directory, create: true)
        defer { try? fm.removeItem(at: scratch) }

        if request.action == .compress {
            let scratchPath = scratch.resolvingSymlinksInPath().path + "/"
            guard !sources.contains(where: {
                let path = $0.resolvingSymlinksInPath().path
                return scratchPath.hasPrefix(path == "/" ? "/" : path + "/")
            }) else { throw ArchiveError.sourceContainsScratchDirectory }
        }

        let individual = request.separatesItems || request.action == .extract
        let groups = individual ? sources.map { [$0] } : [sources]
        let format = request.settings.format
        let plans = try groups.map { group in
            let source = group[0]
            if request.action == .extract {
                return (name: ArchiveOutputName(base: ArchiveFormat.extractedFolderName(for: source), ext: nil),
                        isDirectory: false, isSymbolicLink: false)
            }
            let type = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isSymbolicLink = type.isSymbolicLink == true
            let isDirectory = type.isDirectory == true && !isSymbolicLink
            let base = individual
                ? ArchiveRequest.baseName(for: source, isDirectory: isDirectory, flags: request.settings.flags)
                : try ArchiveRequest.validatedName(request.archiveName, format: format)
            return (name: ArchiveOutputName(base: base, ext: format.rawValue),
                    isDirectory: isDirectory, isSymbolicLink: isSymbolicLink)
        }
        let publication = ArchivePublication(directory: request.directory)
        let outputIndices = try publication.preflight(plans.map(\.name))
        var built: [(temporary: URL, name: ArchiveOutputName, index: Int)] = []

        for (index, group) in groups.enumerated() {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            let activity = ArchiveActivity(index: index + 1, total: groups.count)
            DispatchQueue.main.async { onActivity(activity) }
            let temp = scratch.appendingPathComponent("Result-\(index)")
            let log = scratch.appendingPathComponent("Log-\(index)")
            let first = group[0]
            switch request.action {
            case .compress:
                let plan = plans[index]
                let archive = temp.appendingPathExtension(format.rawValue)
                if format == .zip, let password = request.password, !password.isEmpty {
                    let layout = archiveSources(group)
                    let contentsOnly = group.count == 1 && plan.isDirectory && request.settings.flags.includes(.omitRootFolder)
                    var explicitEntries: [URL]?
                    if request.settings.flags.includes(.respectGitIgnore) {
                        let rulesScratch = archive.deletingLastPathComponent().appendingPathComponent(archive.lastPathComponent + "-rules", isDirectory: true)
                        try fm.createDirectory(at: rulesScratch, withIntermediateDirectories: false)
                        explicitEntries = try GitIgnoreArchiveFilter(scratch: rulesScratch).entries(for: layout.sources, progress: progress)
                        if explicitEntries?.isEmpty == true { throw ArchiveError.emptyCompression }
                    }
                    let root = contentsOnly ? group[0] : layout.root
                    try LibArchiveEngine.createEncryptedZip(
                        sources: layout.sources,
                        root: root,
                        explicitEntries: explicitEntries,
                        archiveURL: archive,
                        level: request.settings.level,
                        flags: request.settings.flags,
                        password: password,
                        progress: progress
                    ) { bytes in
                        var update = activity
                        update.bytesWritten = bytes
                        DispatchQueue.main.async { onActivity(update) }
                    }
                } else {
                    let process = try compressionProcess(group, settings: request.settings, isDirectory: plan.isDirectory,
                                                         isSymbolicLink: plan.isSymbolicLink, archive: archive, progress: progress)
                    try runArchiver(process, log: log, progress: progress, output: archive) { bytes in
                        var update = activity
                        update.bytesWritten = bytes
                        onActivity(update)
                    }
                }
                built.append((archive, plan.name, outputIndices[index]))

            case .extract:
                try fm.createDirectory(at: temp, withIntermediateDirectories: false)
                let candidates: [String]
                if let explicitCandidates = request.candidatePasswords {
                    candidates = explicitCandidates
                } else {
                    let autoTry = ArchivePasswords.autoTryPasswordBook
                    let book = autoTry ? ((try? ArchivePasswords.readBook(.decryption)) ?? []) : []
                    candidates = ArchivePasswords.candidatePasswords(prioritized: request.password, book: book, autoTryBook: autoTry)
                }
                let extracted = try LibArchiveEngine.extract(
                    archiveURL: first,
                    to: temp,
                    candidatePasswords: candidates,
                    selectedEntryPaths: request.selectedEntryPaths,
                    flags: request.settings.flags,
                    progress: progress
                )
                if let matched = extracted.matchedPassword, !matched.isEmpty,
                   request.password == matched,
                   ArchivePasswords.autoSaveDecryptionPassword {
                    try? ArchivePasswords.addToBook(matched, for: .decryption)
                }
                guard !(try fm.contentsOfDirectory(atPath: temp.path)).isEmpty else { throw ArchiveError.emptyExtraction }
                built.append((temp, plans[index].name, outputIndices[index]))
            }
        }
        if progress.isCancelled { throw CocoaError(.userCancelled) }
        return try publication.publish(built)
    }

    private static func compressionProcess(
        _ sources: [URL], settings: ArchiveSettings, isDirectory: Bool,
        isSymbolicLink: Bool, archive: URL, progress: Progress
    ) throws -> Process {
        let process = Process()
        let first = sources[0]
        let level = String(settings.level.rawValue)
        let filters = settings.flags.exclusionArguments
        let contentsOnly = sources.count == 1 && isDirectory && settings.flags.includes(.omitRootFolder)
        let layout = archiveSources(sources)
        var explicitEntries: [URL]?
        if settings.flags.includes(.respectGitIgnore) {
            let scratch = archive.deletingLastPathComponent().appendingPathComponent(archive.lastPathComponent + "-rules", isDirectory: true)
            try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
            explicitEntries = try GitIgnoreArchiveFilter(scratch: scratch).entries(for: layout.sources, progress: progress)
            if explicitEntries?.isEmpty == true { throw ArchiveError.emptyCompression }
        }
        if settings.format == .zip && sources.count == 1 && !isSymbolicLink && filters.isEmpty && !contentsOnly && explicitEntries == nil {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            var args = ["-c", "-k", "--sequesterRsrc", "--zlibCompressionLevel", level]
            if isDirectory { args.append("--keepParent") }
            process.arguments = args + [first.path, archive.path]
            return process
        }

        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        var args: [String]
        switch settings.format {
        case .zip:
            args = ["-cf", archive.path, "--format", "zip", "--options", "zip:compression-level=\(level)"]
        case .sevenZip:
            args = ["-cf", archive.path, "--format", "7zip", "--options",
                    "7zip:compression=lzma2,7zip:compression-level=\(level)"]
        case .tarGzip:
            args = ["-czf", archive.path, "--options", "gzip:compression-level=\(level)"]
        }
        args += filters

        if let explicitEntries {
            let root = contentsOnly ? first : layout.root
            let manifest = archive.deletingPathExtension().appendingPathExtension("sources")
            try writeArchiveManifest(explicitEntries, relativeTo: root, to: manifest)
            args += ["--no-recursion", "-s", #"|^\./||"#, "-C", root.path, "--null", "-T", manifest.path]
        } else if contentsOnly {
            args += ["-C", first.path, "."]
        } else {
            let manifest = archive.deletingPathExtension().appendingPathExtension("sources")
            try writeArchiveManifest(layout.sources, relativeTo: layout.root, to: manifest)
            args += ["-s", #"|^\./||"#, "-C", layout.root.path, "--null", "-T", manifest.path]
        }
        process.arguments = args
        return process
    }

    private static func runArchiver(
        _ process: Process, log: URL, progress: Progress, output: URL? = nil,
        onBytesWritten: @escaping @MainActor (Int64) -> Void = { _ in }
    ) throws {
        try Data().write(to: log)
        let logOutput = try FileHandle(forWritingTo: log)
        defer { try? logOutput.close() }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = logOutput
        if progress.isCancelled { throw CocoaError(.userCancelled) }
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        var lastReported: Int64 = 0
        while exited.wait(timeout: .now() + .milliseconds(150)) == .timedOut {
            if progress.isCancelled {
                if process.isRunning { process.terminate() }
                exited.wait()
                throw CocoaError(.userCancelled)
            }
            if let output,
               let size = try? fm.attributesOfItem(atPath: output.path)[.size] as? NSNumber,
               size.int64Value > lastReported {
                lastReported = size.int64Value
                let bytes = lastReported
                DispatchQueue.main.async { onBytesWritten(bytes) }
            }
        }
        if progress.isCancelled { throw CocoaError(.userCancelled) }
        guard process.terminationStatus == 0 else {
            let input = try? FileHandle(forReadingFrom: log)
            defer { try? input?.close() }
            let data = try? input?.read(upToCount: 8192)
            let message = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            throw ArchiveError.archiverFailed(message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func archiveSources(_ sources: [URL]) -> (root: URL, sources: [URL]) {
        let parents = sources.map { $0.deletingLastPathComponent().pathComponents }
        var common = parents[0]
        for parent in parents.dropFirst() {
            let sharedCount = zip(common, parent).prefix { $0.0 == $0.1 }.count
            common = Array(common.prefix(sharedCount))
        }

        let root = URL(fileURLWithPath: NSString.path(withComponents: common), isDirectory: true)
        let relativePaths = Set(sources.map { $0.pathComponents.dropFirst(common.count).joined(separator: "/") })
        let topLevelPaths = relativePaths.filter { path in
            var ancestor = path as NSString
            while !ancestor.deletingLastPathComponent.isEmpty {
                ancestor = ancestor.deletingLastPathComponent as NSString
                if relativePaths.contains(ancestor as String) { return false }
            }
            return true
        }

        return (root, topLevelPaths.sorted().map { root.appendingPathComponent($0) })
    }

    private static func writeArchiveManifest(_ sources: [URL], relativeTo root: URL, to manifest: URL) throws {
        let rootComponents = root.pathComponents
        var entries = Data()
        for url in sources {
            let components = url.pathComponents
            guard components.starts(with: rootComponents) else { throw ArchiveError.invalidSourcePath }
            let path = components.dropFirst(rootComponents.count).joined(separator: "/")
            entries.append(contentsOf: (path.isEmpty ? "." : "./" + path).utf8)
            entries.append(0)
        }
        try entries.write(to: manifest)
    }
}

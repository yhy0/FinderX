import AppKit
import Foundation

/// Latest-wins progress relay. Thousands of tiny files should not queue thousands
/// of main-thread updates. Completion still flushes the actual final event exactly once.
final class FileTransferProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: TimeInterval
    private let onProgress: @MainActor (FileTransferProgress) -> Void
    private var latest: FileTransferProgress?
    private var scheduled = false
    private var closed = false

    init(interval: TimeInterval = 0.10, onProgress: @escaping @MainActor (FileTransferProgress) -> Void) {
        self.interval = interval; self.onProgress = onProgress
    }

    func offer(_ progress: FileTransferProgress) {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        latest = progress
        let shouldSchedule = !scheduled
        scheduled = true
        lock.unlock()
        guard shouldSchedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak self] in self?.deliver() }
    }

    @MainActor private func deliver() {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        let value = latest; latest = nil; scheduled = false
        lock.unlock()
        if let value { onProgress(value) }
    }

    @MainActor func finish() {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        closed = true
        let value = latest; latest = nil; scheduled = false
        lock.unlock()
        if let value { onProgress(value) }
    }
}

enum NewFileTemplate: CaseIterable {
    case folder
    case plainText
    case markdown
    case shellScript
    case json

    var menuTitle: String {
        switch self {
        case .folder: return L("文件夹", "Folder")
        case .plainText: return L("文本文档 (.txt)", "Plain Text (.txt)")
        case .markdown: return L("Markdown 文档 (.md)", "Markdown (.md)")
        case .shellScript: return L("Shell 脚本 (.sh)", "Shell Script (.sh)")
        case .json: return L("JSON 文件 (.json)", "JSON File (.json)")
        }
    }

    var defaultBaseName: String {
        switch self {
        case .folder: return L("新建文件夹", "Untitled Folder")
        case .plainText: return L("新建文本文档", "Untitled")
        case .markdown: return L("新建文档", "Untitled")
        case .shellScript: return "script"
        case .json: return "data"
        }
    }

    var fileExtension: String? {
        switch self {
        case .folder: return nil
        case .plainText: return "txt"
        case .markdown: return "md"
        case .shellScript: return "sh"
        case .json: return "json"
        }
    }

    var defaultContent: String {
        switch self {
        case .folder: return ""
        case .plainText: return ""
        case .markdown: return "# 标题\n\n"
        case .shellScript: return "#!/usr/bin/env bash\nset -euo pipefail\n\n"
        case .json: return "{\n  \n}\n"
        }
    }

    var iconName: String {
        switch self {
        case .folder: return "folder.badge.plus"
        case .plainText: return "doc.text"
        case .markdown: return "doc.richtext"
        case .shellScript: return "terminal"
        case .json: return "curlybraces"
        }
    }
}

struct FileTransferFailure: LocalizedError {
    let report: FileTransferReport
    var completedURLs: [URL] { report.destinations }
    var isCancelled: Bool { (cause as? CocoaError)?.code == .userCancelled }
    let pendingSources: [URL]
    let failedSource: URL
    let destination: URL
    let copy: Bool
    let cause: Error

    var errorDescription: String? {
        let name = failedSource.lastPathComponent
        let details = L("处理“\(name)”时失败。", "Couldn’t transfer “\(name)”.")
        guard !completedURLs.isEmpty else {
            return "\(details)\n\(cause.localizedDescription)"
        }
        let count = completedURLs.count
        let path = destination.path
        let progress = copy
            ? L("已复制 \(count) 项到 \(path)。", "Copied \(count) item(s) to \(path).")
            : L("已移动 \(count) 项到 \(path)。", "Moved \(count) item(s) to \(path).")
        return "\(progress)\n\(details)\n\(cause.localizedDescription)"
    }
}

struct FileTransferRequest {
    let urls: [URL]
    let destination: URL
    let copy: Bool
    fileprivate var cut: (clipboard: FileClipboard, changeCount: Int)?

    init(urls: [URL], destination: URL, copy: Bool) {
        self.urls = urls
        self.destination = destination
        self.copy = copy
    }
}

enum FileOperations {
    static let fm = FileManager.default
    private static let transferQueue = DispatchQueue(label: "com.FinderX.file-transfer", qos: .userInitiated)
    @MainActor private static var transferCount = 0
    @MainActor private static var archiveCount = 0
    @MainActor private static var onTransfersFinished: (() -> Void)?

    @MainActor static var hasActiveOperations: Bool { transferCount > 0 || archiveCount > 0 }

    @MainActor static func beginArchiveOperation() {
        archiveCount += 1
    }

    @MainActor static func endArchiveOperation() {
        archiveCount = max(0, archiveCount - 1)
        if !hasActiveOperations {
            let callback = onTransfersFinished
            onTransfersFinished = nil
            callback?()
        }
    }

    static func uniqueURL(in directory: URL, baseName: String, ext: String?) -> URL {
        func makeURL(suffix: String) -> URL {
            let filename: String
            if let ext = ext, !ext.isEmpty {
                filename = "\(baseName)\(suffix).\(ext)"
            } else {
                filename = "\(baseName)\(suffix)"
            }
            return directory.appendingPathComponent(filename)
        }

        var candidate = makeURL(suffix: "")
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = makeURL(suffix: " (\(index))")
            index += 1
        }
        return candidate
    }

    @discardableResult
    static func createItem(template: NewFileTemplate, in directory: URL, customName: String? = nil) throws -> URL {
        let targetURL: URL
        if let customName {
            targetURL = directory.appendingPathComponent(try validatedName(customName))
        } else {
            targetURL = uniqueURL(in: directory, baseName: template.defaultBaseName, ext: template.fileExtension)
        }

        do {
            if template == .folder {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: false)
            } else {
                try Data(template.defaultContent.utf8).write(to: targetURL, options: .withoutOverwriting)
            }
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            let name = targetURL.lastPathComponent
            throw CocoaError(.fileWriteFileExists, userInfo: [
                NSURLErrorKey: targetURL,
                NSLocalizedDescriptionKey: L("“\(name)”已存在，请换个名称。", "“\(name)” already exists. Choose a different name.")
            ])
        }
        if template == .shellScript {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: targetURL.path)
        }
        notifyChange(in: directory)
        return targetURL
    }

    static func validatedName(_ name: String, trim: Bool = true) throws -> String {
        let trimmed = trim ? name.trimmingCharacters(in: .whitespacesAndNewlines) : name
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains("\0") else {
            throw NSError(domain: "FinderX", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("请输入单个文件名。", "Enter a single file name.")
            ])
        }
        return trimmed
    }

    static func rename(url: URL, to newName: String) throws -> URL {
        let destination = url.deletingLastPathComponent().appendingPathComponent(try validatedName(newName))
        if destination.path.utf8.elementsEqual(url.path.utf8) { return url }
        let change = FileChange(original: destination, current: url, identity: try FileIdentity(url))
        _ = try BatchRenamePlan.relocate([change])
        return destination
    }

    @MainActor
    static func pasteRequest(into destination: URL, clipboard: FileClipboard, forceMove: Bool = false) -> FileTransferRequest? {
        guard let payload = clipboard.pasteboardPayload() else { return nil }
        let shouldCopy = forceMove ? false : (payload.mode == .copy)
        var request = FileTransferRequest(urls: payload.urls, destination: destination, copy: shouldCopy)
        if payload.mode == .cut {
            request.cut = (clipboard, payload.changeCount)
        }
        return request
    }

    static func createAliases(for urls: [URL], in directory: URL? = nil) throws -> [URL] {
        var created: [URL] = []
        var affectedDirs: Set<URL> = []
        for url in urls {
            let source = url.standardizedFileURL
            let dir = (directory ?? source.deletingLastPathComponent()).standardizedFileURL
            let ext = source.pathExtension
            let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
            let suffix = L(" 替身", " alias")
            let baseName = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let destination = uniqueURL(for: dir.appendingPathComponent(baseName))
            let bookmark = try source.bookmarkData(
                options: .suitableForBookmarkFile,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            try URL.writeBookmarkData(bookmark, to: destination)
            created.append(destination)
            affectedDirs.insert(dir)
        }
        affectedDirs.forEach { notifyChange(in: $0) }
        return created
    }

    static func createSymbolicLinks(for urls: [URL], in directory: URL? = nil) throws -> [URL] {
        var created: [URL] = []
        var affectedDirs: Set<URL> = []
        for url in urls {
            let source = url.standardizedFileURL
            let dir = (directory ?? source.deletingLastPathComponent()).standardizedFileURL
            let ext = source.pathExtension
            let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
            let suffix = L(" 软链接", " symlink")
            let baseName = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let destination = uniqueURL(for: dir.appendingPathComponent(baseName))
            try fm.createSymbolicLink(at: destination, withDestinationURL: source)
            created.append(destination)
            affectedDirs.insert(dir)
        }
        affectedDirs.forEach { notifyChange(in: $0) }
        return created
    }

    private static let pastedImageDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return df
    }()

    /// Pastes raw image data (e.g. screenshot or copied image) from NSPasteboard directly into a folder as a PNG file.
    @MainActor
    static func pasteImageFromClipboard(into directory: URL, clipboard: FileClipboard) throws -> URL? {
        guard let pngData = clipboard.pasteboardImageData() else { return nil }
        let stamp = pastedImageDateFormatter.string(from: Date())
        let baseName = L("剪贴板图片 \(stamp)", "Pasted Image \(stamp)")
        let initialURL = directory.appendingPathComponent("\(baseName).png")
        let destination = uniqueURL(for: initialURL)
        try pngData.write(to: destination, options: .atomic)
        notifyChange(in: directory)
        return destination
    }

    private static func uniqueURL(for url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for idx in 2...999 {
            let candidate = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(idx)" : "\(stem) \(idx).\(ext)")
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return dir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).\(ext)")
    }

    @MainActor
    @discardableResult
    static func runTransfer(
        _ request: FileTransferRequest,
        control: FileOperationCancellation = FileOperationCancellation(),
        resolveConflict: @escaping (FileConflict) -> FileConflictChoice = { _ in .keepBoth },
        onProgress: @escaping @MainActor (FileTransferProgress) -> Void,
        completion: @escaping @MainActor (Result<FileTransferReport, Error>) -> Void
    ) -> Bool {
        let cut = request.cut
        if let cut, !cut.clipboard.beginCutTransfer(changeCount: cut.changeCount) { return false }
        let relay = FileTransferProgressRelay(onProgress: onProgress)
        performMutation({
            try FileTransfer.perform(request, control: control, resolveConflict: resolveConflict) { progress in
                relay.offer(progress)
            }
        }, completion: { result in
            relay.finish()
            if let cut {
                let remaining: [URL]
                switch result {
                case .success(let report): remaining = report.skipped
                case .failure(let error): remaining = (error as? FileTransferFailure)?.pendingSources ?? request.urls
                }
                cut.clipboard.finishCutTransfer(changeCount: cut.changeCount, keeping: remaining)
            }
            completion(result)
        })
        return true
    }

    @MainActor
    static func performMutation<Value>(
        _ action: @escaping () throws -> Value,
        completion: @escaping @MainActor (Result<Value, Error>) -> Void
    ) {
        transferCount += 1
        transferQueue.async {
            let result = Result(catching: action)
            DispatchQueue.main.async {
                completion(result)
                transferCount = max(0, transferCount - 1)
                if !hasActiveOperations {
                    let callback = onTransfersFinished
                    onTransfersFinished = nil
                    callback?()
                }
            }
        }
    }

    @MainActor
    static func waitForTransfers(_ completion: @escaping () -> Void) -> Bool {
        guard hasActiveOperations else { return false }
        onTransfersFinished = completion
        return true
    }

    static func transfer(
        urls: [URL], to destinationDirectory: URL, copy: Bool, onProgress: ((Int) -> Void)? = nil
    ) throws -> [URL] {
        try FileTransfer.perform(FileTransferRequest(urls: urls, destination: destinationDirectory, copy: copy),
                                 control: FileOperationCancellation(), resolveConflict: { _ in .keepBoth }) {
            onProgress?($0.processed)
        }.destinations
    }

    static func moveToTrash(urls: [URL]) throws {
        _ = try moveToTrashWithChanges(urls: urls)
    }

    @discardableResult
    static func moveToTrashWithChanges(urls: [URL]) throws -> [FileChange] {
        var affectedDirs: Set<URL> = []
        var changes: [FileChange] = []
        for url in urls {
            let original = url.standardizedFileURL
            affectedDirs.insert(original.deletingLastPathComponent())
            var resulting: NSURL?
            try fm.trashItem(at: original, resultingItemURL: &resulting)
            if let trashed = (resulting as URL?)?.standardizedFileURL,
               let identity = try? FileIdentity(trashed) {
                changes.append(FileChange(original: original, current: trashed, identity: identity))
            }
        }
        affectedDirs.forEach { notifyChange(in: $0) }
        return changes
    }

    static func deletePermanently(urls: [URL]) throws {
        var affectedDirs: Set<URL> = []
        for url in urls {
            affectedDirs.insert(url.deletingLastPathComponent())
            try fm.removeItem(at: url)
        }
        affectedDirs.forEach { notifyChange(in: $0) }
    }

    static func copyPathsToPasteboard(_ urls: [URL], namesOnly: Bool = false) {
        let text = urls.map { namesOnly ? $0.lastPathComponent : $0.path }.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func openInTerminal(directory: URL) {
        let configuredPath = AppSettings.shared.terminalAppPath
        let fallbackPath = "/System/Applications/Utilities/Terminal.app"
        let appPath = FileManager.default.fileExists(atPath: configuredPath) ? configuredPath : fallbackPath
        let appURL = URL(fileURLWithPath: appPath)
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([directory], withApplicationAt: appURL, configuration: config, completionHandler: nil)
    }

    static func openInEditor(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let configuredPath = AppSettings.shared.editorAppPath
        let fallbackPath = "/System/Applications/TextEdit.app"
        let appPath = FileManager.default.fileExists(atPath: configuredPath) ? configuredPath : fallbackPath
        let appURL = URL(fileURLWithPath: appPath)
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config, completionHandler: nil)
    }

    static func availableDiskSpaceString(for url: URL) -> String {
        VolumeCapacityInfo.read(for: url)?.shortFreeText ?? ""
    }

    static func notifyChange(in directory: URL) {
        FolderSizeCalculator.shared.invalidate(containing: directory)
        NotificationCenter.default.post(name: .directoryContentsDidChange, object: directory.standardizedFileURL)
    }
}

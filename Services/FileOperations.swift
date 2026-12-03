import AppKit
import Foundation

enum NewFileTemplate: CaseIterable {
    case folder
    case plainText
    case markdown
    case shellScript
    case json

    var menuTitle: String {
        switch self {
        case .folder: return "文件夹"
        case .plainText: return "文本文档 (.txt)"
        case .markdown: return "Markdown 文档 (.md)"
        case .shellScript: return "Shell 脚本 (.sh)"
        case .json: return "JSON 文件 (.json)"
        }
    }

    var defaultBaseName: String {
        switch self {
        case .folder: return "新建文件夹"
        case .plainText: return "新建文本文档"
        case .markdown: return "新建文档"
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
    let completedURLs: [URL]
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
    @MainActor private static var onTransfersFinished: (() -> Void)?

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

    private static func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains("\0") else {
            throw NSError(domain: "FinderX", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("请输入单个文件名。", "Enter a single file name.")
            ])
        }
        return trimmed
    }

    static func rename(url: URL, to newName: String) throws -> URL {
        let destination = url.deletingLastPathComponent().appendingPathComponent(try validatedName(newName))
        if destination.standardizedFileURL.path == url.standardizedFileURL.path {
            return url
        }
        try fm.moveItem(at: url, to: destination)
        notifyChange(in: url.deletingLastPathComponent())
        return destination
    }

    @MainActor
    static func pasteRequest(into destination: URL, clipboard: FileClipboard) -> FileTransferRequest? {
        guard let payload = clipboard.pasteboardPayload() else { return nil }
        var request = FileTransferRequest(urls: payload.urls, destination: destination, copy: payload.mode == .copy)
        if payload.mode == .cut {
            request.cut = (clipboard, payload.changeCount)
        }
        return request
    }

    @MainActor
    @discardableResult
    static func runTransfer(
        _ request: FileTransferRequest,
        onProgress: @escaping @MainActor (Int) -> Void,
        completion: @escaping @MainActor (Result<[URL], Error>) -> Void
    ) -> Bool {
        let cut = request.cut
        if let cut, !cut.clipboard.beginCutTransfer(changeCount: cut.changeCount) { return false }
        let (urls, destination, copy) = (request.urls, request.destination, request.copy)
        transferCount += 1
        transferQueue.async {
            DispatchQueue.main.async { onProgress(0) }
            var lastUpdate = ProcessInfo.processInfo.systemUptime
            let result = Result {
                try transfer(urls: urls, to: destination, copy: copy) { processed in
                    let now = ProcessInfo.processInfo.systemUptime
                    guard now - lastUpdate >= 0.1 else { return }
                    lastUpdate = now
                    DispatchQueue.main.async { onProgress(processed) }
                }
            }
            DispatchQueue.main.async {
                if let cut {
                    let remaining: [URL]
                    switch result {
                    case .success: remaining = []
                    case .failure(let error): remaining = (error as? FileTransferFailure)?.pendingSources ?? urls
                    }
                    cut.clipboard.finishCutTransfer(changeCount: cut.changeCount, keeping: remaining)
                }
                completion(result)
                transferCount -= 1
                if transferCount == 0 {
                    let callback = onTransfersFinished
                    onTransfersFinished = nil
                    callback?()
                }
            }
        }
        return true
    }

    @MainActor
    static func waitForTransfers(_ completion: @escaping () -> Void) -> Bool {
        guard transferCount > 0 else { return false }
        onTransfersFinished = completion
        return true
    }

    static func transfer(
        urls: [URL], to destinationDirectory: URL, copy: Bool, onProgress: ((Int) -> Void)? = nil
    ) throws -> [URL] {
        let stdDestDir = destinationDirectory.standardizedFileURL
        var affectedDirectories: Set<URL> = [stdDestDir]
        var completed: [(source: URL, destination: URL)] = []
        defer { affectedDirectories.forEach { notifyChange(in: $0) } }

        for (index, source) in urls.enumerated() {
            defer { onProgress?(index + 1) }
            let stdSource = source.standardizedFileURL
            let sourceDirectory = stdSource.deletingLastPathComponent()
            if stdDestDir.path == stdSource.path || stdDestDir.path.hasPrefix(stdSource.path + "/") {
                continue
            }
            if !copy && sourceDirectory.path == stdDestDir.path {
                continue
            }

            let rawDest = destinationDirectory.appendingPathComponent(source.lastPathComponent)
            let destURL: URL
            if fm.fileExists(atPath: rawDest.path) {
                let ext = source.pathExtension
                let base = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
                destURL = uniqueURL(in: destinationDirectory, baseName: base, ext: ext.isEmpty ? nil : ext)
            } else {
                destURL = rawDest
            }

            do {
                if copy {
                    try fm.copyItem(at: source, to: destURL)
                } else {
                    affectedDirectories.insert(sourceDirectory)
                    try fm.moveItem(at: source, to: destURL)
                }
                completed.append((stdSource, destURL))
            } catch {
                let completedSources = Set(completed.map(\.source))
                throw FileTransferFailure(
                    completedURLs: completed.map(\.destination),
                    pendingSources: urls.filter { !completedSources.contains($0.standardizedFileURL) },
                    failedSource: source, destination: destinationDirectory, copy: copy, cause: error
                )
            }
        }

        return completed.map(\.destination)
    }

    static func moveToTrash(urls: [URL]) throws {
        var affectedDirs: Set<URL> = []
        for url in urls {
            affectedDirs.insert(url.deletingLastPathComponent())
            try fm.trashItem(at: url, resultingItemURL: nil)
        }
        affectedDirs.forEach { notifyChange(in: $0) }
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
        do {
            let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
            if let important = values.volumeAvailableCapacityForImportantUsage {
                return ByteCountFormatter.string(fromByteCount: important, countStyle: .file) + " 可用"
            } else if let cap = values.volumeAvailableCapacity {
                return ByteCountFormatter.string(fromByteCount: Int64(cap), countStyle: .file) + " 可用"
            }
        } catch {}
        return ""
    }

    static func notifyChange(in directory: URL) {
        FolderSizeCalculator.shared.invalidate(containing: directory)
        NotificationCenter.default.post(name: .directoryContentsDidChange, object: directory.standardizedFileURL)
    }
}

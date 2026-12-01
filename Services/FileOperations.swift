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

enum FileOperations {
    static let fm = FileManager.default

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
        if let customName = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !customName.isEmpty {
            targetURL = directory.appendingPathComponent(customName)
        } else {
            targetURL = uniqueURL(in: directory, baseName: template.defaultBaseName, ext: template.fileExtension)
        }

        if template == .folder {
            try fm.createDirectory(at: targetURL, withIntermediateDirectories: false, attributes: nil)
        } else {
            let data = template.defaultContent.data(using: .utf8) ?? Data()
            let created = fm.createFile(atPath: targetURL.path, contents: data, attributes: nil)
            if !created {
                throw NSError(domain: "FinderX", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建文件：\(targetURL.lastPathComponent)"])
            }
            if template == .shellScript {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: targetURL.path)
            }
        }
        notifyChange(in: directory)
        return targetURL
    }

    static func rename(url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw NSError(domain: "FinderX", code: 2, userInfo: [NSLocalizedDescriptionKey: "无效的文件名"])
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        if destination.standardizedFileURL == url.standardizedFileURL {
            return url
        }
        try fm.moveItem(at: url, to: destination)
        notifyChange(in: url.deletingLastPathComponent())
        return destination
    }

    static func paste(into destinationDirectory: URL) throws -> [URL] {
        guard let payload = FileClipboard.shared.pasteboardPayload() else { return [] }
        var createdURLs: [URL] = []

        for source in payload.urls {
            let stdSource = source.standardizedFileURL
            let stdDestDir = destinationDirectory.standardizedFileURL

            if stdDestDir.path == stdSource.path || stdDestDir.path.hasPrefix(stdSource.path + "/") {
                continue
            }

            let isSameDir = stdSource.deletingLastPathComponent().standardizedFileURL == stdDestDir
            if payload.mode == .cut && isSameDir {
                continue
            }

            let destURL: URL
            let rawDest = destinationDirectory.appendingPathComponent(source.lastPathComponent)
            if fm.fileExists(atPath: rawDest.path) {
                let ext = source.pathExtension
                let base = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
                destURL = uniqueURL(in: destinationDirectory, baseName: base, ext: ext.isEmpty ? nil : ext)
            } else {
                destURL = rawDest
            }

            switch payload.mode {
            case .copy:
                try fm.copyItem(at: source, to: destURL)
            case .cut:
                try fm.moveItem(at: source, to: destURL)
                notifyChange(in: source.deletingLastPathComponent())
            }
            createdURLs.append(destURL)
        }

        if payload.mode == .cut {
            FileClipboard.shared.clearCutState()
        }
        notifyChange(in: destinationDirectory)
        return createdURLs
    }

    static func transfer(urls: [URL], to destinationDirectory: URL, copy: Bool) throws -> [URL] {
        var result: [URL] = []
        let stdDestDir = destinationDirectory.standardizedFileURL

        for source in urls {
            let stdSource = source.standardizedFileURL
            if stdDestDir.path == stdSource.path || stdDestDir.path.hasPrefix(stdSource.path + "/") {
                continue
            }
            if !copy && stdSource.deletingLastPathComponent().standardizedFileURL == stdDestDir {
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

            if copy {
                try fm.copyItem(at: source, to: destURL)
            } else {
                try fm.moveItem(at: source, to: destURL)
                notifyChange(in: source.deletingLastPathComponent())
            }
            result.append(destURL)
        }

        notifyChange(in: destinationDirectory)
        return result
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

    static func compressToZip(urls: [URL], in directory: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        guard !urls.isEmpty else { return }
        let baseName = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "归档"
        let zipURL = uniqueURL(in: directory, baseName: baseName, ext: "zip")

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                if urls.count == 1 {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, zipURL.path]
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus != 0 {
                        throw NSError(domain: "FinderX", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "压缩失败"])
                    }
                } else {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                    process.currentDirectoryURL = directory
                    process.arguments = ["-r", "-q", zipURL.path] + urls.map { $0.lastPathComponent }
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus != 0 {
                        throw NSError(domain: "FinderX", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "压缩失败"])
                    }
                }
                DispatchQueue.main.async {
                    notifyChange(in: directory)
                    completion(.success(zipURL))
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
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
        NotificationCenter.default.post(name: .directoryContentsDidChange, object: directory.standardizedFileURL)
    }
}

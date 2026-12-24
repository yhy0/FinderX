import AppKit
import Darwin
import Foundation

/// Safely toggles native macOS Finder desktop icons (`CreateDesktop`) with automatic restoration support.
@MainActor
enum NativeDesktopIconsController {
    private static var lastAppliedHidden: Bool?

    static func sync(shouldHide: Bool) {
        if lastAppliedHidden == shouldHide { return }
        // Avoid restarting Finder on startup if the user has never turned hiding on
        if lastAppliedHidden == nil && !shouldHide {
            lastAppliedHidden = false
            return
        }
        lastAppliedHidden = shouldHide
        let flag = shouldHide ? "false" : "true"
        DispatchQueue.global(qos: .utility).async {
            let writeProc = Process()
            writeProc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            writeProc.arguments = ["write", "com.apple.finder", "CreateDesktop", "-bool", flag]
            try? writeProc.run()
            writeProc.waitUntilExit()

            let killProc = Process()
            killProc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            killProc.arguments = ["Finder"]
            try? killProc.run()
            killProc.waitUntilExit()
        }
    }

    static func restoreIfHiddenSync() {
        guard lastAppliedHidden == true else { return }
        lastAppliedHidden = false
        let writeProc = Process()
        writeProc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        writeProc.arguments = ["write", "com.apple.finder", "CreateDesktop", "-bool", "true"]
        try? writeProc.run()
        writeProc.waitUntilExit()

        let killProc = Process()
        killProc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killProc.arguments = ["Finder"]
        try? killProc.run()
        killProc.waitUntilExit()
    }
}

/// Organizes loose files in a directory (e.g. Desktop) into category subfolders with full undo support.
enum DesktopOrganizer {
    enum Category: String, CaseIterable {
        case images
        case documents
        case media
        case archives
        case code
        case others

        var folderName: String {
            switch self {
            case .images: return L("图片", "Images")
            case .documents: return L("文稿", "Documents")
            case .media: return L("音视频", "Media")
            case .archives: return L("压缩包", "Archives")
            case .code: return L("代码与数据", "Code & Data")
            case .others: return L("其他文件", "Other Files")
            }
        }

        static func classify(url: URL) -> Category {
            switch FileTypeCategory.classify(url: url) {
            case .images: return .images
            case .documents: return .documents
            case .video, .audio: return .media
            case .archives: return .archives
            case .code: return .code
            case .others: return .others
            }
        }
    }

    struct Result {
        let changes: [FileChange]
        let createdFolders: Set<URL>
        let failedCount: Int
        let failures: [String]
    }

    /// Uses the existing serial mutation worker. Recording undo does not depend on the
    /// widget still being alive when the worker completes, including partial success.
    @MainActor
    static func organizeByCategory(in directory: URL, completion: @escaping (Swift.Result<Result, Error>) -> Void) {
        let target = directory.standardizedFileURL
        FileOperations.performMutation({ try executePlan(in: target) }, completion: { result in
            if case .success(let report) = result {
                FileUndoHistory.shared.record(.move, changes: report.changes)
                if !report.changes.isEmpty || !report.createdFolders.isEmpty { FileOperations.notifyChange(in: target) }
                for folder in report.createdFolders.union(report.changes.map { $0.current.deletingLastPathComponent() }) {
                    FileOperations.notifyChange(in: folder)
                }
            }
            completion(result)
        })
    }

    /// Never replace a destination or follow a category symlink. Identity is obtained
    /// before an exclusive same-volume rename so every success is undoable.
    static func executePlan(in directory: URL) throws -> Result {
        let fm = FileManager.default
        let root = directory.standardizedFileURL
        let rawItems = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey], options: [.skipsHiddenFiles])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var changes: [FileChange] = []
        var created: Set<URL> = []
        var failedCount = 0
        var failures: [String] = []
        for item in rawItems {
            do {
                let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey])
                guard values.isHidden != true, values.isDirectory != true,
                      values.isPackage != true, values.isSymbolicLink != true else { continue }
                let original = try fileStatus(at: item)
                guard original.st_mode & S_IFMT == S_IFREG else { continue }
                let folder = root.appendingPathComponent(Category.classify(url: item).folderName, isDirectory: true)
                if !fm.fileExists(atPath: folder.path) {
                    do {
                        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                        created.insert(folder)
                    } catch {
                        if !fm.fileExists(atPath: folder.path) { throw error }
                    }
                }
                guard try fileStatus(at: folder).st_mode & S_IFMT == S_IFDIR else {
                    throw CocoaError(.fileWriteFileExists, userInfo: [NSURLErrorKey: folder])
                }
                let identity = FileIdentity(original)
                let base = item.deletingPathExtension().lastPathComponent
                let ext = item.pathExtension
                var suffix = 0
                while true {
                    let stem = base + (suffix == 0 ? "" : " (\(suffix + 1))")
                    let destination = folder.appendingPathComponent(stem + (ext.isEmpty ? "" : "." + ext))
                    guard try FileIdentity(item) == identity else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: item]) }
                    do {
                        try renameExclusive(item, to: destination)
                        // The inode is the same because this is an atomic rename, not a copy/delete.
                        changes.append(FileChange(original: item, current: destination, identity: identity))
                        break
                    } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
                        suffix += 1
                        continue
                    }
                }
            } catch {
                failedCount += 1
                if failures.count < 8 { failures.append("\(item.lastPathComponent): \(error.localizedDescription)") }
            }
        }
        return Result(changes: changes, createdFolders: created, failedCount: failedCount, failures: failures)
    }
}

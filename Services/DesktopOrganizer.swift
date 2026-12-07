import AppKit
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
            let ext = url.pathExtension.lowercased()
            if ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "svg", "tiff", "tif", "bmp", "ico", "psd", "raw", "dng", "avif"].contains(ext) {
                return .images
            }
            if ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "markdown", "rtf", "rtfd", "csv", "pages", "numbers", "key", "epub"].contains(ext) {
                return .documents
            }
            if ["mp4", "mov", "m4v", "mkv", "avi", "webm", "mp3", "m4a", "wav", "flac", "aac", "ogg", "aiff"].contains(ext) {
                return .media
            }
            if ["zip", "tar", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "dmg", "pkg", "iso"].contains(ext) {
                return .archives
            }
            if ["swift", "py", "js", "jsx", "ts", "tsx", "go", "rs", "c", "cpp", "cc", "h", "hpp", "java", "kt", "rb", "php", "sh", "zsh", "json", "yaml", "yml", "toml", "xml", "sql", "html", "css", "scss"].contains(ext) {
                return .code
            }
            return .others
        }
    }

    @MainActor
    static func organizeByCategory(in directory: URL) throws -> Int {
        let fm = FileManager.default
        let stdDir = directory.standardizedFileURL
        let rawItems = try fm.contentsOfDirectory(
            at: stdDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey],
            options: [.skipsHiddenFiles]
        )

        var changes: [FileChange] = []
        var createdFolders: Set<URL> = []

        for itemURL in rawItems {
            let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey])
            if values?.isHidden == true { continue }
            if values?.isSymbolicLink == true { continue }
            // Skip all folders and .app bundles — only organize loose regular files
            if values?.isDirectory == true || values?.isPackage == true { continue }

            let category = Category.classify(url: itemURL)
            let targetFolder = stdDir.appendingPathComponent(category.folderName, isDirectory: true)
            if !fm.fileExists(atPath: targetFolder.path) {
                try fm.createDirectory(at: targetFolder, withIntermediateDirectories: true)
                createdFolders.insert(targetFolder)
            }

            let baseName = itemURL.deletingPathExtension().lastPathComponent
            let ext = itemURL.pathExtension.isEmpty ? nil : itemURL.pathExtension
            let destURL = FileOperations.uniqueURL(in: targetFolder, baseName: baseName, ext: ext)

            try fm.moveItem(at: itemURL, to: destURL)
            if let identity = try? FileIdentity(destURL) {
                changes.append(FileChange(original: itemURL, current: destURL, identity: identity))
            }
        }

        if !changes.isEmpty {
            FileUndoHistory.shared.record(.move, changes: changes)
            FileOperations.notifyChange(in: stdDir)
            for folder in createdFolders {
                FileOperations.notifyChange(in: folder)
            }
        }
        return changes.count
    }
}

import Foundation

/// Single source of truth for file extension classification across Desktop Organizer,
/// Space Treemap coloring, and Workspace Inspector media metadata loading.
enum FileTypeCategory: String, CaseIterable {
    case images
    case video
    case audio
    case documents
    case archives
    case code
    case others

    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "svg",
        "tiff", "tif", "bmp", "ico", "icns", "psd", "raw", "dng", "avif"
    ]

    static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts"
    ]

    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "ogg", "opus"
    ]

    static let avExtensions: Set<String> = videoExtensions.union(audioExtensions)

    static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "txt", "md", "markdown", "rtf", "rtfd", "csv",
        "pages", "numbers", "key", "epub"
    ]

    static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "dmg", "pkg", "iso"
    ]

    static let codeExtensions: Set<String> = [
        "swift", "py", "js", "jsx", "ts", "tsx", "go", "rs",
        "c", "cpp", "cc", "h", "hpp", "java", "kt", "rb", "php",
        "sh", "zsh", "json", "yaml", "yml", "toml", "xml", "sql",
        "html", "css", "scss"
    ]

    static func classify(extension ext: String) -> FileTypeCategory {
        let lower = ext.lowercased()
        if imageExtensions.contains(lower) { return .images }
        if videoExtensions.contains(lower) { return .video }
        if audioExtensions.contains(lower) { return .audio }
        if documentExtensions.contains(lower) { return .documents }
        if archiveExtensions.contains(lower) { return .archives }
        if codeExtensions.contains(lower) { return .code }
        return .others
    }

    static func classify(url: URL) -> FileTypeCategory {
        classify(extension: url.pathExtension)
    }
}

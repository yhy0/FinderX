import Foundation

enum ArchiveAction {
    case compress
    case extract

    var title: String {
        switch self {
        case .compress: return L("压缩", "Compress")
        case .extract: return L("解压", "Extract")
        }
    }

    var flags: [ArchiveFlag] {
        let filters: [ArchiveFlag] = [.skipTemporary, .skipRepositories, .skipHidden]
        switch self {
        case .compress:
            return filters + [.respectGitIgnore, .separateItems, .omitRootFolder, .omitOriginalExtension, .selectResult, .trashSource]
        case .extract:
            return filters + [.openResult, .closeOnSuccess, .trashSource]
        }
    }
}

enum ArchiveFormat: String, CaseIterable, Codable {
    case zip
    case sevenZip = "7z"
    case tarGzip = "tar.gz"

    var title: String { self == .sevenZip ? "7z" : rawValue.uppercased() }

    private static let readableExtensions = ["tar.bz2", "tar.gz", "tar.xz", "tgz", "tbz2", "txz", "tar", "zip", "7z"]

    static func fileExtension(for url: URL) -> String? {
        let name = url.lastPathComponent.lowercased()
        return readableExtensions.first { name.hasSuffix("." + $0) }
    }

    static func extractedFolderName(for url: URL) -> String {
        guard let ext = fileExtension(for: url) else { return url.lastPathComponent }
        let name = String(url.lastPathComponent.dropLast(ext.count + 1))
        if name.isEmpty || name == "." || name == ".." {
            return L("解压文件", "Extracted Files")
        }
        return name
    }
}

enum ArchiveCompressionLevel: Int, CaseIterable, Codable {
    case fast = 1
    case balanced = 6
    case smallest = 9

    var title: String {
        switch self {
        case .fast: return L("更快", "Faster")
        case .balanced: return L("均衡", "Balanced")
        case .smallest: return L("更小", "Smaller")
        }
    }
}

enum ArchiveFlag: Int {
    case skipTemporary
    case skipRepositories
    case skipHidden
    case separateItems
    case omitRootFolder
    case omitOriginalExtension
    case selectResult
    case openResult
    case closeOnSuccess
    case trashSource
    case showQuickCompress
    case respectGitIgnore
    case previewOnOpen

    var title: String {
        switch self {
        case .skipTemporary: return L("忽略 .DS_Store 等系统文件", "Ignore .DS_Store and other system files")
        case .skipRepositories: return L("忽略 .git 和 .svn 文件夹", "Ignore .git and .svn folders")
        case .skipHidden: return L("忽略以点开头的隐藏项目", "Ignore hidden items beginning with a dot")
        case .separateItems: return L("为每个所选项目单独创建压缩包", "Create a separate archive for each selected item")
        case .omitRootFolder: return L("压缩单个文件夹时仅归档文件夹内容", "Archive only the contents of a single folder")
        case .omitOriginalExtension: return L("命名单文件归档时省略源扩展名", "Omit the original extension from single-file archive names")
        case .selectResult: return L("完成后在当前分区选中结果", "Select results in the current pane")
        case .openResult: return L("完成后打开解压文件夹", "Open the extracted folder when finished")
        case .closeOnSuccess: return L("完成后自动关闭窗口", "Close the sheet when finished")
        case .trashSource: return L("完成后将源项目移到废纸篓", "Move the original items to Trash when finished")
        case .respectGitIgnore: return L("按 .gitignore 规则排除项目", "Exclude items according to .gitignore")
        case .showQuickCompress: return L("在右键菜单显示「快速压缩」", "Show Quick Compress in the contextual menu")
        case .previewOnOpen: return L("双击或打开压缩包时免解压预览内容", "Preview archive contents on open instead of extracting")
        }
    }
}

struct ArchiveFlags: OptionSet, Codable {
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }

    init(_ flag: ArchiveFlag) { rawValue = 1 << flag.rawValue }
    func includes(_ flag: ArchiveFlag) -> Bool { contains(Self(flag)) }
    mutating func set(_ flag: ArchiveFlag, enabled: Bool) {
        if enabled { insert(Self(flag)) } else { remove(Self(flag)) }
    }

    var exclusionArguments: [String] {
        var patterns: [String] = []
        if includes(.skipTemporary) { patterns += [".DS_Store", "._*", "__MACOSX", ".TemporaryItems"] }
        if includes(.skipRepositories) { patterns += [".git", ".svn"] }
        if includes(.skipHidden) { patterns.append(".?*") }
        return patterns.flatMap { ["--exclude", $0] }
    }
}

struct ArchiveSettings: Codable {
    var format: ArchiveFormat = .zip
    var level: ArchiveCompressionLevel = .balanced
    var flags: ArchiveFlags
    var flagsVersion: Int? = 2

    static func defaults(for action: ArchiveAction) -> Self {
        switch action {
        case .compress:
            return Self(flags: [ArchiveFlags(.omitOriginalExtension), ArchiveFlags(.selectResult), ArchiveFlags(.respectGitIgnore)])
        case .extract:
            return Self(flags: [ArchiveFlags(.skipTemporary), ArchiveFlags(.closeOnSuccess), ArchiveFlags(.previewOnOpen)])
        }
    }

    private static func key(for action: ArchiveAction) -> String {
        action == .compress ? AppStorageKeys.archiveCompression : AppStorageKeys.archiveExtraction
    }

    static func load(_ action: ArchiveAction) -> Self {
        guard let data = AppStorage.defaults.data(forKey: key(for: action)),
              var settings = try? PropertyListDecoder().decode(Self.self, from: data) else {
            return defaults(for: action)
        }
        let version = settings.flagsVersion ?? 0
        if version < 1 {
            if action == .compress { settings.flags.insert(ArchiveFlags(.respectGitIgnore)) }
        }
        if version < 2 {
            if action == .extract { settings.flags.insert(ArchiveFlags(.previewOnOpen)) }
            settings.flagsVersion = 2
        }
        return settings
    }

    func save(for action: ArchiveAction) {
        guard let data = try? PropertyListEncoder().encode(self) else { return }
        AppStorage.defaults.set(data, forKey: Self.key(for: action))
    }
}

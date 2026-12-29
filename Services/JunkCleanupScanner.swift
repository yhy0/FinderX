import AppKit
import Darwin
import Foundation

// MARK: - Mole-Inspired Junk Cleanup Models

enum JunkCategory: String, CaseIterable, Hashable, Sendable {
    case appCaches
    case browserCaches
    case systemLogs
    case developerCaches
    case projectArtifacts
    case aiToolCaches
    case largeCaches
    case trashAndInstallers

    var title: String {
        switch self {
        case .appCaches: return L("应用与用户缓存", "App & User Caches")
        case .browserCaches: return L("浏览器缓存", "Browser Caches")
        case .systemLogs: return L("系统与应用日志", "System & App Logs")
        case .developerCaches: return L("开发者工具缓存", "Developer Caches")
        case .projectArtifacts: return L("项目构建产物", "Project Build Artifacts")
        case .aiToolCaches: return L("AI 工具缓存", "AI Tool Caches")
        case .largeCaches: return L("大体积数据与缓存", "Large Data & Caches")
        case .trashAndInstallers: return L("废纸篓与旧安装包", "Trash & Old Installers")
        }
    }

    var subtitle: String {
        switch self {
        case .appCaches:
            return L("用户与沙盒缓存、App Support 缓存叶、QuickLook 与 Handoff（运行中的应用须退出后清理）", "User, sandbox & App Support cache leaves, QuickLook & Handoff (quit running apps before cleaning)")
        case .browserCaches:
            return L("仅清理浏览器缓存目录与旧版本框架，绝不触碰书签、密码与 Cookie", "Cache folders & old versions only; bookmarks, passwords, and cookies stay untouched")
        case .systemLogs:
            return L("应用运行日志、Group Containers 日志与诊断崩溃报告", "Application logs, Group Container logs, and diagnostic crash reports")
        case .developerCaches:
            return L("Xcode、Homebrew、Node/Python/Rust/Go/Ruby/PHP/Docker/Gradle 等构建与包缓存", "Xcode, Homebrew, Node/Python/Rust/Go/Ruby/PHP/Docker/Gradle caches")
        case .projectArtifacts:
            return L("扫描各代码仓库的 node_modules、target、build、dist、.venv 等构建产物（默认不勾选，请按需挑选）", "Scans code repositories for node_modules, target, build, dist, .venv, and build artifacts (unchecked by default)")
        case .aiToolCaches:
            return L("Claude Code / Codex / Cursor / Gemini 等客户端缓存、旧 CLI 版本、日志与 Gemini 任务备份快照（严格保护记忆、技能与配置）", "Claude Code, Codex, Cursor & Gemini client caches, old CLI versions, logs, and Gemini task backup snapshots (memories, skills, and configs protected)")
        case .largeCaches:
            return L("模型按项勾选；模拟器、虚拟机、SDK 与设备备份只展示占用或由所属工具管理", "Select individual models; simulators, VMs, SDKs and device backups are allocation-only or owner-managed")
        case .trashAndInstallers:
            return L("废纸篓内容与下载/桌面目录中超过设定天数的 DMG/PKG 安装包", "Trash contents and old DMG/PKG installers in Downloads & Desktop")
        }
    }

    var symbolName: String {
        switch self {
        case .appCaches: return "internaldrive"
        case .browserCaches: return "globe"
        case .systemLogs: return "doc.text.magnifyingglass"
        case .developerCaches: return "hammer"
        case .projectArtifacts: return "shippingbox"
        case .aiToolCaches: return "sparkles"
        case .largeCaches: return "externaldrive.badge.timemachine"
        case .trashAndInstallers: return "trash"
        }
    }
}

enum JunkSafetyLevel: Equatable, Sendable {
    case safe
    case review

    var badgeText: String {
        switch self {
        case .safe: return L("安全可清", "Safe")
        case .review: return L("需确认", "Review")
        }
    }
}

enum JunkItemTagStyle: Equatable, Hashable, Sendable {
    case llm
    case vlm
    case embedding
    case diffusion
    case audio
    case dataset
    case modelOther
    case simulator
    case active
    case idle
    case info

    var color: NSColor {
        switch self {
        case .llm: return .systemPurple
        case .vlm: return .systemIndigo
        case .embedding: return .systemTeal
        case .diffusion: return .systemPink
        case .audio: return .systemOrange
        case .dataset: return .systemBlue
        case .modelOther: return .secondaryLabelColor
        case .simulator: return .systemCyan
        case .active: return .systemOrange
        case .idle: return .systemTeal
        case .info: return .secondaryLabelColor
        }
    }
}

enum JunkCLICleanupTool: String, Hashable, Sendable {
    case homebrewCleanup
    case homebrewAutoremove
    case dockerBuilderPrune
    case dockerImagePrune
    case podmanImagePrune
    case pnpmStorePrune
    case condaClean
    case micromambaClean
    case uvCachePrune
    case bunCacheRemove
    case goBuildCacheClean
    case corepackCacheClean
    case simulatorDeleteUnavailable
    case simulatorRuntimeInventory

    var displayName: String {
        switch self {
        case .homebrewCleanup: return "Homebrew (cleanup)"
        case .homebrewAutoremove: return "Homebrew (autoremove)"
        case .dockerBuilderPrune: return "Docker Build Cache (prune >7d)"
        case .dockerImagePrune: return "Docker Unused Images (prune)"
        case .podmanImagePrune: return "Podman Dangling Images (prune)"
        case .pnpmStorePrune: return "pnpm Store (prune)"
        case .condaClean: return "Conda (index/tarball/log clean)"
        case .micromambaClean: return "Micromamba (index/tarball clean)"
        case .uvCachePrune: return "uv (cache prune)"
        case .bunCacheRemove: return "Bun (pm cache rm)"
        case .goBuildCacheClean: return "Go (clean -cache)"
        case .corepackCacheClean: return "Corepack (cache clean)"
        case .simulatorDeleteUnavailable: return L("Xcode 不可用模拟器设备", "Xcode unavailable simulator devices")
        case .simulatorRuntimeInventory: return L("Xcode 模拟器与 Runtime 清单", "Xcode simulator & runtime inventory")
        }
    }
}

enum JunkCleanupStrategy: Equatable, Hashable, Sendable {
    case trashURL
    case emptyDirectoryContents
    case trashOldFiles(olderThanDays: Int)
    case trashFileList(members: [JunkFileListMember])
    case runCLICleanup(tool: JunkCLICleanupTool)
    case ollamaManifest(manifestURL: URL, modelsRootURL: URL)
    case huggingFaceRepo(repoURL: URL, hubRootURL: URL)
    case huggingFaceOrphanBlobs(hubRootURL: URL)
}

/// Snapshot of a scanned file's POSIX identity (dev/ino/type) for pre-delete re-validation.
struct JunkFileIdentity: Hashable, Sendable {
    let dev: Int64
    let ino: UInt64
    let isDirectory: Bool
    let isSymlink: Bool

    init(dev: Int64, ino: UInt64, isDirectory: Bool, isSymlink: Bool = false) {
        self.dev = dev
        self.ino = ino
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
    }
}

/// A path alone is not a deletion authorization. Preserve the observed file
/// version (including birth time to disambiguate reused inode numbers) and
/// the selection-time eligibility policy. No user data is read.
struct JunkFileListMember: Hashable, Sendable {
    enum Rule: Hashable, Sendable {
        case mailUntouched(cutoff: Int, root: String)
        case wallpaperStale(cutoff: Int, root: String)
    }

    let url: URL
    let rule: Rule
    let resolvedRoot: String
    let parentIdentity: JunkFileIdentity
    let device: Int64
    let inode: UInt64
    let birthSeconds: Int
    let birthNanoseconds: Int
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int
    let size: Int64
    let allocatedBytes: Int64

    init?(url: URL, stat st: stat, rule: Rule) {
        guard st.st_mode & S_IFMT == S_IFREG else { return nil }
        var parent = stat()
        guard lstat(url.deletingLastPathComponent().path, &parent) == 0, parent.st_mode & S_IFMT == S_IFDIR else { return nil }
        self.url = url.standardizedFileURL
        self.rule = rule
        parentIdentity = .init(dev: Int64(parent.st_dev), ino: UInt64(parent.st_ino), isDirectory: true)
        switch rule {
        case .mailUntouched(_, let root), .wallpaperStale(_, let root):
            resolvedRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
        }
        device = Int64(st.st_dev)
        inode = UInt64(st.st_ino)
        birthSeconds = st.st_birthtimespec.tv_sec
        birthNanoseconds = st.st_birthtimespec.tv_nsec
        modifiedSeconds = st.st_mtimespec.tv_sec
        modifiedNanoseconds = st.st_mtimespec.tv_nsec
        changedSeconds = st.st_ctimespec.tv_sec
        changedNanoseconds = st.st_ctimespec.tv_nsec
        size = st.st_size
        allocatedBytes = Int64(st.st_blocks) * 512
    }

    var root: String {
        switch rule {
        case .mailUntouched(_, let root), .wallpaperStale(_, let root): return root
        }
    }

    /// Verify the explicit member, not only the containing directory.
    func matchesCurrentVersion() -> Bool {
        var st = stat()
        guard JunkScopedCleanupRules.physical(url.path, inside: root, directory: false),
              lstat(url.path, &st) == 0,
              let current = Self(url: url, stat: st, rule: rule),
              current == self else { return false }
        switch rule {
        case .mailUntouched(let cutoff, _):
            return modifiedSeconds < cutoff && birthSeconds > 0 && abs(modifiedSeconds - birthSeconds) <= 2
        case .wallpaperStale(let cutoff, _):
            return modifiedSeconds < cutoff
        }
    }
}

enum JunkPreCleanValidationResult: Sendable {
    case ok
    case skipped(reason: String)
}

struct JunkItem: Identifiable, Hashable, Sendable {
    let id: String
    let category: JunkCategory
    let name: String
    let detail: String
    let url: URL
    let bytes: Int64
    let fileCount: Int
    let safety: JunkSafetyLevel
    let defaultSelected: Bool
    /// When true, cleaning empties children inside this directory (e.g. ~/.Trash) rather than moving the directory itself to Trash.
    let emptiesContentsDirectly: Bool
    let modified: Date?
    let tagText: String?
    let tagStyle: JunkItemTagStyle?
    let isDirectory: Bool
    let isExpandable: Bool
    var children: [JunkItem]
    let cleanupStrategy: JunkCleanupStrategy
    let fileIdentity: JunkFileIdentity?
    let runningGuardTokens: [String]
    let cliPreview: JunkCLIPreview?
    let isPreviewOnly: Bool
    let previewSpecificBytes: Int64?
    let isScopedCacheLeaf: Bool

    var isCleanupSelectable: Bool {
        if isPreviewOnly { return false }
        if case .runCLICleanup = cleanupStrategy { return cliPreview?.canExecute == true }
        return true
    }

    init(
        id: String,
        category: JunkCategory,
        name: String,
        detail: String,
        url: URL,
        bytes: Int64,
        fileCount: Int,
        safety: JunkSafetyLevel,
        defaultSelected: Bool,
        emptiesContentsDirectly: Bool,
        modified: Date?,
        tagText: String? = nil,
        tagStyle: JunkItemTagStyle? = nil,
        isDirectory: Bool = false,
        isExpandable: Bool = false,
        children: [JunkItem] = [],
        cleanupStrategy: JunkCleanupStrategy? = nil,
        fileIdentity: JunkFileIdentity? = nil,
        runningGuardTokens: [String] = [],
        cliPreview: JunkCLIPreview? = nil,
        isPreviewOnly: Bool = false,
        previewSpecificBytes: Int64? = nil,
        isScopedCacheLeaf: Bool = false
    ) {
        self.id = id
        self.category = category
        self.name = name
        self.detail = detail
        self.url = url
        self.bytes = bytes
        self.fileCount = fileCount
        self.safety = safety
        self.defaultSelected = defaultSelected
        self.emptiesContentsDirectly = emptiesContentsDirectly
        self.modified = modified
        self.tagText = tagText
        self.tagStyle = tagStyle
        self.isDirectory = isDirectory
        self.isExpandable = isExpandable
        self.children = children
        self.cleanupStrategy = cleanupStrategy ?? (emptiesContentsDirectly ? .emptyDirectoryContents : .trashURL)
        self.fileIdentity = fileIdentity
        self.runningGuardTokens = runningGuardTokens
        self.cliPreview = cliPreview
        self.isPreviewOnly = isPreviewOnly
        self.previewSpecificBytes = previewSpecificBytes
        self.isScopedCacheLeaf = isScopedCacheLeaf
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: JunkItem, rhs: JunkItem) -> Bool {
        lhs.id == rhs.id
    }
}

struct JunkCategorySummary: Sendable {
    let category: JunkCategory
    var items: [JunkItem]

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var totalFiles: Int { items.reduce(0) { $0 + $1.fileCount } }
}

struct JunkScanReport: Sendable {
    let categories: [JunkCategorySummary]
    let skippedRunningApps: [String]
    let localSnapshots: [String]
    let scannedAt: Date

    init(
        categories: [JunkCategorySummary],
        skippedRunningApps: [String],
        localSnapshots: [String] = [],
        scannedAt: Date
    ) {
        self.categories = categories
        self.skippedRunningApps = skippedRunningApps
        self.localSnapshots = localSnapshots
        self.scannedAt = scannedAt
    }

    var totalBytes: Int64 { categories.reduce(0) { $0 + $1.totalBytes } }
    var totalItems: Int { categories.reduce(0) { $0 + $1.items.count } }
    var recommendedBytes: Int64 {
        categories.flatMap(\.items).filter(\.defaultSelected).reduce(0) { $0 + $1.bytes }
    }
}

// MARK: - Cleanup History Persistence & Insights

struct JunkCleanupRecord: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let freedBytes: Int64
    let itemCount: Int
    let categoryBreakdown: [String: Int64]

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        freedBytes: Int64,
        itemCount: Int,
        categoryBreakdown: [String: Int64] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.freedBytes = freedBytes
        self.itemCount = itemCount
        self.categoryBreakdown = categoryBreakdown
    }
}

final class JunkCleanupHistoryStore {
    static let shared = JunkCleanupHistoryStore()

    private let maxRecords = 200
    private let fileURL: URL
    private let lock = NSLock()
    private var cachedRecords: [JunkCleanupRecord]?

    private convenience init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("FinderX", isDirectory: true)
        self.init(fileURL: dir.appendingPathComponent("junk_cleanup_history.json"))
    }

    /// Separate receipt storage for isolated workflows and tests.
    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func loadRecords() -> [JunkCleanupRecord] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedRecords {
            return cached
        }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([JunkCleanupRecord].self, from: data) else {
            cachedRecords = []
            return []
        }
        let sorted = decoded.sorted { $0.timestamp < $1.timestamp }
        cachedRecords = sorted
        return sorted
    }

    func recordCleanup(freedBytes: Int64, itemCount: Int, categoryBreakdown: [JunkCategory: Int64]) {
        guard freedBytes > 0 || itemCount > 0 else { return }
        lock.lock()
        var current = cachedRecords ?? {
            guard let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode([JunkCleanupRecord].self, from: data) else {
                return []
            }
            return decoded.sorted { $0.timestamp < $1.timestamp }
        }()
        var rawBreakdown: [String: Int64] = [:]
        for (cat, bytes) in categoryBreakdown where bytes > 0 {
            rawBreakdown[cat.rawValue] = bytes
        }
        let entry = JunkCleanupRecord(
            timestamp: Date(),
            freedBytes: max(0, freedBytes),
            itemCount: max(0, itemCount),
            categoryBreakdown: rawBreakdown
        )
        current.append(entry)
        if current.count > maxRecords {
            current = Array(current.suffix(maxRecords))
        }
        cachedRecords = current
        lock.unlock()

        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(current)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugLog.error("JunkHistory", "Failed to save cleanup history: \(error.localizedDescription)")
        }
    }

    struct SummaryInsight {
        let badgeTitle: String
        let message: String
        let symbolName: String
        let accentColor: NSColor
    }

    static func insight(for records: [JunkCleanupRecord]) -> SummaryInsight {
        let totalBytes = records.reduce(Int64(0)) { $0 + $1.freedBytes }
        let totalCount = records.count
        let sizeText = FileItem.formattedSize(totalBytes)

        guard totalCount > 0, totalBytes > 0 else {
            return SummaryInsight(
                badgeTitle: L("准备就绪", "Ready"),
                message: L(
                    "尚未记录清理历史。点击「开始扫描垃圾」完成首次体检，每次释放的空间都会在这里绘成趋势曲线。",
                    "No cleanup history yet. Run your first scan to start tracking reclaimed space over time."
                ),
                symbolName: "sparkles",
                accentColor: .controlAccentColor
            )
        }

        let mb = Double(totalBytes) / (1024.0 * 1024.0)
        let gb = mb / 1024.0
        let photos = max(1, Int(round(mb / 4.0)))
        let songs = max(1, Int(round(mb / 30.0)))
        let hdMovies = max(1, Int(round(gb / 2.5)))
        let movies4K = max(1, Int(round(gb / 8.0)))

        if mb < 100 {
            return SummaryInsight(
                badgeTitle: L("轻度掸灰", "Light Dusting"),
                message: L(
                    "累计已释放 \(sizeText)，相当于腾出约 \(photos) 张高清照片的空间，日常维护状态不错。",
                    "Reclaimed \(sizeText) total — roughly \(photos) HD photos of breathing room."
                ),
                symbolName: "wind",
                accentColor: .systemTeal
            )
        } else if gb < 1.0 {
            return SummaryInsight(
                badgeTitle: L("清爽提速", "Fresh & Tidy"),
                message: L(
                    "累计已释放 \(sizeText)，相当于腾出约 \(songs) 首无损音乐或 \(photos) 张高清照片的空间。",
                    "Reclaimed \(sizeText) total — about \(songs) lossless tracks or \(photos) HD photos."
                ),
                symbolName: "leaf.fill",
                accentColor: .systemGreen
            )
        } else if gb < 5.0 {
            return SummaryInsight(
                badgeTitle: L("空间减负", "Space Saver"),
                message: L(
                    "累计已释放 \(sizeText)，相当于多出约 \(hdMovies) 部高清电影的容量，SSD 呼吸更顺畅了。",
                    "Reclaimed \(sizeText) total — around \(hdMovies) HD movies worth of SSD space."
                ),
                symbolName: "bolt.fill",
                accentColor: .controlAccentColor
            )
        } else if gb < 20.0 {
            return SummaryInsight(
                badgeTitle: L("深度大扫除", "Deep Cleaner"),
                message: L(
                    "累计已释放 \(sizeText)，相当于腾出约 \(movies4K) 部 4K 电影或一整套大型开发工具链的空间！",
                    "Reclaimed \(sizeText) total — roughly \(movies4K) 4K movies or a full developer toolchain!"
                ),
                symbolName: "flame.fill",
                accentColor: .systemOrange
            )
        } else if gb < 50.0 {
            return SummaryInsight(
                badgeTitle: L("存储大管家", "Storage Guardian"),
                message: L(
                    "累计已释放 \(sizeText)，相当于给你的 Mac 白赚了一块小容量高速移动硬盘！",
                    "Reclaimed \(sizeText) total — like earning a free portable SSD for your Mac!"
                ),
                symbolName: "crown.fill",
                accentColor: .systemPurple
            )
        } else {
            return SummaryInsight(
                badgeTitle: L("极致清理大师", "Cleanup Master"),
                message: L(
                    "累计已释放 \(sizeText)，相当于清空了约 \(movies4K) 部 4K 大片，磁盘空间重获新生！",
                    "Reclaimed \(sizeText) total — equivalent to ~\(movies4K) 4K movies cleared!"
                ),
                symbolName: "trophy.fill",
                accentColor: .systemYellow
            )
        }
    }
}

// MARK: - Targeted Rule-Based Junk Scanner (Mole Clean + Mole Purge)

enum JunkCleanupScanner {
    private static let queue = DispatchQueue(label: "com.FinderX.junk-cleanup", qos: .utility, attributes: .concurrent)

    /// Prefixes under ~/Library/Caches handled by dedicated categories (avoid double counting)
    /// or critical Apple/system/credential stores that must never be touched.
    private static let excludedGenericCachePrefixes: [String] = [
        "com.apple.",
        "Quick Look",
        "CloudKit",
        "FamilyCircle",
        "GeoServices",
        "PassKit",
        "Google",
        "Firefox",
        "Mozilla",
        "BraveSoftware",
        "Microsoft Edge",
        "Vivaldi",
        "Opera",
        "Arc",
        "company.thebrowser.",
        "Homebrew",
        "pip",
        "pnpm",
        "node",
        "uv",
        "bun",
        "Yarn",
        "go-build",
        "gopls",
        "CocoaPods",
        "org.swift.swiftpm",
        "JetBrains",
        "pypoetry",
        "pdm",
        "typescript",
        "composer",
        "mise",
        "Codex",
        "claude-cli-nodejs",
        "com.todesktop.230313mzl4w4u92",
        "com.anthropic.",
        "com.openai.",
        "ms-playwright",
        "puppeteer",
        "camoufox",
        "Cypress",
        "huggingface",
        "torch",
        "ollama"
    ]

    /// Standard Electron/Chromium/App cache subdirectories safe to clean inside ~/Library/Application Support/<App>/.
    private static let safeAppSupportCacheSubdirs: [String] = [
        "Cache",
        "Caches",
        "CachedData",
        "Code Cache",
        "GPUCache",
        "DawnGraphiteCache",
        "DawnWebGPUCache",
        "GraphiteDawnCache"
    ]

    private static let logRetentionDays = 7
    private static let savedStateRetentionDays = 30

    /// High-risk path substrings that are NEVER eligible for junk cleanup (Mole safety boundary).
    private static let protectedPathKeywords: [String] = [
        "/Keychains/",
        "/Cookies/",
        "/Accounts/",
        "/Mail/",
        "/Messages/chat.db",
        "/Messages/Attachments",
        "/Safari/Bookmarks",
        "/Safari/History",
        "/Login Data",
        "/.ssh",
        "/.gnupg",
        "/.aws",
        "/.kube/config",
        "/.claude/projects",
        "/.claude/skills",
        "/.claude/plans",
        "/.claude/settings",
        "/.codex/skills",
        "/.codex/memories",
        "/.codex/auth",
        "/.codex/config",
        "/.codex/packages/app-server-daemon",
        "/Library/Caches/com.openai.codex/org.sparkle-project.Sparkle/Installation",
        "/Library/Application Support/Codex/staging",
        "/Library/Application Support/Codex/daemon-releases",
        "/Library/Application Support/Codex/marketplace-staging",
        "/Library/Application Support/Codex/Crashpad/pending",
        "/Library/Caches/chrome-devtools-mcp",
        "/Library/Caches/ms-playwright-mcp",
        "/.cursor/rules",
        "/.cursor/mcp",
        "/.cargo/bin",
        "/.cargo/registry/src",
        "/.cargo/registry/index",
        "/.rustup/toolchains",
        "/pypoetry/virtualenvs",
        "/pnpm/dlx",
        "/pdm/packages",
        "/pdm/plugins",
        "/llama.cpp",
        "/FontRegistry",
        "/com.apple.FontRegistry",
        "/CloudKit",
        "/kitty/",
        "/org.R-project.R/R/renv",
        "/R/renv",
        "/com.apple.e5rt.e5bundlecache",
        "/com.apple.mediaanalysisd",
        "/com.apple.idleassetsd",
        "/com.apple.wallpaper/aerials",
        "/Library/Suggestions",
        "/Library/Autosave Information",
        "/Library/Calendars/Calendar Cache",
        "/Service Worker/ScriptCache",
        "/ms-playwright",
        "/puppeteer",
        "/camoufox",
        "/.gemini/skills",
        "/.gemini/settings",
        "/.gemini/memories",
        "/.gemini/antigravity",
        "/MobileSync/Backup",
        "/Library/Developer/CoreSimulator/Devices",
        "/Library/Developer/CoreSimulator/Volumes",
        "/Library/Developer/CoreSimulator/Images",
        "/Library/Developer/CoreSimulator/Profiles/Runtimes",
        "/Logs/FinderX"
    ]

    /// Mole `MOLE_PURGE_TARGETS` — project build/dependency artifact directory names.
    private static let purgeTargetNames: Set<String> = [
        "node_modules",
        "target",
        "build",
        "dist",
        "venv",
        ".venv",
        ".pytest_cache",
        ".mypy_cache",
        ".tox",
        ".nox",
        ".ruff_cache",
        ".gradle",
        ".terragrunt-cache",
        "__pycache__",
        ".next",
        ".nuxt",
        ".output",
        "vendor",
        "bin",
        "obj",
        ".turbo",
        ".parcel-cache",
        ".dart_tool",
        ".zig-cache",
        "zig-out",
        ".angular",
        ".svelte-kit",
        ".astro",
        "coverage",
        "DerivedData",
        "Pods",
        ".cxx",
        ".expo",
        ".build"
    ]

    /// Ambiguous build artifact directory names that require a verified project manifest in parent.
    private static let contextGuardedPurgeTargets: Set<String> = [
        "build",
        "target",
        "dist",
        "coverage",
        "obj"
    ]

    /// Mole `MOLE_PURGE_PROJECT_INDICATORS` — files/folders that confirm a parent directory is a code project.
    private static let purgeProjectIndicators: Set<String> = [
        "package.json",
        "Cargo.toml",
        "go.mod",
        "pyproject.toml",
        "requirements.txt",
        "pom.xml",
        "build.gradle",
        "build.gradle.kts",
        "terragrunt.hcl",
        "Gemfile",
        "composer.json",
        "pubspec.yaml",
        "Package.swift",
        "Makefile",
        "CMakeLists.txt",
        "build.zig",
        "build.zig.zon",
        ".git"
    ]

    /// Manifest files that should NEVER appear inside a purgeable build artifact directory itself.
    private static let innerArtifactManifestBlocklist: Set<String> = [
        "Cargo.toml",
        "go.mod",
        "pom.xml",
        "build.gradle",
        "build.gradle.kts",
        "Package.swift",
        "pyproject.toml",
        ".git"
    ]

    private enum JunkSubItemParserKind {
        case none
        case huggingFace
        case ollama
        case lmStudio
        case modelScope
        case pytorch
        case iosSimulator
    }

    /// Rebuildable compiler and index output directories inside a SwiftPM scratch root (.build).
    private static let swiftPMBuildOutputDirs: [String] = [
        "out",
        "index-build",
        "arm64-apple-macosx",
        "x86_64-apple-macosx",
        "aarch64-unknown-linux-gnu",
        "x86_64-unknown-linux-gnu"
    ]

    private static let cacheDirTagSignature = "Signature: 8a477f597d28d172789f06886806bc55"

    private struct CandidateSpec {
        let category: JunkCategory
        let name: String
        let detail: String
        let path: String
        let safety: JunkSafetyLevel
        let defaultSelected: Bool
        let emptiesContentsDirectly: Bool
        let minimumBytes: Int64
        /// Optional running-app match tokens; if any matches a currently running app, skip this candidate safely.
        let runningGuardTokens: [String]
        let parserKind: JunkSubItemParserKind
        let tagText: String?
        let tagStyle: JunkItemTagStyle?
        /// When set on a directory, only regular files strictly older than this many days are counted and cleaned.
        let olderThanDays: Int?
        /// Optional explicit cleanup strategy override (e.g. `.trashFileList` for stale wallpaper BMP renders).
        let cleanupStrategyOverride: JunkCleanupStrategy?
        /// Optional stable identifier override (used when multiple CLI tasks share a binary path).
        let idOverride: String?
        var cliUnavailableReason: String? = nil
        let occupancyOnly: Bool
        let scopedCacheLeaf: Bool
        let occupancyOldFileRule: JunkScopedCleanupRules.OldFileRule?

        init(
            category: JunkCategory,
            name: String,
            detail: String,
            path: String,
            safety: JunkSafetyLevel,
            defaultSelected: Bool,
            emptiesContentsDirectly: Bool,
            minimumBytes: Int64,
            runningGuardTokens: [String],
            parserKind: JunkSubItemParserKind = .none,
            tagText: String? = nil,
            tagStyle: JunkItemTagStyle? = nil,
            olderThanDays: Int? = nil,
            cleanupStrategyOverride: JunkCleanupStrategy? = nil,
            idOverride: String? = nil,
            occupancyOnly: Bool = false,
            scopedCacheLeaf: Bool = false,
            occupancyOldFileRule: JunkScopedCleanupRules.OldFileRule? = nil
        ) {
            self.category = category
            self.name = name
            self.detail = detail
            self.path = path
            self.safety = safety
            self.defaultSelected = defaultSelected
            self.emptiesContentsDirectly = emptiesContentsDirectly
            self.minimumBytes = minimumBytes
            self.runningGuardTokens = runningGuardTokens
            self.parserKind = parserKind
            self.tagText = tagText
            self.tagStyle = tagStyle
            self.olderThanDays = olderThanDays
            self.cleanupStrategyOverride = cleanupStrategyOverride
            self.idOverride = idOverride
            self.occupancyOnly = occupancyOnly
            self.scopedCacheLeaf = scopedCacheLeaf
            self.occupancyOldFileRule = occupancyOldFileRule
        }
    }

    struct RunningAppSnapshot: Sendable {
        let bundleIDs: Set<String>
        let lowerNames: Set<String>
        let displayNameByToken: [String: String]

        static func capture() -> RunningAppSnapshot {
            var bids = Set<String>()
            var names = Set<String>()
            var displayByToken: [String: String] = [:]

            for app in NSWorkspace.shared.runningApplications {
                guard app.activationPolicy != .prohibited || (app.bundleIdentifier?.hasPrefix("com.apple.") == false) else {
                    continue
                }
                let displayName = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
                if let bid = app.bundleIdentifier?.lowercased(), !bid.isEmpty {
                    bids.insert(bid)
                    if !displayName.isEmpty { displayByToken[bid] = displayName }
                    if let last = bid.split(separator: ".").last.map(String.init), last.count >= 3 {
                        names.insert(last)
                        if !displayName.isEmpty { displayByToken[last] = displayName }
                    }
                }
                if !displayName.isEmpty {
                    let lower = displayName.lowercased()
                    names.insert(lower)
                    names.insert(lower.replacingOccurrences(of: " ", with: ""))
                    displayByToken[lower] = displayName
                    displayByToken[lower.replacingOccurrences(of: " ", with: "")] = displayName
                }
            }
            return RunningAppSnapshot(bundleIDs: bids, lowerNames: names, displayNameByToken: displayByToken)
        }

        func matchingRunningAppDisplayName(forTokens tokens: [String], activeProcessCommands: [String] = []) -> String? {
            for raw in tokens {
                let tok = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !tok.isEmpty else { continue }
                if bundleIDs.contains(tok) {
                    return displayNameByToken[tok] ?? raw
                }
                if lowerNames.contains(tok) {
                    return displayNameByToken[tok] ?? raw
                }
                let compact = tok.replacingOccurrences(of: " ", with: "")
                if lowerNames.contains(compact) {
                    return displayNameByToken[compact] ?? raw
                }
                for bid in bundleIDs where tok == bid || tok.hasPrefix(bid + ".") || bid.hasPrefix(tok + ".") {
                    return displayNameByToken[bid] ?? raw
                }
                for runningName in lowerNames where runningName.count >= 3 {
                    if tok.hasSuffix("." + runningName) || tok.contains("." + runningName) || tok.hasPrefix(runningName + "detector") || tok.hasPrefix(runningName + "softwareupdate") {
                        return displayNameByToken[runningName] ?? runningName
                    }
                }
                // Also match active CLI build/download processes (e.g. xcodebuild, swift-frontend, huggingface-cli, cargo)
                if !activeProcessCommands.isEmpty && !tok.contains(" ") && !tok.contains(".")
                    && (tok.count >= 4 || ["uv", "uvx", "go", "bun", "gh"].contains(tok)) {
                    for cmd in activeProcessCommands {
                        let firstArg = cmd.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? cmd
                        let exeName = (firstArg as NSString).lastPathComponent
                        if exeName == tok || cmd.contains("/" + tok + " ") || cmd.hasSuffix("/" + tok) || cmd.contains(" " + tok + " ") || cmd.hasSuffix(" " + tok) {
                            return raw
                        }
                    }
                }
            }
            return nil
        }
    }

    /// The UI can explain a pending application dependency before starting
    /// a destructive action; the cleanup worker still performs its own
    /// fresh app, process, physical path and lsof checks.
    static func activeScopedCacheOwners(in items: [JunkItem], runningApps: RunningAppSnapshot,
                                        activeProcessCommands: [String] = []) -> [String] {
        Set(items.filter(\.isScopedCacheLeaf).compactMap {
            runningApps.matchingRunningAppDisplayName(forTokens: $0.runningGuardTokens,
                activeProcessCommands: activeProcessCommands)
        }).sorted()
    }

    static func startScan(
        control: FileOperationCancellation,
        progress: @escaping @MainActor (JunkCategory, JunkScanReport) -> Void,
        progressFraction: (@MainActor (Double, JunkCategory?) -> Void)? = nil,
        completion: @escaping @MainActor (JunkScanReport) -> Void
    ) {
        let oldDays = AppSettings.shared.spaceOldFileDays
        let ignoredSet = Set(AppSettings.shared.ignoredJunkPaths.map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        })
        let running = RunningAppSnapshot.capture()
        let startedAt = ProcessInfo.processInfo.systemUptime
        let startMemMB = DebugLog.isEnabled ? DebugLog.currentFootprintMB() : 0
        DebugLog.info("JunkScan", "Starting junk scan (oldFileDays=\(oldDays), ignored=\(ignoredSet.count))")
        queue.async {
            let report = HeavyScanCoordinator.shared.run(name: "JunkScan", control: control) {
                scanSync(
                    oldFileDays: oldDays,
                    ignoredPaths: ignoredSet,
                    runningApps: running,
                    control: control,
                    progress: { cat, snapshot in
                        DispatchQueue.main.async {
                            if !control.isCancelled {
                                progress(cat, snapshot)
                            }
                        }
                    },
                    progressFraction: { fraction, cat in
                        guard let progressFraction else { return }
                        DispatchQueue.main.async {
                            if !control.isCancelled {
                                progressFraction(fraction, cat)
                            }
                        }
                    }
                )
            }
            guard let report else { return }
            DispatchQueue.main.async {
                if !control.isCancelled {
                    if DebugLog.isEnabled {
                        let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
                        let endMemMB = DebugLog.currentFootprintMB()
                        DebugLog.info("JunkScan", "Finished junk scan: items=\(report.totalItems), totalBytes=\(report.totalBytes), skippedApps=\(report.skippedRunningApps.count), elapsed=\(elapsedMs)ms, mem=\(DebugLog.formatMemDelta(startMB: startMemMB, endMB: endMemMB))")
                    }
                    completion(report)
                }
            }
        }
    }

    /// Synchronous read-only dry-run helper used by `--dry-run-junk` CLI inspection.
    static func dryRunSync(oldFileDays: Int = AppSettings.shared.spaceOldFileDays) -> JunkScanReport {
        let ignoredSet = Set(AppSettings.shared.ignoredJunkPaths.map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        })
        let running = RunningAppSnapshot.capture()
        return scanSync(
            oldFileDays: oldFileDays,
            ignoredPaths: ignoredSet,
            runningApps: running,
            control: FileOperationCancellation(),
            progress: { _, _ in },
            progressFraction: nil
        )
    }

    private static func buildReport(
        from items: [JunkItem],
        skippedRunningApps: [String],
        localSnapshots: [String] = []
    ) -> JunkScanReport {
        var grouped: [JunkCategory: [JunkItem]] = [:]
        for item in items {
            grouped[item.category, default: []].append(item)
        }
        let summaries: [JunkCategorySummary] = JunkCategory.allCases.map { cat in
            let sorted = (grouped[cat] ?? []).sorted {
                if $0.bytes == $1.bytes {
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return $0.bytes > $1.bytes
            }
            return JunkCategorySummary(category: cat, items: sorted)
        }
        return JunkScanReport(
            categories: summaries,
            skippedRunningApps: skippedRunningApps,
            localSnapshots: localSnapshots,
            scannedAt: Date()
        )
    }

    /// Scoped scans measure only the requested cache roots or retired
    /// native Claude releases under the supplied home; no global discovery.
    static func scanSync(
        cacheDirectory: URL? = nil,
        retiredClaudeHome: String? = nil,
        scopedCacheHome: String? = nil,
        oldFileDays: Int,
        ignoredPaths: Set<String>,
        runningApps: RunningAppSnapshot,
        control: FileOperationCancellation,
        progress: (JunkCategory, JunkScanReport) -> Void,
        progressFraction: ((Double, JunkCategory?) -> Void)?
    ) -> JunkScanReport {
        let home = retiredClaudeHome ?? scopedCacheHome ?? FileManager.default.homeDirectoryForCurrentUser.path
        let localSnapshots = control.isCancelled || cacheDirectory != nil || retiredClaudeHome != nil || scopedCacheHome != nil ? [] : queryLocalAPFSSnapshots()
        let buildResult = buildCandidateSpecs(
            cacheDirectory: cacheDirectory,
            retiredClaudeOnly: retiredClaudeHome != nil,
            scopedCacheOnly: scopedCacheHome != nil,
            home: home,
            oldFileDays: oldFileDays,
            ignoredPaths: ignoredPaths,
            runningApps: runningApps,
            control: control
        )
        let specs = buildResult.specs
        let skippedNames = buildResult.skippedRunningApps

        if !control.isCancelled {
            progressFraction?(0.10, specs.first?.category)
        }

        var collected: [JunkItem] = []
        let lock = NSLock()
        var lastEmitTime: TimeInterval = 0
        var lastFractionEmitTime: TimeInterval = 0
        var processedCount = 0
        let totalSpecs = max(1, specs.count)

        let workerCount = min(max(2, ProcessInfo.processInfo.activeProcessorCount / 2), 4)
        let nextIndex = AtomicIndex()

        DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
            while !control.isCancelled {
                let idx = nextIndex.next()
                guard idx < specs.count else { break }
                let spec = specs[idx]
                autoreleasepool {
                    defer {
                        var fractionToEmit: Double?
                        lock.lock()
                        processedCount += 1
                        let now = ProcessInfo.processInfo.systemUptime
                        if processedCount == totalSpecs || now - lastFractionEmitTime >= 0.09 {
                            lastFractionEmitTime = now
                            fractionToEmit = 0.10 + 0.88 * (Double(processedCount) / Double(totalSpecs))
                        }
                        lock.unlock()
                        if let fractionToEmit, !control.isCancelled {
                            progressFraction?(fractionToEmit, spec.category)
                        }
                    }

                    guard spec.occupancyOnly || !isProtectedPath(spec.path) else { return }
                    let stdPath = URL(fileURLWithPath: spec.path).standardizedFileURL.path
                    guard !ignoredPaths.contains(stdPath) else { return }

                    var st = stat()
                    let isCLIStrategy: Bool = {
                        if case .runCLICleanup = spec.cleanupStrategyOverride { return true }
                        return false
                    }()
                    let statOK = isCLIStrategy ? (stat(stdPath, &st) == 0) : (lstat(stdPath, &st) == 0)
                    guard statOK else { return }
                    let modeType = st.st_mode & S_IFMT
                    if !isCLIStrategy && modeType == S_IFLNK { return }

                    let isDir = (modeType == S_IFDIR)
                    let identity = JunkFileIdentity(
                        dev: Int64(st.st_dev),
                        ino: UInt64(st.st_ino),
                        isDirectory: isDir
                    )
                    var bytes: Int64 = 0
                    var files = 0
                    var parsedChildren: [JunkItem] = []
                    var resolvedDetail = spec.detail
                    var resolvedStrategy: JunkCleanupStrategy? = spec.cleanupStrategyOverride
                    var cliPreview: JunkCLIPreview?

                    var previewSpecificBytes: Int64?
                    if spec.occupancyOnly {
                        // Information only: measure allocated bytes with bounded local du.
                        // Do not add occupancy to the cleanup/reclaim total.
                        guard JunkScopedCleanupRules.physical(stdPath,
                            inside: stdPath.hasPrefix(home + "/") ? home : nil, directory: isDir) else { return }
                        if let rule = spec.occupancyOldFileRule {
                            previewSpecificBytes = JunkScopedCleanupRules.allocatedOldFiles(stdPath, rule: rule, control: control)
                        } else {
                            previewSpecificBytes = JunkScopedCleanupRules.allocatedBytes(stdPath, control: control)
                        }
                        if let occupied = previewSpecificBytes, occupied < spec.minimumBytes { return }
                        files = 1
                        bytes = 0
                    } else if case .runCLICleanup(let tool) = spec.cleanupStrategyOverride {
                        let preview = spec.cliUnavailableReason.map(JunkCLIPreview.unavailable)
                            ?? JunkCLIPreviewService.inspect(tool, binary: stdPath, control: control)
                        cliPreview = preview
                        bytes = preview.estimatedBytes
                        files = 1
                        let note = preview.explanation.components(separatedBy: .newlines).first ?? preview.explanation
                        resolvedDetail = preview.statusText + " · " + (preview.canExecute ? spec.detail : note)
                        let rootID = spec.idOverride ?? stdPath
                        // Keep native tree expansion bounded on very large
                        // caches; the read-only preview sheet has the full list.
                        parsedChildren = preview.entries.prefix(250).enumerated().map { i, entry in
                            JunkItem(id: rootID + "::preview::" + String(i), category: spec.category,
                                     name: entry.label, detail: L("只读预览 · 勾选上级操作执行", "Read-only preview · select the parent operation"),
                                     url: URL(fileURLWithPath: stdPath), bytes: entry.bytes ?? 0, fileCount: 0,
                                     safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                                     modified: nil, tagText: L("预览", "Preview"), tagStyle: .info, isPreviewOnly: true, previewSpecificBytes: entry.bytes)
                        }
                        if preview.entries.count > 250 {
                            parsedChildren.append(JunkItem(id: rootID + "::preview::more", category: spec.category,
                                name: L("还有 \(preview.entries.count - 250) 项", "\(preview.entries.count - 250) more records"),
                                detail: L("右键查看完整清理预览", "Right-click to view complete cleanup preview"),
                                url: URL(fileURLWithPath: stdPath), bytes: 0, fileCount: 0, safety: .review,
                                defaultSelected: false, emptiesContentsDirectly: false, modified: nil, isPreviewOnly: true))
                        }
                    } else if case .trashFileList(let members) = spec.cleanupStrategyOverride {
                        let measured = measureFileList(members: members, control: control)
                        bytes = measured.bytes
                        files = measured.files
                    } else if isDir {
                        if let ageDays = spec.olderThanDays {
                            let measured = measureDirectoryOlderThan(path: stdPath, olderThanDays: ageDays, control: control)
                            bytes = measured.bytes
                            files = measured.files
                            resolvedStrategy = .trashOldFiles(olderThanDays: ageDays)
                        } else {
                            if spec.parserKind != .none {
                                let parsed = parseSemanticChildren(kind: spec.parserKind, rootPath: stdPath, spec: spec, control: control)
                                parsedChildren = parsed.children
                                if let summaryNote = parsed.summaryNote {
                                    resolvedDetail = summaryNote
                                }
                            }
                            let measured = measureDirectory(path: stdPath, control: control)
                            bytes = measured.bytes
                            files = measured.files
                        }
                    } else if modeType == S_IFREG {
                        bytes = Int64(st.st_blocks) * 512
                        files = 1
                    } else {
                        return
                    }

                    guard !control.isCancelled, (spec.occupancyOnly || bytes >= spec.minimumBytes), files > 0 else { return }
                    let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                    let isExpandableItem: Bool = {
                        if spec.occupancyOnly { return false }
                        if case .trashFileList = resolvedStrategy { return false }
                        if case .trashOldFiles = resolvedStrategy { return false }
                        if case .runCLICleanup = resolvedStrategy { return !parsedChildren.isEmpty }
                        return isDir && (files > 0 || !parsedChildren.isEmpty)
                    }()
                    let item = JunkItem(
                        id: spec.idOverride ?? stdPath,
                        category: spec.category,
                        name: spec.name,
                        detail: resolvedDetail,
                        url: URL(fileURLWithPath: stdPath),
                        bytes: bytes,
                        fileCount: files,
                        safety: spec.safety,
                        defaultSelected: spec.defaultSelected,
                        emptiesContentsDirectly: spec.emptiesContentsDirectly,
                        modified: modified,
                        tagText: spec.tagText,
                        tagStyle: spec.tagStyle,
                        isDirectory: isDir,
                        isExpandable: isExpandableItem,
                        children: parsedChildren,
                        cleanupStrategy: resolvedStrategy,
                        fileIdentity: identity,
                        runningGuardTokens: spec.runningGuardTokens,
                        cliPreview: cliPreview,
                        isPreviewOnly: spec.occupancyOnly,
                        previewSpecificBytes: previewSpecificBytes,
                        isScopedCacheLeaf: spec.scopedCacheLeaf
                    )
                    var snapshotToEmit: JunkScanReport?
                    lock.lock()
                    collected.append(item)
                    let now = ProcessInfo.processInfo.systemUptime
                    if collected.count == 1 || now - lastEmitTime >= 0.14 {
                        lastEmitTime = now
                        snapshotToEmit = buildReport(from: collected, skippedRunningApps: skippedNames, localSnapshots: localSnapshots)
                    }
                    lock.unlock()
                    if let snapshotToEmit {
                        progress(spec.category, snapshotToEmit)
                    }
                }
            }
        }

        return buildReport(from: collected, skippedRunningApps: skippedNames, localSnapshots: localSnapshots)
    }

    // MARK: - P0 Pre-Delete Re-Validation & Safe Cleanup Helpers

    nonisolated static func captureFileIdentity(at path: String, allowSymlink: Bool = false) -> JunkFileIdentity? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let modeType = st.st_mode & S_IFMT
        if modeType == S_IFLNK && !allowSymlink { return nil }
        return JunkFileIdentity(
            dev: Int64(st.st_dev),
            ino: UInt64(st.st_ino),
            isDirectory: modeType == S_IFDIR,
            isSymlink: modeType == S_IFLNK
        )
    }

    /// Batch execution must not reuse the owners captured at scan or at the
    /// beginning of a long cleanup. Each guarded item obtains fresh bounded
    /// process evidence immediately before its own validation.
    nonisolated static func validateWithCurrentOwners(
        item: JunkItem,
        control: FileOperationCancellation,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        owners: () -> (RunningAppSnapshot, [String])?
    ) -> JunkPreCleanValidationResult {
        guard !control.isCancelled else { return .skipped(reason: L("已取消", "Cancelled")) }
        let empty = RunningAppSnapshot(bundleIDs: [], lowerNames: [], displayNameByToken: [:])
        guard !item.runningGuardTokens.isEmpty || item.isScopedCacheLeaf else {
            return validateBeforeCleanup(item: item, runningApps: empty, activeProcessCommands: [], control: control, home: home)
        }
        guard let (running, commands) = owners(), !commands.isEmpty, !control.isCancelled else {
            return .skipped(reason: L("无法确认应用或进程是否空闲，已跳过", "Could not verify idle application/process state; skipped"))
        }
        return validateBeforeCleanup(item: item, runningApps: running, activeProcessCommands: commands,
            control: control, home: home, freshOwners: { owners() ?? (empty, []) })
    }

    nonisolated static func captureCurrentOwners(control: FileOperationCancellation) -> (RunningAppSnapshot, [String])? {
        guard !control.isCancelled else { return nil }
        // Bounded by the established process runner; an error, truncated
        // output, timeout or cancellation is unknown, never proof of idle.
        let result = JunkCLICommandRunner.run("/bin/ps", ["-ww", "-axo", "command="], [:], 3, control)
        guard result.succeeded, !control.isCancelled else { return nil }
        let commands = result.output.components(separatedBy: .newlines).compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        }
        let running = RunningAppSnapshot.capture()
        guard !commands.isEmpty, !running.bundleIDs.isEmpty || !running.lowerNames.isEmpty else { return nil }
        return (running, commands)
    }

    nonisolated static func validateBeforeCleanup(
        item: JunkItem,
        runningApps: RunningAppSnapshot,
        activeProcessCommands: [String],
        control: FileOperationCancellation = FileOperationCancellation(),
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        freshOwners: () -> (RunningAppSnapshot, [String]) = { (RunningAppSnapshot.capture(), captureActiveProcessCommands()) }
    ) -> JunkPreCleanValidationResult {
        guard item.isCleanupSelectable else { return .skipped(reason: L("此项目仅供预览或当前不可执行", "Preview-only or unavailable item")) }
        let stdPath = item.url.standardizedFileURL.path

        // 1. Hard-protected path boundary
        if isProtectedPath(stdPath) {
            return .skipped(reason: L("位于受保护路径，已跳过", "Protected path"))
        }

        // 2. Cloud sync root guard (except Trash / Downloads installers)
        if item.category != .trashAndInstallers && isCloudSyncPath(stdPath) {
            return .skipped(reason: L("位于云同步目录，已跳过", "Inside cloud sync folder"))
        }

        // 3. Re-check running apps & active CLI processes right before deletion
        if !item.runningGuardTokens.isEmpty,
           let runningName = runningApps.matchingRunningAppDisplayName(
               forTokens: item.runningGuardTokens,
               activeProcessCommands: activeProcessCommands
           ) {
            return .skipped(reason: L("应用「\(runningName)」正在运行，已自动跳过", "Skipped because \(runningName) is running"))
        }

        // Native Claude binaries require exact path, current/newest version
        // and open-file validation at the action boundary, not just scan time.
        let claudeRoot = JunkScopedCleanupRules.claudeVersionsRoot(home: home)
        if stdPath == claudeRoot || stdPath.hasPrefix(claudeRoot + "/") {
            guard !control.isCancelled, item.cleanupStrategy == .trashURL,
                  item.fileIdentity?.isDirectory == false,
                  JunkScopedCleanupRules.retiredClaudeBinaryCanTrash(stdPath, home: home, control: control) else {
                return .skipped(reason: L("旧版 CLI 的活动版本、文件身份或占用状态已变更，已跳过",
                    "CLI active version, file identity or use status changed; skipped"))
            }
        }

        // CLI cleanup commands operate via the tool itself rather than trashing a single file path
        if case .runCLICleanup = item.cleanupStrategy {
            return .ok
        }

        if item.isScopedCacheLeaf {
            guard !control.isCancelled, !activeProcessCommands.isEmpty,
                  JunkScopedCleanupRules.cleanableScopedCacheTarget(stdPath, home: home), JunkScopedCleanupRules.ownerIsIdle(stdPath, control: control) else {
                return .skipped(reason: L("缓存归属、物理路径或空闲状态无法确认，已跳过", "Cache ownership, physical path or idle state could not be confirmed"))
            }
            // Re-capture after the bounded descriptor query; an owner may
            // have launched while lsof was scanning descendants.
            let (freshApps, freshCommands) = freshOwners()
            guard !control.isCancelled, !freshCommands.isEmpty,
                  freshApps.matchingRunningAppDisplayName(forTokens: item.runningGuardTokens,
                      activeProcessCommands: freshCommands) == nil,
                  JunkScopedCleanupRules.cleanableScopedCacheTarget(stdPath, home: home) else {
                return .skipped(reason: L("应用状态或缓存路径已变更，已跳过", "Owner state or cache path changed"))
            }
        }

        // 4. POSIX lstat re-validation: must still exist, not have been swapped to a symlink, and match dev/ino/type
        var st = stat()
        guard lstat(stdPath, &st) == 0 else {
            return .skipped(reason: L("目标已不存在", "Target no longer exists"))
        }
        let modeType = st.st_mode & S_IFMT
        let isSymlinkNow = (modeType == S_IFLNK)
        if isSymlinkNow && item.fileIdentity?.isSymlink != true {
            return .skipped(reason: L("目标已变为符号链接，出于安全已跳过", "Target became a symlink; skipped for safety"))
        }
        if let expected = item.fileIdentity {
            let isDirNow = (modeType == S_IFDIR)
            if Int64(st.st_dev) != expected.dev || UInt64(st.st_ino) != expected.ino || isDirNow != expected.isDirectory || isSymlinkNow != expected.isSymlink {
                return .skipped(reason: L("扫描后目标已变更，已跳过以防误删", "Target changed since scan; skipped for safety"))
            }
        }

        // 5. Incomplete download open-file guard (lsof)
        let ext = item.url.pathExtension.lowercased()
        if item.category == .trashAndInstallers && (ext == "download" || ext == "crdownload" || ext == "part") {
            if isFileOpenByAnyProcess(path: stdPath) {
                return .skipped(reason: L("文件正在被进程占用（可能仍在下载），已跳过", "File is currently open by a process; skipped"))
            }
        }

        return .ok
    }

    /// Returns true if any process holds an open file descriptor to `path` (or if `lsof` fails to confirm idle state).
    nonisolated static func isFileOpenByAnyProcess(path: String) -> Bool {
        let lsofPath = "/usr/sbin/lsof"
        guard FileManager.default.isExecutableFile(atPath: lsofPath) else { return true }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: lsofPath)
        proc.arguments = ["-t", "--", path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            // lsof exits 0 with PIDs when open, 1 when not open
            if proc.terminationStatus == 1 {
                return false
            }
            if proc.terminationStatus == 0 {
                return !data.isEmpty
            }
            return true
        } catch {
            return true
        }
    }

    struct PartialTrashResult {
        let deletedCount: Int
        let failedCount: Int
        let freedBytes: Int64
    }

    /// Moves regular files strictly older than `olderThanDays` inside `directoryURL` to Trash without removing the directory itself.
    nonisolated static func cleanOldFiles(
        in directoryURL: URL,
        olderThanDays: Int,
        fm: FileManager,
        control: FileOperationCancellation
    ) -> PartialTrashResult {
        let cutoffSec = Int(Date().timeIntervalSince1970) - max(1, olderThanDays) * 86400
        var deletedCount = 0
        var failedCount = 0
        var freedBytes: Int64 = 0
        var stack: [String] = [directoryURL.standardizedFileURL.path]

        while !stack.isEmpty && !control.isCancelled {
            let current = stack.removeLast()
            guard let dir = opendir(current) else { continue }
            let fd = dirfd(dir)
            while !control.isCancelled, let ent = readdir(dir) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                if ent.pointee.d_type == DT_LNK { continue }
                let fullPath = current == "/" ? "/" + name : current + "/" + name
                var st = stat()
                if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }
                if modeType == S_IFDIR {
                    stack.append(fullPath)
                } else if modeType == S_IFREG {
                    guard st.st_mtimespec.tv_sec < cutoffSec else { continue }
                    guard !isProtectedPath(fullPath) else { continue }
                    let fileBytes = Int64(st.st_blocks) * 512
                    do {
                        try fm.trashItem(at: URL(fileURLWithPath: fullPath), resultingItemURL: nil)
                        deletedCount += 1
                        freedBytes += fileBytes
                    } catch {
                        failedCount += 1
                    }
                }
            }
            closedir(dir)
        }
        return PartialTrashResult(deletedCount: deletedCount, failedCount: failedCount, freedBytes: freedBytes)
    }

    struct FileListTrashResult {
        let deletedCount: Int
        let failedCount: Int
        let skipped: [URL]
        let remaining: [JunkFileListMember]
        let freedBytes: Int64
    }

    /// Verify each member at the action boundary, preserving partial outcomes
    /// and the exact surviving manifest for retry. The parent-age rule is
    /// checked before our first mutation of each Mail attachment folder;
    /// subsequently accept only the post-mutation version we observed.
    nonisolated static func cleanFileList(
        _ members: [JunkFileListMember],
        control: FileOperationCancellation,
        trash: (URL) throws -> Void
    ) -> FileListTrashResult {
        struct ParentVersion: Equatable {
            let device: dev_t
            let inode: ino_t
            let seconds: Int
            let nanos: Int
            init?(_ url: URL) {
                var st = stat()
                guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nil }
                device = st.st_dev; inode = st.st_ino
                seconds = st.st_mtimespec.tv_sec; nanos = st.st_mtimespec.tv_nsec
            }
        }
        var parents: [URL: ParentVersion] = [:]
        var deletedCount = 0
        var failedCount = 0
        var skipped: [URL] = []
        var remaining: [JunkFileListMember] = []
        var freedBytes: Int64 = 0
        for member in members {
            if control.isCancelled { remaining.append(member); continue }
            let path = member.url.path
            let parent = member.url.deletingLastPathComponent()
            var mailSubfolder = false
            if case .mailUntouched(let cutoff, let root) = member.rule, parent.path != root {
                mailSubfolder = true
                guard let current = ParentVersion(parent),
                      (parents[parent].map { $0 == current } ?? (current.seconds < cutoff)) else {
                    skipped.append(member.url); remaining.append(member); continue
                }
                parents[parent] = current
            }
            guard !isProtectedPath(path), !isCloudSyncPath(path), member.matchesCurrentVersion(), !control.isCancelled else {
                skipped.append(member.url); remaining.append(member); continue
            }
            do {
                try trash(member.url)
                deletedCount += 1
                freedBytes += member.allocatedBytes
                if mailSubfolder {
                    let after = ParentVersion(parent)
                    if let previous = parents[parent], let after,
                       previous.device == after.device, previous.inode == after.inode {
                        parents[parent] = after
                    }
                }
            } catch {
                failedCount += 1
                remaining.append(member)
            }
        }
        return .init(deletedCount: deletedCount, failedCount: failedCount, skipped: skipped, remaining: remaining, freedBytes: freedBytes)
    }

    /// Resolves a CLI binary across standard macOS & user-local installation prefixes without relying on interactive shell PATH.
    nonisolated static func resolveCLIBinary(_ name: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
            "\(home)/.local/bin/\(name)",
            "\(home)/.bun/bin/\(name)",
            "\(home)/miniconda3/bin/\(name)",
            "\(home)/anaconda3/bin/\(name)",
            "\(home)/miniforge3/bin/\(name)",
            "\(home)/mambaforge/bin/\(name)",
            "\(home)/micromamba/bin/\(name)",
            "\(home)/.volta/bin/\(name)",
            "\(home)/.asdf/shims/\(name)",
            "\(home)/.local/share/mise/shims/\(name)",
            "\(home)/Library/pnpm/\(name)"
        ]
        let available = candidates.filter { FileManager.default.isExecutableFile(atPath: $0) }
        if name == "docker" {
            return available.first(where: { !URL(fileURLWithPath: $0).resolvingSymlinksInPath().lastPathComponent.lowercased().contains("podman") }) ?? available.first
        }
        return available.first
    }

    struct CLICleanupResult: Sendable {
        let success: Bool
        let summary: String
        let reportedBytes: Int64?
        let cancelled: Bool
    }

    /// Uses exactly the owner operation shown in the read-only preview, with
    /// fresh identity, local scope and inventory verification before execution.
    nonisolated static func runCLICleanupTool(_ tool: JunkCLICleanupTool, expected: JunkCLIPreview?,
                                             binary: String, control: FileOperationCancellation) -> CLICleanupResult {
        guard let expected, expected.canExecute else {
            return .init(success: false, summary: L("没有有效清理预览，请重新扫描", "No valid cleanup preview; rescan"), reportedBytes: nil, cancelled: control.isCancelled)
        }
        let result = JunkCLIPreviewService.execute(tool, binary: binary, expected: expected, control: control)
        return .init(success: result.success, summary: result.summary, reportedBytes: result.reportedBytes, cancelled: result.cancelled)
    }

    /// Returns true if any mounted filesystem is a network volume (`MNT_LOCAL` unset), used to guard `tmutil` from hanging on SMB/NFS.
    nonisolated static func hasMountedNetworkVolume() -> Bool {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return false }
        var stats = Array<Darwin.statfs>(repeating: Darwin.statfs(), count: Int(count))
        let actual = stats.withUnsafeMutableBufferPointer { buf in
            getfsstat(buf.baseAddress, Int32(buf.count * MemoryLayout<Darwin.statfs>.stride), MNT_NOWAIT)
        }
        guard actual > 0 else { return false }
        for i in 0..<Int(actual) {
            if (stats[i].f_flags & UInt32(MNT_LOCAL)) == 0 {
                return true
            }
        }
        return false
    }

    /// Read-only query for local Time Machine APFS snapshots on `/` via `tmutil listlocalsnapshots /`.
    private static func queryLocalAPFSSnapshots() -> [String] {
        if hasMountedNetworkVolume() { return [] }
        let tmutilPath = "/usr/bin/tmutil"
        guard FileManager.default.isExecutableFile(atPath: tmutilPath) else { return [] }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: tmutilPath)
        proc.arguments = ["listlocalsnapshots", "/"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let deadline = DispatchTime.now() + .seconds(2)
            let group = DispatchGroup()
            group.enter()
            var data = Data()
            DispatchQueue.global(qos: .utility).async {
                data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                group.leave()
            }
            if group.wait(timeout: deadline) == .timedOut {
                proc.terminate()
                return []
            }
            guard proc.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8) else { return [] }
            return text.components(separatedBy: .newlines).compactMap { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("com.apple.TimeMachine.") else { return nil }
                return trimmed
            }
        } catch {
            return []
        }
    }

    /// Collects untouched Mail Downloads attachment copies strictly older than `olderThanDays` from both sandbox and legacy paths.
    static func collectUntouchedOldMailDownloadMembers(home: String, olderThanDays: Int) -> [JunkFileListMember] {
        let roots = [
            "\(home)/Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
            "\(home)/Library/Mail Downloads"
        ]
        let cutoffSec = Int(Date().timeIntervalSince1970) - max(1, olderThanDays) * 86400
        var results: [JunkFileListMember] = []
        var seen = Set<String>()

        for root in roots {
            var rootSt = stat()
            guard lstat(root, &rootSt) == 0, (rootSt.st_mode & S_IFMT) == S_IFDIR else { continue }
            // Stack holds (dirPath, isSubfolderInsideRoot, parentDirMtimeSec)
            var stack: [(String, Bool, Int)] = [(root, false, rootSt.st_mtimespec.tv_sec)]
            while !stack.isEmpty {
                let (current, isSub, dirMtime) = stack.removeLast()
                guard let dir = opendir(current) else { continue }
                let fd = dirfd(dir)
                while let ent = readdir(dir) {
                    let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                        ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                    }
                    if name == "." || name == ".." || name == ".DS_Store" { continue }
                    if ent.pointee.d_type == DT_LNK { continue }
                    var st = stat()
                    guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                    let modeType = st.st_mode & S_IFMT
                    if modeType == S_IFLNK { continue }
                    let fullPath = current + "/" + name
                    if modeType == S_IFDIR {
                        stack.append((fullPath, true, st.st_mtimespec.tv_sec))
                    } else if modeType == S_IFREG {
                        // Must be strictly older than cutoff, parent subfolder (if any) unmodified since cutoff, and birth == mtime (untouched copy)
                        guard st.st_mtimespec.tv_sec < cutoffSec else { continue }
                        if isSub && dirMtime >= cutoffSec { continue }
                        let birthSec = st.st_birthtimespec.tv_sec
                        guard birthSec > 0, abs(st.st_mtimespec.tv_sec - birthSec) <= 2 else { continue }
                        if seen.insert(fullPath).inserted,
                           let member = JunkFileListMember(url: URL(fileURLWithPath: fullPath), stat: st,
                               rule: .mailUntouched(cutoff: cutoffSec, root: root)),
                           member.matchesCurrentVersion() {
                            results.append(member)
                        }
                    }
                }
                closedir(dir)
            }
        }
        return results
    }

    private static func measureDirectoryOlderThan(
        path: String,
        olderThanDays: Int,
        control: FileOperationCancellation
    ) -> (bytes: Int64, files: Int) {
        let cutoffSec = Int(Date().timeIntervalSince1970) - max(1, olderThanDays) * 86400
        var totalBytes: Int64 = 0
        var totalFiles = 0
        var seenHardlinks = Set<InodeKey>()
        var stack: [String] = [path]

        while !stack.isEmpty && !control.isCancelled {
            let current = stack.removeLast()
            guard let dir = opendir(current) else { continue }
            let fd = dirfd(dir)
            while !control.isCancelled, let ent = readdir(dir) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                if ent.pointee.d_type == DT_LNK { continue }
                var st = stat()
                if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }
                if modeType == S_IFDIR {
                    stack.append(current == "/" ? "/" + name : current + "/" + name)
                } else if modeType == S_IFREG {
                    guard st.st_mtimespec.tv_sec < cutoffSec else { continue }
                    if st.st_nlink > 1 {
                        let key = InodeKey(dev: st.st_dev, ino: st.st_ino)
                        if !seenHardlinks.insert(key).inserted { continue }
                    }
                    totalBytes += Int64(st.st_blocks) * 512
                    totalFiles += 1
                }
            }
            closedir(dir)
        }
        return (totalBytes, totalFiles)
    }

    private static func measureFileList(members: [JunkFileListMember], control: FileOperationCancellation) -> (bytes: Int64, files: Int) {
        var totalBytes: Int64 = 0
        var totalFiles = 0
        for member in members {
            if control.isCancelled { break }
            totalBytes += member.allocatedBytes
            totalFiles += 1
        }
        return (totalBytes, totalFiles)
    }

    // MARK: - Declarative Candidate Builder

    private static func buildCandidateSpecs(
        cacheDirectory: URL?,
        retiredClaudeOnly: Bool,
        scopedCacheOnly: Bool,
        home: String,
        oldFileDays: Int,
        ignoredPaths: Set<String>,
        runningApps: RunningAppSnapshot,
        control: FileOperationCancellation
    ) -> (specs: [CandidateSpec], skippedRunningApps: [String]) {
        var specs: [CandidateSpec] = []
        var seenPaths = Set<String>()
        var skippedAppSet = Set<String>()
        let activeProcessCommands = cacheDirectory == nil && !retiredClaudeOnly ? captureActiveProcessCommands() : []

        func appendSpec(_ candidate: CandidateSpec) {
            var spec = candidate
            let std = URL(fileURLWithPath: spec.path).standardizedFileURL.path
            let dedupKey = (spec.idOverride ?? std).lowercased()
            guard !ignoredPaths.contains(std), (spec.occupancyOnly || !isProtectedPath(std)) else { return }
            if !spec.runningGuardTokens.isEmpty,
               let runningName = runningApps.matchingRunningAppDisplayName(forTokens: spec.runningGuardTokens, activeProcessCommands: activeProcessCommands) {
                skippedAppSet.insert(runningName)
                if case .runCLICleanup = spec.cleanupStrategyOverride {
                    spec.cliUnavailableReason = L("工具「\(runningName)」正在运行，暂不可清理；结束后重新扫描。", "\(runningName) is active; cleanup disabled. Rescan when it finishes.")
                } else if !spec.occupancyOnly && !spec.scopedCacheLeaf { return }
            }
            guard seenPaths.insert(dedupKey).inserted else { return }
            specs.append(spec)
        }

        func appendGenericCaches(in cachesRoot: String) {
            let lowerExcludedPrefixes = excludedGenericCachePrefixes.map { $0.lowercased() }
            guard !control.isCancelled else { return }
            for childName in listImmediateChildNames(at: cachesRoot) {
                guard !control.isCancelled else { return }
                let lowerChild = childName.lowercased()
                if lowerExcludedPrefixes.contains(where: { lowerChild.hasPrefix($0) || lowerChild == $0 }) {
                    continue
                }
                if lowerChild == "phtphenotype" || lowerChild == "cctclearcutlogger" {
                    continue
                }
                appendSpec(CandidateSpec(
                    category: .appCaches,
                    name: childName,
                    detail: L("用户应用缓存 (~/Library/Caches)", "User app cache (~/Library/Caches)"),
                    path: "\(cachesRoot)/\(childName)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: [childName]
                ))
            }
        }

        func appendClaudeRetiredBinaries() {
            // Native Claude has a verified flat executable layout. Allow only
            // inactive retired binaries, individually reviewed and recoverable.
            for binary in JunkScopedCleanupRules.retiredClaudeBinaries(home: home, control: control) {
                appendSpec(CandidateSpec(category: binary.category, name: binary.name, detail: binary.detail,
                    path: binary.path, safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                    minimumBytes: binary.minimumBytes, runningGuardTokens: [],
                    tagText: binary.occupancyOnly ? L("仅占用", "Allocation") : nil,
                    tagStyle: binary.occupancyOnly ? .info : nil, occupancyOnly: binary.occupancyOnly))
            }
        }

        if retiredClaudeOnly {
            appendClaudeRetiredBinaries()
            return (specs, [])
        }

        if let cacheDirectory {
            appendGenericCaches(in: cacheDirectory.path)
            return (specs, skippedAppSet.sorted())
        }

        // Exact rebuildable cache leaves are review candidates even when
        // the owner is active. Users can select them now and quit the owner
        // before cleaning; the action boundary verifies the current owner
        // and open files. Ambiguous shared containers remain allocation-only.
        let leafCandidates = JunkScopedCleanupRules.cacheLeaves(home: home, control: control)
        for leaf in leafCandidates {
            let ownerActive = runningApps.matchingRunningAppDisplayName(forTokens: leaf.owners,
                activeProcessCommands: activeProcessCommands)
            let needsVerification = ownerActive != nil || activeProcessCommands.isEmpty
            let detail: String
            if leaf.occupancyOnly {
                detail = leaf.detail
            } else if let ownerActive {
                detail = L("扫描时「\(ownerActive)」运行中；可先勾选，退出应用后再清理。保留消息、登录态、数据库与用户文件",
                    "\(ownerActive) was running at scan time; select now, quit the app before cleaning. Messages, sessions, databases and user files retained")
            } else if needsVerification {
                detail = L("可先勾选；执行时核验应用已退出且缓存未占用。无法确认时跳过",
                    "Select now; cleanup verifies the owner is idle and the cache unused. Skips if unverified")
            } else {
                detail = leaf.detail
            }
            appendSpec(CandidateSpec(category: leaf.category, name: leaf.name, detail: detail,
                path: leaf.path, safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                minimumBytes: leaf.minimumBytes, runningGuardTokens: leaf.owners,
                tagText: leaf.occupancyOnly ? L("仅占用", "Allocation") : (needsVerification ? L("退出后清理", "Quit to clean") : L("缓存叶目录", "Cache leaf")),
                tagStyle: needsVerification && !leaf.occupancyOnly ? .active : .info,
                occupancyOnly: leaf.occupancyOnly, scopedCacheLeaf: !leaf.occupancyOnly))
        }
        if scopedCacheOnly { return (specs, skippedAppSet.sorted()) }
        for item in JunkScopedCleanupRules.reviewRoots(home: home, control: control) {
            appendSpec(CandidateSpec(category: item.category, name: item.name, detail: item.detail,
                path: item.path, safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                minimumBytes: item.minimumBytes, runningGuardTokens: [],
                tagText: L("仅占用", "Allocation"), tagStyle: .info, occupancyOnly: true,
                occupancyOldFileRule: item.oldFiles))
        }

        // 1. Browser Caches (cache subdirectories ONLY — never profiles/bookmarks/passwords; skip running browsers)
        let browserTargets: [(name: String, detail: String, relPath: String, guards: [String])] = [
            ("Google Chrome", L("Chrome 浏览器缓存", "Chrome browser cache"), "Library/Caches/Google/Chrome", ["com.google.chrome", "google chrome"]),
            ("Google Chrome Canary", L("Chrome Canary 缓存", "Chrome Canary cache"), "Library/Caches/Google/Chrome Canary", ["com.google.chrome.canary", "google chrome canary"]),
            ("Arc", L("Arc 浏览器缓存", "Arc browser cache"), "Library/Caches/company.thebrowser.Browser", ["company.thebrowser.browser", "arc"]),
            ("Dia", L("Dia 浏览器缓存", "Dia browser cache"), "Library/Caches/company.thebrowser.dia", ["company.thebrowser.dia", "dia"]),
            ("Microsoft Edge", L("Edge 浏览器缓存", "Edge browser cache"), "Library/Caches/Microsoft Edge", ["com.microsoft.edgemac", "microsoft edge"]),
            ("Brave Browser", L("Brave 浏览器缓存", "Brave browser cache"), "Library/Caches/BraveSoftware/Brave-Browser", ["com.brave.browser", "brave browser"]),
            ("Firefox", L("Firefox 浏览器缓存", "Firefox browser cache"), "Library/Caches/Firefox", ["org.mozilla.firefox", "firefox"]),
            ("Vivaldi", L("Vivaldi 浏览器缓存", "Vivaldi browser cache"), "Library/Caches/Vivaldi", ["com.vivaldi.vivaldi", "vivaldi"]),
            ("Opera", L("Opera 浏览器缓存", "Opera browser cache"), "Library/Caches/com.operasoftware.Opera", ["com.operasoftware.opera", "opera"]),
            ("Safari", L("Safari 网页缓存", "Safari web cache"), "Library/Caches/com.apple.Safari", ["com.apple.safari", "safari"]),
            ("Safari WebKit", L("Safari WebKit 缓存", "Safari WebKit cache"), "Library/Containers/com.apple.Safari/Data/Library/Caches", ["com.apple.safari", "safari"])
        ]
        for b in browserTargets {
            appendSpec(CandidateSpec(
                category: .browserCaches,
                name: b.name,
                detail: b.detail,
                path: "\(home)/\(b.relPath)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: b.guards
            ))
        }

        // Chromium-family profile-level deep caches (Code Cache, GPUCache, Dawn/Shader caches, Service Worker CacheStorage — never ScriptCache/Cookies/Bookmarks)
        let chromiumProfileRoots: [(label: String, relRoot: String, guards: [String], includeChromeModels: Bool)] = [
            ("Google Chrome", "Library/Application Support/Google/Chrome", ["com.google.chrome", "google chrome"], true),
            ("Google Chrome Canary", "Library/Application Support/Google/Chrome Canary", ["com.google.chrome.canary", "google chrome canary"], false),
            ("Arc", "Library/Application Support/Arc/User Data", ["company.thebrowser.browser", "arc"], false),
            ("Dia", "Library/Application Support/Dia/User Data", ["company.thebrowser.dia", "dia"], false),
            ("Microsoft Edge", "Library/Application Support/Microsoft Edge", ["com.microsoft.edgemac", "microsoft edge"], false),
            ("Brave Browser", "Library/Application Support/BraveSoftware/Brave-Browser", ["com.brave.browser", "brave browser"], false),
            ("Vivaldi", "Library/Application Support/Vivaldi", ["com.vivaldi.vivaldi", "vivaldi"], false),
            ("BrowserOS", "Library/Application Support/BrowserOS", ["browseros"], false),
            ("Comet", "Library/Application Support/Comet", ["ai.perplexity.comet", "comet"], false),
            ("Helium", "Library/Application Support/net.imput.helium", ["net.imput.helium", "helium"], false),
            ("Yandex Browser", "Library/Application Support/Yandex/YandexBrowser", ["ru.yandex.desktop.yandex-browser", "yandex"], false),
            ("Ardia", "Library/Application Support/Ardia", ["ardia"], false)
        ]
        let chromiumTopLevelCaches: [String] = [
            "ShaderCache",
            "GrShaderCache",
            "GraphiteDawnCache",
            "GPUPersistentCache",
            "component_crx_cache",
            "extensions_crx_cache",
            "Crashpad/completed"
        ]
        let chromiumProfileSubCaches: [String] = [
            "Application Cache",
            "Code Cache",
            "GPUCache",
            "DawnCache",
            "DawnGraphiteCache",
            "DawnWebGPUCache",
            "GrShaderCache",
            "GraphiteDawnCache",
            "Service Worker/CacheStorage"
        ]
        for cb in chromiumProfileRoots {
            let rootPath = "\(home)/\(cb.relRoot)"
            var rootSt = stat()
            guard lstat(rootPath, &rootSt) == 0, (rootSt.st_mode & S_IFMT) == S_IFDIR else { continue }

            for topSub in chromiumTopLevelCaches {
                appendSpec(CandidateSpec(
                    category: .browserCaches,
                    name: "\(cb.label) · \(topSub)",
                    detail: L("浏览器共享着色器/组件缓存（不触碰个人数据）", "Browser shared shader/component cache"),
                    path: "\(rootPath)/\(topSub)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 512 * 1024,
                    runningGuardTokens: cb.guards
                ))
            }
            if cb.includeChromeModels {
                for modelDir in ["OptGuideOnDeviceModel", "OptGuideOnDeviceClassifierModel", "optimization_guide_model_store"] {
                    appendSpec(CandidateSpec(
                        category: .browserCaches,
                        name: "Chrome · \(modelDir)",
                        detail: L("Chrome 端侧 AI 优化模型缓存（按需自动重新下载）", "Chrome on-device AI model cache (re-downloaded on demand)"),
                        path: "\(rootPath)/\(modelDir)",
                        safety: .safe,
                        defaultSelected: true,
                        emptiesContentsDirectly: false,
                        minimumBytes: 5 * 1024 * 1024,
                        runningGuardTokens: cb.guards
                    ))
                }
            }
            for childName in listImmediateChildNames(at: rootPath) {
                let isProfileDir = (childName == "Default" || childName == "Guest Profile" || childName == "System Profile" || childName.hasPrefix("Profile "))
                guard isProfileDir else { continue }
                let profilePath = "\(rootPath)/\(childName)"
                for subCache in chromiumProfileSubCaches {
                    appendSpec(CandidateSpec(
                        category: .browserCaches,
                        name: "\(cb.label) (\(childName)) · \(subCache)",
                        detail: L("浏览器配置深层缓存（不触碰书签、密码、Cookie 与扩展脚本）", "Browser profile deep cache (bookmarks, passwords, cookies & ScriptCache untouched)"),
                        path: "\(profilePath)/\(subCache)",
                        safety: .safe,
                        defaultSelected: true,
                        emptiesContentsDirectly: false,
                        minimumBytes: 512 * 1024,
                        runningGuardTokens: cb.guards
                    ))
                }
            }
        }

        // Firefox profile cache2 & GoogleUpdater CRX cache
        let firefoxProfilesRoot = "\(home)/Library/Application Support/Firefox/Profiles"
        for profName in listImmediateChildNames(at: firefoxProfilesRoot) {
            appendSpec(CandidateSpec(
                category: .browserCaches,
                name: "Firefox (\(profName)) · cache2",
                detail: L("Firefox 配置深层网页缓存", "Firefox profile web cache"),
                path: "\(firefoxProfilesRoot)/\(profName)/cache2",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 512 * 1024,
                runningGuardTokens: ["org.mozilla.firefox", "firefox"]
            ))
        }
        appendSpec(CandidateSpec(
            category: .browserCaches,
            name: "GoogleUpdater · crx_cache",
            detail: L("Google 更新组件下载缓存", "GoogleUpdater CRX download cache"),
            path: "\(home)/Library/Application Support/Google/GoogleUpdater/crx_cache",
            safety: .safe,
            defaultSelected: true,
            emptiesContentsDirectly: false,
            minimumBytes: 512 * 1024,
            runningGuardTokens: ["com.google.chrome", "google chrome"]
        ))
        appendSpec(CandidateSpec(
            category: .browserCaches,
            name: "EdgeUpdater · crx_cache",
            detail: L("Edge 更新组件下载缓存", "EdgeUpdater CRX download cache"),
            path: "\(home)/Library/Application Support/Microsoft/EdgeUpdater/crx_cache",
            safety: .safe,
            defaultSelected: true,
            emptiesContentsDirectly: false,
            minimumBytes: 512 * 1024,
            runningGuardTokens: ["com.microsoft.edgemac", "microsoft edge"]
        ))
        let zenProfilesRoot = "\(home)/Library/Application Support/zen/Profiles"
        for profName in listImmediateChildNames(at: zenProfilesRoot) {
            appendSpec(CandidateSpec(
                category: .browserCaches,
                name: "Zen Browser (\(profName)) · cache2",
                detail: L("Zen 浏览器配置深层网页缓存", "Zen Browser profile web cache"),
                path: "\(zenProfilesRoot)/\(profName)/cache2",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 512 * 1024,
                runningGuardTokens: ["app.zen-browser.zen", "zen"]
            ))
        }

        // Browser old framework versions (keep Current AND any staged version newer than Current)
        let browserFrameworks: [(appName: String, fwPath: String, guards: [String])] = [
            ("Microsoft Edge", "/Applications/Microsoft Edge.app/Contents/Frameworks/Microsoft Edge Framework.framework/Versions", ["com.microsoft.edgemac", "microsoft edge"]),
            ("Google Chrome", "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions", ["com.google.chrome", "google chrome"]),
            ("Brave Browser", "/Applications/Brave Browser.app/Contents/Frameworks/Brave Browser Framework.framework/Versions", ["com.brave.browser", "brave browser"])
        ]
        for bf in browserFrameworks {
            let currentLink = "\(bf.fwPath)/Current"
            guard let resolvedCurrent = try? FileManager.default.destinationOfSymbolicLink(atPath: currentLink) else { continue }
            let currentVersionName = (resolvedCurrent as NSString).lastPathComponent
            let currentPath = "\(bf.fwPath)/\(currentVersionName)"
            var currentSt = stat()
            guard lstat(currentPath, &currentSt) == 0, (currentSt.st_mode & S_IFMT) == S_IFDIR else { continue }
            let currentMtime = currentSt.st_mtimespec.tv_sec

            // Identify any staged auto-update version newer than Current so it is preserved
            var newestStagedName: String?
            var newestMtime = currentMtime
            let entries = listImmediateChildEntries(at: bf.fwPath)
            for entry in entries where entry.isDirectory && !entry.isSymlink && entry.name != "Current" {
                if entry.mtimeSec > newestMtime {
                    newestMtime = entry.mtimeSec
                    newestStagedName = entry.name
                }
            }

            for entry in entries where entry.isDirectory && !entry.isSymlink {
                let verName = entry.name
                if verName == "Current" || verName == currentVersionName || verName == newestStagedName { continue }
                appendSpec(CandidateSpec(
                    category: .browserCaches,
                    name: "\(bf.appName) \(L("旧版本", "Old Version")) \(verName)",
                    detail: L("浏览器更新后残留的旧版本框架目录（已保留当前与待生效版本）", "Leftover old browser framework version (active & staged kept)"),
                    path: "\(bf.fwPath)/\(verName)",
                    safety: .review,
                    defaultSelected: false,
                    emptiesContentsDirectly: false,
                    minimumBytes: 5 * 1024 * 1024,
                    runningGuardTokens: bf.guards
                ))
            }
        }

        // 2. Developer Tool Caches (aligned with Mole dev.sh)
        let devTargets: [(name: String, detail: String, relPath: String, safety: JunkSafetyLevel, defaultSelected: Bool, guards: [String])] = [
            // Xcode & Apple
            ("Xcode DerivedData", L("Xcode 编译中间产物（清理后需重新全量编译）", "Xcode build intermediates (requires full rebuild)"), "Library/Developer/Xcode/DerivedData", .safe, false, ["com.apple.dt.xcode", "xcode", "xcodebuild", "swift-frontend", "sourcekit-lsp"]),
            ("Xcode Previews Cache", L("SwiftUI 预览缓存", "SwiftUI Previews cache"), "Library/Developer/Xcode/UserData/Previews", .safe, true, ["com.apple.dt.xcode", "xcode", "xcodebuild"]),
            ("Xcode IB Support", L("Interface Builder 缓存", "Interface Builder cache"), "Library/Developer/Xcode/UserData/IB Support", .safe, true, ["com.apple.dt.xcode", "xcode", "xcodebuild"]),
            ("CoreSimulator Caches", L("iOS 模拟器运行时缓存", "iOS Simulator runtime caches"), "Library/Developer/CoreSimulator/Caches", .safe, true, ["com.apple.dt.xcode", "com.apple.iphonesimulator", "simulator"]),
            ("XCTest Devices", L("XCTest 临时测试设备数据", "XCTest temporary device data"), "Library/Developer/XCTestDevices", .safe, true, ["com.apple.dt.xcode", "xcode", "xcodebuild"]),
            ("Xcode iOS DeviceSupport", L("旧版 iOS 真机调试符号（连接真机会自动重建）", "Old iOS device debug symbols"), "Library/Developer/Xcode/iOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode macOS DeviceSupport", L("旧版 macOS 调试符号", "Old macOS device debug symbols"), "Library/Developer/Xcode/macOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode watchOS DeviceSupport", L("旧版 watchOS 调试符号", "Old watchOS device debug symbols"), "Library/Developer/Xcode/watchOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode tvOS DeviceSupport", L("旧版 tvOS 调试符号", "Old tvOS device debug symbols"), "Library/Developer/Xcode/tvOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode visionOS DeviceSupport", L("旧版 visionOS 调试符号", "Old visionOS device debug symbols"), "Library/Developer/Xcode/visionOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode Archives", L("历史打包归档（如已上传可清理）", "Past app build archives"), "Library/Developer/Xcode/Archives", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("CocoaPods Cache", L("CocoaPods 下载缓存", "CocoaPods pod cache"), "Library/Caches/CocoaPods", .safe, true, []),
            ("SwiftPM Cache", L("Swift Package Manager 缓存", "SwiftPM repository cache"), "Library/Caches/org.swift.swiftpm", .safe, true, ["swift-build", "swift-package"]),
            ("SwiftPM CLI Cache", L("SwiftPM ~/.cache 缓存", "SwiftPM ~/.cache directory"), ".cache/swift-package-manager", .safe, true, ["swift-build", "swift-package"]),

            // Homebrew
            ("Homebrew Downloads", L("Homebrew 已下载的安装包（清理后重装需重新下载；旧版本由 brew cleanup 管理）", "Downloaded Homebrew bottles; old versions are handled by brew cleanup"), "Library/Caches/Homebrew/downloads", .safe, false, ["brew"]),

            // Node / Frontend (pnpm/dlx is protected and handled separately below)
            ("npm Cache", L("npm 包下载缓存（清理后离线安装需重新拉取）", "npm package download cache"), ".npm/_cacache", .safe, false, []),
            ("npm Prebuilds", L("npm 预编译二进制缓存", "npm prebuilt binaries cache"), ".npm/_prebuilds", .safe, true, []),
            ("npm Logs", L("npm 调试日志", "npm debug logs"), ".npm/_logs", .safe, true, []),
            ("tnpm Cache", L("tnpm 包下载缓存", "tnpm package cache"), ".tnpm/_cacache", .safe, true, []),
            ("tnpm Logs", L("tnpm 调试日志", "tnpm debug logs"), ".tnpm/_logs", .safe, true, []),
            ("Yarn Cache", L("Yarn 包缓存", "Yarn package cache"), "Library/Caches/Yarn", .safe, true, []),
            ("TypeScript Cache", L("TypeScript 编译器缓存", "TypeScript compiler cache"), "Library/Caches/typescript", .safe, true, []),
            ("TypeScript ~/.cache", L("TypeScript ~/.cache 缓存", "TypeScript ~/.cache"), ".cache/typescript", .safe, true, []),
            ("Electron Cache", L("Electron 二进制下载缓存", "Electron download cache"), ".cache/electron", .safe, true, []),
            ("node-gyp Cache", L("node-gyp 编译头文件缓存", "node-gyp headers cache"), ".cache/node-gyp", .safe, true, []),
            ("node-gyp Legacy Cache", L("node-gyp 旧版缓存", "node-gyp legacy cache"), ".node-gyp", .safe, true, []),
            ("Turbo Cache", L("Turborepo 本地构建缓存", "Turborepo local cache"), ".turbo/cache", .safe, true, []),
            ("Vite Cache", L("Vite 全局缓存", "Vite global cache"), ".vite/cache", .safe, true, []),
            ("Vite ~/.cache", L("Vite ~/.cache 缓存", "Vite ~/.cache"), ".cache/vite", .safe, true, []),
            ("Webpack Cache", L("Webpack 持久化缓存", "Webpack persistent cache"), ".cache/webpack", .safe, true, []),
            ("Parcel Cache", L("Parcel 打包缓存", "Parcel bundler cache"), ".parcel-cache", .safe, true, []),
            ("ESLint Cache", L("ESLint 校验缓存", "ESLint cache"), ".cache/eslint", .safe, true, []),
            ("Prettier Cache", L("Prettier 格式化缓存", "Prettier cache"), ".cache/prettier", .safe, true, []),

            // Python (never touch pypoetry/virtualenvs!)
            ("pip Cache", L("Python pip 下载缓存（清理后安装需重新下载）", "Python pip wheel cache"), "Library/Caches/pip", .safe, false, []),
            ("pyenv Cache", L("pyenv Python 安装包缓存", "pyenv download cache"), ".pyenv/cache", .safe, true, []),
            ("Poetry Cache", L("Poetry 包下载缓存（不触碰虚拟环境）", "Poetry cache (virtualenvs protected)"), ".cache/poetry", .safe, true, []),
            ("Poetry Artifacts", L("Poetry 制品缓存（不触碰虚拟环境）", "Poetry artifacts cache"), "Library/Caches/pypoetry/artifacts", .safe, true, []),
            ("Poetry Library Cache", L("Poetry 元数据缓存（不触碰虚拟环境）", "Poetry Library cache"), "Library/Caches/pypoetry/cache", .safe, true, []),
            ("PDM HTTP Cache", L("PDM HTTP 缓存", "PDM HTTP cache"), "Library/Caches/pdm/http", .safe, true, []),
            ("PDM Wheels Cache", L("PDM Wheel 缓存", "PDM wheels cache"), "Library/Caches/pdm/wheels", .safe, true, []),
            ("PDM Hashes Cache", L("PDM 哈希缓存", "PDM hashes cache"), "Library/Caches/pdm/hashes", .safe, true, []),
            ("PDM Metadata Cache", L("PDM 元数据缓存", "PDM metadata cache"), "Library/Caches/pdm/metadata", .safe, true, []),
            ("Ruff Cache", L("Python Ruff 检查缓存", "Python Ruff linter cache"), ".cache/ruff", .safe, true, []),
            ("Mypy Cache", L("Python Mypy 类型检查缓存", "Python Mypy type-check cache"), ".cache/mypy", .safe, true, []),
            ("Pytest Cache", L("Pytest 全局缓存", "Pytest global cache"), ".pytest_cache", .safe, true, []),

            // Rust (strictly protect .cargo/bin, registry/src, registry/index, .rustup/toolchains)
            ("Rust Cargo Cache", L("Cargo crate 下载包缓存（不影响已安装工具链与二进制）", "Cargo crate download cache (bins & toolchains safe)"), ".cargo/registry/cache", .safe, false, ["cargo", "rustc"]),
            ("Rustup Downloads", L("Rustup 工具链安装包下载缓存", "Rustup download cache"), ".rustup/downloads", .safe, true, ["rustup", "cargo"]),

            // Go
            ("gopls Cache", L("Go 语言服务器索引缓存", "gopls language server cache"), "Library/Caches/gopls", .safe, true, []),

            // Ruby / PHP / .NET / Dart / C++ / Zig / Bazel / Mise
            ("rbenv Cache", L("rbenv Ruby 安装包缓存", "rbenv download cache"), ".rbenv/cache", .safe, true, []),
            ("Ruby Gem Specs", L("RubyGems 索引缓存", "RubyGems spec cache"), ".gem/specs", .safe, true, []),
            ("Bundler Cache", L("Ruby Bundler 缓存", "Ruby Bundler cache"), ".bundle/cache", .safe, true, []),
            ("Composer Cache", L("PHP Composer 缓存", "PHP Composer cache"), ".composer/cache", .safe, true, []),
            ("Composer Library Cache", L("PHP Composer Library 缓存", "PHP Composer Library cache"), "Library/Caches/composer", .safe, true, []),
            ("NuGet HTTP Cache", L(".NET NuGet HTTP 缓存", ".NET NuGet HTTP cache"), ".local/share/NuGet/http-cache", .safe, true, []),
            ("NuGet Plugin Cache", L(".NET NuGet 插件缓存", ".NET NuGet plugin cache"), ".local/share/NuGet/plugin-cache", .safe, true, []),
            ("NuGet v3 Cache", L(".NET NuGet v3 缓存", ".NET NuGet v3 cache"), ".local/share/NuGet/v3-cache", .safe, true, []),
            ("Dart Analysis Cache", L("Dart 语言分析器缓存", "Dart analysis driver cache"), ".dartServer/.analysis-driver", .safe, true, []),
            ("Bazel Cache", L("Bazel 构建缓存", "Bazel build cache"), ".cache/bazel", .safe, true, []),
            ("Zig Cache", L("Zig 编译缓存", "Zig compiler cache"), ".cache/zig", .safe, true, []),
            ("Mise Cache", L("Mise 版本管理器缓存", "Mise tool manager cache"), "Library/Caches/mise", .safe, true, []),
            ("Terraform Cache", L("Terraform 插件缓存", "Terraform plugin cache"), ".cache/terraform", .safe, true, []),
            ("Sonar Cache", L("SonarQube 扫描缓存", "SonarQube scanner cache"), ".sonar/cache", .safe, true, []),

            // Cloud / Containers / Mobile / Java
            ("GitHub CLI Cache", L("gh CLI 缓存", "GitHub CLI cache"), ".cache/gh", .safe, true, []),
            ("kubectl Discovery Cache", L("Kubernetes API 发现缓存（不触碰 kubeconfig）", "kubectl discovery cache (kubeconfig safe)"), ".kube/cache/discovery", .safe, true, []),
            ("kubectl HTTP Cache", L("Kubernetes HTTP 缓存（不触碰 kubeconfig）", "kubectl HTTP cache (kubeconfig safe)"), ".kube/cache/http", .safe, true, []),
            ("gcloud Logs", L("Google Cloud CLI 日志", "Google Cloud CLI logs"), ".config/gcloud/logs", .safe, true, []),
            ("Azure CLI Logs", L("Azure CLI 运行日志", "Azure CLI logs"), ".azure/logs", .safe, true, []),
            ("Docker BuildX Cache", L("Docker BuildX 本地构建缓存（清理后镜像需重构建）", "Docker BuildX build cache"), ".docker/buildx/cache", .safe, false, ["docker", "com.docker.docker"]),
            ("Android Build Cache", L("Android 构建缓存", "Android build cache"), ".android/build-cache", .safe, true, []),
            ("Android Cache", L("Android SDK 临时缓存", "Android SDK temp cache"), ".android/cache", .safe, true, []),
            ("Expo Go Cache", L("Expo Go 下载缓存", "Expo Go download cache"), ".expo/expo-go", .safe, true, []),
            ("Expo Native Modules Cache", L("Expo 原生模块缓存", "Expo native modules cache"), ".expo/native-modules-cache", .safe, true, []),
            ("Expo Template Cache", L("Expo 模板与版本缓存", "Expo template cache"), ".expo/template-cache", .safe, true, []),
            ("JetBrains Caches", L("JetBrains IDE 索引与临时缓存（清理后需重建项目索引）", "JetBrains IDE caches (re-indexing required)"), "Library/Caches/JetBrains", .safe, false, ["com.jetbrains.intellij", "com.jetbrains.pycharm", "com.jetbrains.goland", "com.jetbrains.webstorm", "com.jetbrains.clion", "com.jetbrains.rider", "com.jetbrains.phpstorm", "com.jetbrains.rubymine", "com.jetbrains.datagrip", "com.jetbrains.fleet", "com.google.android.studio", "clion", "rider", "phpstorm", "rubymine", "datagrip", "fleet", "androidstudio"]),
            ("Gradle Caches", L("Gradle 依赖与构建缓存（清理后首次构建需重新下载）", "Gradle dependency & build caches"), ".gradle/caches", .review, false, []),
            ("Maven Repository", L("Maven 本地依赖仓库（清理后首次构建需重新拉取）", "Maven local repository"), ".m2/repository", .review, false, [])
        ]
        for d in devTargets {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: d.name,
                detail: d.detail,
                path: "\(home)/\(d.relPath)",
                safety: d.safety,
                defaultSelected: d.defaultSelected,
                emptiesContentsDirectly: false,
                minimumBytes: 64 * 1024,
                runningGuardTokens: d.guards
            ))
        }

        // pnpm cache subdirectories (explicitly skip `dlx` so globally invoked pnpm dlx packages stay intact)
        let pnpmCachesDir = "\(home)/Library/Caches/pnpm"
        for childName in listImmediateChildNames(at: pnpmCachesDir) where childName.lowercased() != "dlx" {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: "pnpm Cache · \(childName)",
                detail: L("pnpm 缓存子目录（已保护 pnpm/dlx）", "pnpm cache subdir (pnpm/dlx protected)"),
                path: "\(pnpmCachesDir)/\(childName)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: ["pnpm"]
            ))
        }

        // PyInstaller bincache* directories
        let pyinstallerDir = "\(home)/Library/Application Support/pyinstaller"
        for childName in listImmediateChildNames(at: pyinstallerDir) where childName.hasPrefix("bincache") {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: "PyInstaller · \(childName)",
                detail: L("PyInstaller 二进制缓存", "PyInstaller binary cache"),
                path: "\(pyinstallerDir)/\(childName)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: []
            ))
        }

        // Additional P2 Developer Tools, API/DB GUI Tools & Virtualization (Mole dev.sh parity)
        let extraDevTargets: [(name: String, detail: String, relPath: String, safety: JunkSafetyLevel, defaultSelected: Bool, guards: [String])] = [
            ("Go Module Cache (GOMODCACHE)", L("Go 模块下载缓存（清理后拉取依赖需重新下载）", "Go module download cache"), "go/pkg/mod/cache/download", .review, false, ["go"]),
            ("Deno Cache", L("Deno 模块与编译缓存", "Deno module & compile cache"), "Library/Caches/deno", .safe, false, ["deno"]),
            ("Clang Module Cache", L("Xcode/Clang 模块预编译缓存", "Clang module precompiled cache"), "Library/Developer/Xcode/DerivedData/ModuleCache.noindex", .safe, true, ["com.apple.dt.xcode", "xcode", "clang", "clangd"]),
            ("Xcode Documentation Cache", L("Xcode 文档索引缓存", "Xcode documentation cache"), "Library/Developer/Xcode/DocumentationCache", .safe, true, ["com.apple.dt.xcode", "xcode"]),
            ("Tart VM Cache", L("Tart 虚拟机镜像缓存", "Tart VM image cache"), ".tart/cache", .review, false, ["tart"]),
            ("Micromamba Cache", L("Micromamba 缓存目录", "Micromamba cache"), "Library/Caches/mamba", .safe, false, ["micromamba", "mamba"]),
            ("Sublime Text Cache", L("Sublime Text 索引缓存", "Sublime Text cache"), "Library/Caches/com.sublimetext.4", .safe, true, ["com.sublimetext.4", "sublime text"]),
            ("Zed Editor Cache", L("Zed 编辑器缓存", "Zed editor cache"), "Library/Caches/dev.zed.Zed", .safe, true, ["dev.zed.zed", "zed"]),
            ("Insomnia Cache", L("Insomnia API 工具缓存", "Insomnia cache"), "Library/Application Support/Insomnia/Cache", .safe, true, ["com.insomnia.app", "insomnia"]),
            ("Insomnia Code Cache", L("Insomnia 代码缓存", "Insomnia code cache"), "Library/Application Support/Insomnia/Code Cache", .safe, true, ["com.insomnia.app", "insomnia"]),
            ("TablePlus Cache", L("TablePlus 数据库工具缓存", "TablePlus cache"), "Library/Caches/com.tinyapp.TablePlus", .safe, true, ["com.tinyapp.tableplus", "tableplus"]),
            ("Charles Proxy Cache", L("Charles 抓包工具缓存", "Charles cache"), "Library/Caches/com.xk72.charles", .safe, true, ["com.xk72.charles", "charles"]),
            ("Proxyman Cache", L("Proxyman 抓包工具缓存", "Proxyman cache"), "Library/Caches/com.proxyman.NSProxy", .safe, true, ["com.proxyman.nsproxy", "proxyman"]),
            ("Sequel Ace Cache", L("Sequel Ace 数据库缓存", "Sequel Ace cache"), "Library/Containers/com.sequel-ace.sequel-ace/Data/Library/Caches", .safe, true, ["com.sequel-ace.sequel-ace", "sequel ace"]),
            ("pre-commit Cache", L("pre-commit Git 钩子环境缓存", "pre-commit hook cache"), ".cache/pre-commit", .review, false, []),
            ("oh-my-zsh Cache", L("oh-my-zsh 补全与插件缓存", "oh-my-zsh cache"), ".oh-my-zsh/cache", .safe, true, []),
            ("curl Cache", L("curl 下载缓存", "curl cache"), ".cache/curl", .safe, true, []),
            ("Hex Cache (Elixir)", L("Elixir Hex 包缓存", "Elixir Hex package cache"), ".hex/cache", .safe, true, []),
            ("opam Download Cache", L("OCaml opam 下载缓存", "OCaml opam download cache"), ".opam/download-cache", .safe, true, []),
            ("CPAN Sources Cache", L("Perl CPAN 源码缓存", "Perl CPAN sources cache"), ".cpan/sources", .safe, true, []),
            ("Arduino Staging Cache", L("Arduino IDE 下载暂存包", "Arduino staging packages"), "Library/Arduino15/staging", .safe, true, ["arduino"]),
            ("SentryCrash Cache", L("Sentry 崩溃临时缓存", "SentryCrash cache"), "Library/Caches/SentryCrash", .safe, true, []),
            ("KSCrash Cache", L("KSCrash 崩溃临时缓存", "KSCrash cache"), "Library/Caches/KSCrash", .safe, true, [])
        ]
        for d in extraDevTargets {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: d.name,
                detail: d.detail,
                path: "\(home)/\(d.relPath)",
                safety: d.safety,
                defaultSelected: d.defaultSelected,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: d.guards
            ))
        }

        // Postman partition caches
        let postmanPartitions = "\(home)/Library/Application Support/Postman/Partitions"
        for partName in listImmediateChildNames(at: postmanPartitions) {
            for sub in ["Cache", "Code Cache", "GPUCache"] {
                appendSpec(CandidateSpec(
                    category: .developerCaches,
                    name: "Postman (\(partName)) · \(sub)",
                    detail: L("Postman 分区缓存", "Postman partition cache"),
                    path: "\(postmanPartitions)/\(partName)/\(sub)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: ["com.postmanlabs.mac", "postman"]
                ))
            }
        }

        // JetBrains Toolbox old IDE versions (keep newest per IDE channel)
        let jbToolboxApps = "\(home)/Library/Application Support/JetBrains/Toolbox/apps"
        for ideName in listImmediateChildNames(at: jbToolboxApps) {
            let idePath = "\(jbToolboxApps)/\(ideName)"
            for chName in listImmediateChildNames(at: idePath) where chName.hasPrefix("ch-") {
                let chPath = "\(idePath)/\(chName)"
                for oldVerPath in findStaleVersionedReleases(versionsDir: chPath, activeSymlink: nil) {
                    let verName = (oldVerPath as NSString).lastPathComponent
                    appendSpec(CandidateSpec(
                        category: .developerCaches,
                        name: "JetBrains \(ideName) \(L("旧版本", "Old Version")) \(verName)",
                        detail: L("JetBrains Toolbox 保留的其他版本；需用 Toolbox 管理，不能直接清理", "Other JetBrains Toolbox version; manage with Toolbox, not direct cleanup"),
                        path: oldVerPath,
                        safety: .review,
                        defaultSelected: false,
                        emptiesContentsDirectly: false,
                        minimumBytes: 50 * 1024 * 1024,
                        runningGuardTokens: ["com.jetbrains.toolbox", ideName.lowercased()],
                        tagText: L("仅占用", "Allocation"), tagStyle: .info, occupancyOnly: true
                    ))
                }
            }
        }

        // Homebrew service logs (7-day retention) & CLI cleanup tasks (review-only, unchecked)
        for brewPrefix in ["/opt/homebrew", "/usr/local"] {
            let brewLogDir = "\(brewPrefix)/var/log"
            var st = stat()
            if lstat(brewLogDir, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
                appendSpec(CandidateSpec(
                    category: .systemLogs,
                    name: "Homebrew Service Logs (\(brewPrefix))",
                    detail: L("Homebrew 服务日志（仅清理 \(logRetentionDays) 天前旧日志）", "Homebrew service logs (only older than \(logRetentionDays)d)"),
                    path: brewLogDir,
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 128 * 1024,
                    runningGuardTokens: [],
                    olderThanDays: logRetentionDays
                ))
            }
        }
        if let brewBin = resolveCLIBinary("brew") {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: L("Homebrew 旧版本与缓存 (cleanup)", "Homebrew Old Versions & Cache (cleanup)"),
                detail: L("预览并清理 30 天以上旧版本及缓存", "Preview and clean old versions and cache older than 30 days"),
                path: brewBin,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 0,
                runningGuardTokens: ["brew"],
                tagText: "CLI",
                tagStyle: .info,
                cleanupStrategyOverride: .runCLICleanup(tool: .homebrewCleanup),
                idOverride: "cli::homebrew-cleanup"
            ))
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: L("Homebrew 孤立依赖 (autoremove)", "Homebrew Unneeded Dependencies (autoremove)"),
                detail: L("仅卸载 Homebrew 官方预览确认的无依赖引用公式", "Only uninstall unneeded formulae reported by Homebrew dry-run"),
                path: brewBin, safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                minimumBytes: 0, runningGuardTokens: ["brew"], tagText: "CLI", tagStyle: .info,
                cleanupStrategyOverride: .runCLICleanup(tool: .homebrewAutoremove),
                idOverride: "cli::homebrew-autoremove"
            ))
        }
        if let dockerBin = resolveCLIBinary("docker") {
            let podmanAlias = URL(fileURLWithPath: dockerBin).resolvingSymlinksInPath().lastPathComponent.lowercased().contains("podman")
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: L("Docker 构建缓存清理 (>7 天)", "Docker Build Cache Prune (>7d)"),
                detail: L("本地 context 专属 builder，预览超过 7 天的可回收记录", "Context-owned local builder; preview reclaimable records older than 7 days"),
                path: dockerBin,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 0,
                runningGuardTokens: [],
                tagText: "CLI",
                tagStyle: .info,
                cleanupStrategyOverride: .runCLICleanup(tool: .dockerBuilderPrune),
                idOverride: "cli::docker-builder-prune"
            ))
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: podmanAlias ? L("Podman 悬空镜像清理 (image prune)", "Podman Dangling Images Prune") : L("Docker 悬空镜像清理 (image prune)", "Docker Dangling Images Prune"),
                detail: podmanAlias ? L("仅清理已验证本机 Podman 虚拟机内无引用的悬空镜像", "Only unused dangling images in the verified local Podman machine") : L("运行 Docker 原生命令清理无标签悬空镜像（仅限本地 context）", "Owner prune for untagged dangling images (local context only)"),
                path: dockerBin,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 0,
                runningGuardTokens: [],
                tagText: "CLI",
                tagStyle: .info,
                cleanupStrategyOverride: .runCLICleanup(tool: podmanAlias ? .podmanImagePrune : .dockerImagePrune),
                idOverride: podmanAlias ? "cli::podman-image-prune" : "cli::docker-image-prune"
            ))
        }
        if let condaBin = resolveCLIBinary("conda") {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: L("Conda 索引与压缩包清理 (conda clean)", "Conda Cache Clean (conda clean)"),
                detail: L("运行 conda clean --yes --index-cache --tarballs --logfiles（不触碰虚拟环境）", "Runs conda clean --index-cache --tarballs --logfiles"),
                path: condaBin,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 0,
                runningGuardTokens: ["conda"],
                tagText: "CLI",
                tagStyle: .info,
                cleanupStrategyOverride: .runCLICleanup(tool: .condaClean),
                idOverride: "cli::conda-clean"
            ))
        }
        if let mmBin = resolveCLIBinary("micromamba") {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: L("Micromamba 索引与压缩包清理", "Micromamba Cache Clean"),
                detail: L("运行 micromamba clean --yes --index-cache --tarballs", "Runs micromamba clean --index-cache --tarballs"),
                path: mmBin,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 0,
                runningGuardTokens: ["micromamba", "mamba"],
                tagText: "CLI",
                tagStyle: .info,
                cleanupStrategyOverride: .runCLICleanup(tool: .micromambaClean),
                idOverride: "cli::micromamba-clean"
            ))
        }
        if let pnpmBin = resolveCLIBinary("pnpm") {
            appendSpec(CandidateSpec(
                category: .developerCaches,
                name: L("pnpm 存储修剪 (pnpm store prune)", "pnpm Store Prune"),
                detail: L("运行 pnpm store prune 清理未被引用的全局包硬链接", "Runs pnpm store prune to remove unreferenced packages"),
                path: pnpmBin,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 0,
                runningGuardTokens: ["pnpm"],
                tagText: "CLI",
                tagStyle: .info,
                cleanupStrategyOverride: .runCLICleanup(tool: .pnpmStorePrune),
                idOverride: "cli::pnpm-store-prune"
            ))
        }

        let ownerCacheTools: [(String, JunkCLICleanupTool)] = [
            ("uv", .uvCachePrune), ("bun", .bunCacheRemove), ("go", .goBuildCacheClean),
            ("corepack", .corepackCacheClean)
        ]
        for (name, tool) in ownerCacheTools {
            guard let binary = resolveCLIBinary(name) else {
                let paths: [String]
                switch tool {
                case .uvCachePrune: paths = [".cache/uv", "Library/Caches/uv"]
                case .bunCacheRemove: paths = [".bun/install/cache", ".cache/bun", "Library/Caches/bun"]
                case .goBuildCacheClean: paths = ["Library/Caches/go-build", ".cache/go-build"]
                case .corepackCacheClean: paths = [".cache/node/corepack", "Library/Caches/node/corepack"]
                default: paths = []
                }
                for rel in paths {
                    let path = home + "/" + rel
                    guard JunkScopedCleanupRules.physical(path, inside: home) else { continue }
                    appendSpec(CandidateSpec(category: .developerCaches, name: name + " · " + L("遗留缓存", "Retained cache"),
                        detail: L("未找到所属工具，只展示现有标准缓存路径占用，不能直接删除", "Owner executable not found; standard-cache allocation only, never delete directly"),
                        path: path, safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                        minimumBytes: 128 * 1024, runningGuardTokens: [], tagText: L("仅占用", "Allocation"),
                        tagStyle: .info, occupancyOnly: true))
                }
                continue
            }
            appendSpec(CandidateSpec(category: .developerCaches, name: tool.displayName,
                detail: L("由工具本身识别本地缓存根并执行；仅展示占用上限", "Owner tool resolves its own local cache root; allocation upper bound only"),
                path: binary, safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                minimumBytes: 0, runningGuardTokens: [name] + (tool == .uvCachePrune ? ["uvx"] : []),
                tagText: "CLI", tagStyle: .info, cleanupStrategyOverride: .runCLICleanup(tool: tool),
                idOverride: "cli::" + tool.rawValue))
        }

        // Owner tool only for explicitly unavailable devices. Keep installed
        // simulator data and runtime image folders as read-only inventory.
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun"),
           FileManager.default.fileExists(atPath: home + "/Library/Developer/CoreSimulator/Devices") {
            for tool in [JunkCLICleanupTool.simulatorDeleteUnavailable, .simulatorRuntimeInventory] {
                appendSpec(CandidateSpec(category: .largeCaches, name: tool.displayName,
                    detail: L("Xcode 原生清单与可用状态；只允许不可用设备清理", "Xcode owner inventory and availability; only unavailable devices may be removed"),
                    path: "/usr/bin/xcrun", safety: .review, defaultSelected: false, emptiesContentsDirectly: false,
                    minimumBytes: 0,
                    runningGuardTokens: tool == .simulatorRuntimeInventory ? [] : ["xcode", "xcodebuild", "simulator", "swift-frontend"],
                    tagText: "CLI", tagStyle: .info, cleanupStrategyOverride: .runCLICleanup(tool: tool),
                    idOverride: "cli::" + tool.rawValue))
            }
        }

        // 3. Project Build Artifacts (Mole Purge — integrated as a unified review-only category)
        if !control.isCancelled {
            let purgeSpecs = collectPurgeArtifactSpecs(home: home, control: control, activeProcessCommands: activeProcessCommands)
            for ps in purgeSpecs {
                appendSpec(ps)
            }
        }

        // 4. AI Tool Caches & Old CLI Versions (strictly excluding memories, skills, plans, configs, auth; skip running AI apps)
        let aiTargets: [(name: String, detail: String, relPath: String, guards: [String])] = [
            ("Cursor Cache", L("Cursor 编辑器临时缓存", "Cursor editor cache"), "Library/Application Support/Cursor/Cache", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Cursor CachedData", L("Cursor 字节码缓存", "Cursor cached data"), "Library/Application Support/Cursor/CachedData", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Cursor Code Cache", L("Cursor JS 代码缓存", "Cursor code cache"), "Library/Application Support/Cursor/Code Cache", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Cursor Updater Cache", L("Cursor 更新包下载缓存", "Cursor updater cache"), "Library/Caches/com.todesktop.230313mzl4w4u92.ShipIt", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Claude Code Debug Logs", L("Claude Code 调试日志（不触碰记忆与配置）", "Claude Code debug logs (memories & config safe)"), ".claude/debug", ["claude"]),
            ("Claude CLI Cache", L("Claude CLI Node 缓存", "Claude CLI Node cache"), "Library/Caches/claude-cli-nodejs", ["claude"]),
            ("Codex Logs", L("Codex 运行日志（不触碰记忆、技能与登录态）", "Codex runtime logs (memories & skills safe)"), ".codex/log", ["codex"]),
            ("Codex Desktop Cache", L("Codex 桌面端 Chromium 缓存", "Codex Desktop Chromium cache"), "Library/Caches/Codex/Default/Cache", ["codex"]),
            ("Codex Desktop Code Cache", L("Codex 桌面端 JS 代码缓存", "Codex Desktop code cache"), "Library/Caches/Codex/Default/Code Cache", ["codex"]),
            ("Codex Browser Cache", L("Codex 内置浏览器缓存", "Codex browser cache"), "Library/Caches/Codex/codex-browser-app/Cache", ["codex"]),
            ("Codex Browser Code Cache", L("Codex 内置浏览器代码缓存", "Codex browser code cache"), "Library/Caches/Codex/codex-browser-app/Code Cache", ["codex"]),
            ("Windsurf Cache", L("Windsurf 编辑器缓存", "Windsurf editor cache"), "Library/Application Support/Windsurf/Cache", ["windsurf"]),
            ("Windsurf Code Cache", L("Windsurf 代码缓存", "Windsurf code cache"), "Library/Application Support/Windsurf/Code Cache", ["windsurf"]),
            ("ChatGPT Cache", L("ChatGPT 客户端缓存", "ChatGPT desktop cache"), "Library/Caches/com.openai.chat", ["com.openai.chat", "chatgpt"]),
            ("Claude Desktop Cache", L("Claude 客户端缓存", "Claude desktop cache"), "Library/Caches/com.anthropic.claudefordesktop", ["com.anthropic.claudefordesktop", "claude"]),
            ("Antigravity Cache", L("Antigravity 桌面缓存", "Antigravity cache"), "Library/Application Support/Antigravity/Cache", ["antigravity"]),
            ("Antigravity Code Cache", L("Antigravity 代码缓存", "Antigravity code cache"), "Library/Application Support/Antigravity/Code Cache", ["antigravity"]),
            ("Antigravity CachedData", L("Antigravity 字节码缓存", "Antigravity cached data"), "Library/Application Support/Antigravity/CachedData", ["antigravity"]),
            ("Antigravity GPUCache", L("Antigravity GPU 缓存", "Antigravity GPU cache"), "Library/Application Support/Antigravity/GPUCache", ["antigravity"]),
            ("t3code Cache", L("t3code 桌面端缓存", "t3code cache"), "Library/Application Support/t3code/Cache", ["t3code"]),
            ("t3code Code Cache", L("t3code 代码缓存", "t3code code cache"), "Library/Application Support/t3code/Code Cache", ["t3code"]),
        ]
        for ai in aiTargets {
            appendSpec(CandidateSpec(
                category: .aiToolCaches,
                name: ai.name,
                detail: ai.detail,
                path: "\(home)/\(ai.relPath)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 64 * 1024,
                runningGuardTokens: ai.guards
            ))
        }

        // Codex Desktop logs (7-day retention)
        appendSpec(CandidateSpec(
            category: .systemLogs,
            name: "Codex Desktop Logs",
            detail: L("Codex 桌面端日志（仅清理 \(logRetentionDays) 天前旧日志）", "Codex Desktop logs (only older than \(logRetentionDays)d)"),
            path: "\(home)/Library/Logs/com.openai.codex",
            safety: .safe,
            defaultSelected: true,
            emptiesContentsDirectly: false,
            minimumBytes: 128 * 1024,
            runningGuardTokens: ["codex"],
            olderThanDays: logRetentionDays
        ))

        appendClaudeRetiredBinaries()

        // Other versioned AI CLI layouts remain installer-managed allocation.
        // Do not infer that an arbitrary runtime directory is safe to trash.
        let versionedAICLIs: [(label: String, versionsDir: String, activeSymlink: String?, guards: [String])] = [
            ("Claude Desktop Bundled CLI", "\(home)/Library/Application Support/Claude/claude-code", nil, ["com.anthropic.claudefordesktop", "claude"]),
            ("Cursor Agent CLI", "\(home)/.local/share/cursor-agent/versions", "\(home)/.local/bin/cursor-agent", ["cursor-agent", "cursor"]),
            ("Cursor Worker Agent CLI", "\(home)/Library/Application Support/Cursor/User/globalStorage/anysphere.cursor-agent-worker/agent-cli/.local/share/cursor-agent/versions", nil, ["cursor-agent", "cursor"]),
            ("GitHub Copilot CLI", "\(home)/.copilot/pkg/universal", "\(home)/.local/bin/copilot", ["copilot"])
        ]
        for cli in versionedAICLIs {
            for oldVerPath in JunkScopedCleanupRules.verifiedRetiredVersions(root: cli.versionsDir, activeLink: cli.activeSymlink, home: home) {
                let verName = (oldVerPath as NSString).lastPathComponent
                appendSpec(CandidateSpec(
                    category: .aiToolCaches,
                    name: "\(cli.label) \(L("旧版本", "Old Version")) \(verName)",
                    detail: L("已识别非当前与非最新版本，仍需由原安装器管理；仅展示占用", "Verified non-current, non-latest release; manage with its installer; allocation only"),
                    path: oldVerPath,
                    safety: .review,
                    defaultSelected: false,
                    emptiesContentsDirectly: false,
                    minimumBytes: 1 * 1024 * 1024,
                    runningGuardTokens: cli.guards,
                    tagText: L("仅占用", "Allocation"), tagStyle: .info, occupancyOnly: true
                ))
            }
        }

        // Gemini Task-mode recovery backups: ~/.gemini/tasks/<taskID>/backup.
        // Gemini creates temporary backups to recover modified files (normally auto-deleted on
        // the next task or after 24h). Backups active within the protection window (< 3 days)
        // are skipped completely so live recovery snapshots cannot be trashed; only stale
        // leftover backups are offered as review-only, unchecked, and move to Trash.
        let geminiNowSec = Int(Date().timeIntervalSince1970)
        for candidate in discoverGeminiTaskBackups(home: home) {
            guard let presentation = geminiTaskBackupPresentation(
                activitySec: candidate.activitySec,
                nowSec: geminiNowSec,
                backedUpTargets: candidate.backedUpTargets
            ) else {
                continue
            }
            appendSpec(CandidateSpec(
                category: .aiToolCaches,
                name: L("Gemini 任务备份 · \(candidate.taskID)", "Gemini Task Backup · \(candidate.taskID)"),
                detail: presentation.detail,
                path: candidate.backupPath,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 64 * 1024,
                runningGuardTokens: [],
                tagText: presentation.tagText,
                tagStyle: presentation.tagStyle
            ))
        }

        // Stale leaked automation browser temp profiles (> 2 hours old in NSTemporaryDirectory)
        let tmpRoot = NSTemporaryDirectory()
        let automationPrefixes = [
            "playwright_chromiumdev_profile-",
            "puppeteer_dev_chrome_profile-",
            "puppeteer_dev_firefox_profile-",
            "agent-browser-chrome-"
        ]
        let twoHoursAgo = Int(Date().timeIntervalSince1970) - 2 * 3600
        for childName in listImmediateChildNames(at: tmpRoot) {
            guard automationPrefixes.contains(where: { childName.hasPrefix($0) }) else { continue }
            let fullPath = (tmpRoot as NSString).appendingPathComponent(childName)
            var st = stat()
            guard lstat(fullPath, &st) == 0, st.st_mtimespec.tv_sec < twoHoursAgo else { continue }
            appendSpec(CandidateSpec(
                category: .aiToolCaches,
                name: childName,
                detail: L("临时浏览器配置可能仍保存会话，仅展示占用", "Temporary browser profile may retain sessions; allocation only"),
                path: fullPath,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: [],
                tagText: L("仅占用", "Allocation"), tagStyle: .info, occupancyOnly: true
            ))
        }

        // 5. Large Model & Simulator Caches (Mole Large Files — ALWAYS .review & unchecked by default!)
        // Note: iOS Device Backups (MobileSync/Backup) are intentionally excluded & hard-protected to prevent accidental loss of irreplaceable backups.
        let largeTargets: [(name: String, detail: String, relPath: String, guards: [String], parser: JunkSubItemParserKind, minBytes: Int64)] = [
            ("Hugging Face Cache", L("本地 Hugging Face 模型与数据集缓存（展开可按模型勾选）", "Local Hugging Face models & datasets (expand to select individually)"), ".cache/huggingface", ["huggingface-cli", "hf_transfer"], .huggingFace, 10 * 1024 * 1024),
            ("Ollama Models", L("本地 Ollama 大模型权重目录（展开可按模型安全清理）", "Local Ollama models (expand to remove per model)"), ".ollama/models", ["ollama"], .ollama, 10 * 1024 * 1024),
            ("LM Studio Models", L("本地 LM Studio GGUF / MLX 模型目录（展开可按模型勾选）", "Local LM Studio GGUF / MLX models"), ".lmstudio/models", ["lm studio", "lmstudio"], .lmStudio, 10 * 1024 * 1024),
            ("LM Studio Cache Models", L("本地 LM Studio 缓存模型目录（~/.cache/lm-studio/models）", "Local LM Studio cached models"), ".cache/lm-studio/models", ["lm studio", "lmstudio"], .lmStudio, 10 * 1024 * 1024),
            ("ModelScope Cache", L("本地魔搭 ModelScope 模型缓存（展开可按模型勾选）", "Local ModelScope model cache"), ".cache/modelscope", [], .modelScope, 10 * 1024 * 1024),
            ("PyTorch Cache", L("本地 PyTorch / TorchHub 权重缓存", "Local PyTorch / TorchHub checkpoints"), ".cache/torch", [], .pytorch, 10 * 1024 * 1024),
            ("Whisper Models", L("本地 Whisper 语音模型缓存", "Local Whisper speech model cache"), ".cache/whisper", [], .none, 10 * 1024 * 1024),
            ("MLX Cache", L("本地 Apple MLX 模型缓存", "Local Apple MLX model cache"), ".cache/mlx", [], .none, 10 * 1024 * 1024),

            ("iPhone Software Updates", L("历史下载的 iOS 固件包（.ipsw，升级完成后可清理）", "Cached iOS IPSW firmware updates"), "Library/iTunes/iPhone Software Updates", [], .none, 50 * 1024 * 1024),
            ("iPad Software Updates", L("历史下载的 iPadOS 固件包（.ipsw，升级完成后可清理）", "Cached iPadOS IPSW firmware updates"), "Library/iTunes/iPad Software Updates", [], .none, 50 * 1024 * 1024),
            ("iPod Software Updates", L("历史下载的 iPod 固件包（.ipsw）", "Cached iPod IPSW firmware updates"), "Library/iTunes/iPod Software Updates", [], .none, 20 * 1024 * 1024),
            ("Apple TV Software Updates", L("历史下载的 tvOS 固件包（.ipsw）", "Cached Apple TV IPSW firmware updates"), "Library/iTunes/Apple TV Software Updates", [], .none, 20 * 1024 * 1024)
        ]
        for lg in largeTargets {
            appendSpec(CandidateSpec(
                category: .largeCaches,
                name: lg.name,
                detail: lg.detail,
                path: "\(home)/\(lg.relPath)",
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: lg.minBytes,
                runningGuardTokens: lg.guards,
                parserKind: lg.parser
            ))
        }

        // Apple Configurator 2 cached firmware (.ipsw) under Group Containers
        let cfgGroupRoot = "\(home)/Library/Group Containers"
        for gName in listImmediateChildNames(at: cfgGroupRoot) where gName.hasSuffix(".group.com.apple.configurator") {
            appendSpec(CandidateSpec(
                category: .largeCaches,
                name: "Apple Configurator 2 Firmware",
                detail: L("Apple Configurator 2 缓存的固件包（.ipsw）", "Apple Configurator 2 cached IPSW firmware"),
                path: "\(cfgGroupRoot)/\(gName)/Library/Caches/Firmware",
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 20 * 1024 * 1024,
                runningGuardTokens: ["com.apple.configurator.ui", "apple configurator"]
            ))
        }

        // Additional user-space Virtualization, Cloud Storage, Office & High-Frequency GUI App caches (Mole parity)
        let extraSafeCaches: [(category: JunkCategory, name: String, detail: String, relPath: String, guards: [String])] = [
            // Virtualization
            (.developerCaches, "OrbStack Cache", L("OrbStack 容器与虚拟机缓存", "OrbStack container & VM cache"), "Library/Caches/dev.kdrag0n.MacVirt", ["orbstack", "dev.kdrag0n.macvirt"]),
            (.developerCaches, "UTM Cache", L("UTM 虚拟机临时缓存", "UTM VM cache"), "Library/Caches/com.utmapp.UTM", ["utm", "com.utmapp.utm"]),
            (.developerCaches, "UTM Container Cache", L("UTM 沙盒容器缓存", "UTM container cache"), "Library/Containers/com.utmapp.UTM/Data/Library/Caches", ["utm", "com.utmapp.utm"]),
            (.developerCaches, "UTM Container Temp", L("UTM 沙盒临时目录", "UTM container temp"), "Library/Containers/com.utmapp.UTM/Data/tmp", ["utm", "com.utmapp.utm"]),
            (.developerCaches, "VMware Fusion Cache", L("VMware Fusion 缓存", "VMware Fusion cache"), "Library/Caches/com.vmware.fusion", ["com.vmware.fusion", "vmware fusion"]),
            (.developerCaches, "VirtualBox Cache", L("VirtualBox 临时缓存", "VirtualBox cache"), "VirtualBox VMs/.cache", ["org.virtualbox.app.virtualbox", "virtualbox"]),
            (.developerCaches, "Lima Download Cache", L("Lima 镜像下载缓存", "Lima image download cache"), "Library/Caches/lima/download/by-url-sha256", ["limactl", "lima"]),
            (.developerCaches, "Vagrant Temp", L("Vagrant 临时目录", "Vagrant temp files"), ".vagrant.d/tmp", ["vagrant"]),

            // Cloud Storage (caches only, never sync roots)
            (.appCaches, "Dropbox Cache", L("Dropbox 客户端缓存（不触碰同步文件）", "Dropbox client cache (synced files untouched)"), "Library/Caches/com.getdropbox.dropbox", ["com.getdropbox.dropbox", "dropbox"]),
            (.appCaches, "Google Drive Cache", L("Google Drive 客户端缓存（不触碰同步文件）", "Google Drive client cache"), "Library/Caches/com.google.GoogleDrive", ["com.google.drivefs", "google drive"]),
            (.appCaches, "OneDrive Cache", L("OneDrive 客户端缓存（不触碰同步文件）", "OneDrive client cache"), "Library/Caches/com.microsoft.OneDrive", ["com.microsoft.onedrive", "onedrive"]),
            (.appCaches, "Baidu Netdisk Cache", L("百度网盘客户端缓存", "Baidu Netdisk cache"), "Library/Caches/com.baidu.netdisk", ["com.baidu.netdisk", "baidunetdisk"]),
            (.appCaches, "Baidu Netdisk JS Cache", L("百度网盘沙盒 JS 代码缓存", "Baidu Netdisk sandbox JS cache"), "Library/Containers/com.baidu.netdisk/Data/Library/Application Support/baidunetdisk/Code Cache/js", ["com.baidu.netdisk", "baidunetdisk"]),
            (.appCaches, "Baidu Netdisk WASM Cache", L("百度网盘沙盒 WASM 代码缓存", "Baidu Netdisk sandbox WASM cache"), "Library/Containers/com.baidu.netdisk/Data/Library/Application Support/baidunetdisk/Code Cache/wasm", ["com.baidu.netdisk", "baidunetdisk"]),
            (.appCaches, "Alibaba Cloud Disk Cache", L("阿里云盘客户端缓存", "Alibaba Cloud Disk cache"), "Library/Caches/com.alibaba.teambitiondisk", ["com.alibaba.teambitiondisk", "alipan"]),
            (.appCaches, "Box Desktop Cache", L("Box 客户端缓存", "Box desktop cache"), "Library/Caches/com.box.desktop", ["com.box.desktop", "box"]),

            // Office & Mail clients
            (.appCaches, "Microsoft Word Cache", L("Office Word 临时缓存", "Microsoft Word cache"), "Library/Containers/com.microsoft.Word/Data/Library/Caches", ["com.microsoft.word", "microsoft word"]),
            (.appCaches, "Microsoft Word Temp", L("Office Word 临时文件", "Microsoft Word temp"), "Library/Containers/com.microsoft.Word/Data/tmp", ["com.microsoft.word", "microsoft word"]),
            (.appCaches, "Microsoft Excel Cache", L("Office Excel 临时缓存", "Microsoft Excel cache"), "Library/Containers/com.microsoft.Excel/Data/Library/Caches", ["com.microsoft.excel", "microsoft excel"]),
            (.appCaches, "Microsoft Excel Temp", L("Office Excel 临时文件", "Microsoft Excel temp"), "Library/Containers/com.microsoft.Excel/Data/tmp", ["com.microsoft.excel", "microsoft excel"]),
            (.appCaches, "Microsoft PowerPoint Cache", L("Office PowerPoint 临时缓存", "Microsoft PowerPoint cache"), "Library/Containers/com.microsoft.Powerpoint/Data/Library/Caches", ["com.microsoft.powerpoint", "microsoft powerpoint"]),
            (.appCaches, "Microsoft PowerPoint Temp", L("Office PowerPoint 临时文件", "Microsoft PowerPoint temp"), "Library/Containers/com.microsoft.Powerpoint/Data/tmp", ["com.microsoft.powerpoint", "microsoft powerpoint"]),
            (.appCaches, "Microsoft Outlook Cache", L("Office Outlook 临时缓存", "Microsoft Outlook cache"), "Library/Caches/com.microsoft.Outlook", ["com.microsoft.outlook", "microsoft outlook"]),
            (.appCaches, "WPS Office Cache", L("WPS Office 客户端缓存", "WPS Office cache"), "Library/Caches/com.kingsoft.wpsoffice.mac", ["com.kingsoft.wpsoffice.mac", "wpsoffice"]),
            (.appCaches, "Thunderbird Cache", L("Thunderbird 邮件客户端缓存", "Thunderbird mail cache"), "Library/Caches/org.mozilla.thunderbird", ["org.mozilla.thunderbird", "thunderbird"]),
            (.appCaches, "Apple Mail Cache", L("Apple 邮件应用缓存（不触碰邮件数据）", "Apple Mail cache (mailbox untouched)"), "Library/Caches/com.apple.mail", ["com.apple.mail", "mail"]),

            // High-Frequency GUI Apps (Design, Media, Productivity, Gaming, Remote)
            (.appCaches, "Figma Desktop Cache", L("Figma 桌面端缓存", "Figma Desktop cache"), "Library/Caches/com.figma.Desktop", ["com.figma.desktop", "figma"]),
            (.appCaches, "Figma Agent Cache", L("Figma 字体代理缓存", "Figma agent cache"), "Library/Caches/com.figma.agent", ["com.figma.agent", "figma"]),
            (.appCaches, "Feishu / LarkShell Cache", L("飞书桌面端磁盘缓存", "Feishu/Lark disk cache"), "Library/Caches/LarkShell", ["com.electron.lark", "com.bytedance.macos.feishu", "feishu", "lark"]),
            (.appCaches, "JianyingPro Cache", L("剪映专业版临时渲染缓存（不触碰工程文件）", "JianyingPro temp render cache"), "Movies/JianyingPro/User Data/Cache", ["com.lemon.lvpro", "jianyingpro"]),
            (.appCaches, "Blender Cache", L("Blender 渲染与着色器缓存", "Blender cache"), "Library/Caches/Blender", ["org.blenderfoundation.blender", "blender"]),
            (.appCaches, "DaVinci Resolve Cache", L("DaVinci Resolve 临时缓存", "DaVinci Resolve cache"), "Library/Caches/com.blackmagic-design.DaVinciResolve", ["com.blackmagic-design.davinciresolve", "davinci resolve"]),
            (.appCaches, "Adobe Cache", L("Adobe 应用通用缓存", "Adobe common cache"), "Library/Caches/Adobe", ["adobe"]),
            (.appCaches, "IINA Cache", L("IINA 播放器缓存", "IINA media cache"), "Library/Caches/com.colliderli.iina", ["com.colliderli.iina", "iina"]),
            (.appCaches, "VLC Cache", L("VLC 播放器缓存", "VLC media cache"), "Library/Caches/org.videolan.vlc", ["org.videolan.vlc", "vlc"]),
            (.appCaches, "Steam HTTP Cache", L("Steam 商店网页缓存（不触碰游戏库）", "Steam web cache (games untouched)"), "Library/Application Support/Steam/appcache/httpcache", ["com.valvesoftware.steam", "steam"]),
            (.appCaches, "Epic Games Cache", L("Epic Games 启动器缓存", "Epic Games Launcher cache"), "Library/Caches/com.epicgames.EpicGamesLauncher", ["com.epicgames.epicgameslauncher", "epicgameslauncher"]),
            (.appCaches, "Battle.net Cache", L("暴雪战网客户端缓存", "Battle.net client cache"), "Library/Caches/net.battle.app", ["net.battle.app", "battle.net"]),
            (.appCaches, "CleanShot X Cache", L("CleanShot X 临时缓存", "CleanShot X cache"), "Library/Caches/pl.maketheweb.cleanshotx", ["pl.maketheweb.cleanshotx", "cleanshot"]),
            (.appCaches, "Raycast Cache", L("Raycast 扩展与图标缓存", "Raycast cache"), "Library/Caches/com.raycast.macos", ["com.raycast.macos", "raycast"]),
            (.appCaches, "Alfred Cache", L("Alfred 临时缓存", "Alfred cache"), "Library/Caches/com.runningwithcrayons.Alfred", ["com.runningwithcrayons.alfred", "alfred"]),
            (.appCaches, "ToDesk Cache", L("ToDesk 远程控制缓存", "ToDesk cache"), "Library/Caches/com.youqu.todesk.mac", ["com.youqu.todesk.mac", "todesk"]),
            (.appCaches, "TeamViewer Cache", L("TeamViewer 远程控制缓存", "TeamViewer cache"), "Library/Caches/com.teamviewer.TeamViewer", ["com.teamviewer.teamviewer", "teamviewer"]),
            (.appCaches, "AnyDesk Cache", L("AnyDesk 远程控制缓存", "AnyDesk cache"), "Library/Caches/com.philandro.anydesk", ["com.philandro.anydesk", "anydesk"])
        ]
        for ex in extraSafeCaches {
            appendSpec(CandidateSpec(
                category: ex.category,
                name: ex.name,
                detail: ex.detail,
                path: "\(home)/\(ex.relPath)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 256 * 1024,
                runningGuardTokens: ex.guards
            ))
        }

        // Notion Electron Partition caches (Cache, Code Cache, Service Worker/CacheStorage — never ScriptCache/Cookies)
        let notionPartitions = "\(home)/Library/Application Support/Notion/Partitions"
        for partName in listImmediateChildNames(at: notionPartitions) {
            for sub in ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage"] {
                appendSpec(CandidateSpec(
                    category: .appCaches,
                    name: "Notion (\(partName)) · \(sub)",
                    detail: L("Notion 分区渲染与 Service Worker 缓存（不触碰登录态与笔记数据）", "Notion partition cache (auth & notes safe)"),
                    path: "\(notionPartitions)/\(partName)/\(sub)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 512 * 1024,
                    runningGuardTokens: ["notion.id", "notion"]
                ))
            }
        }

        // Feishu / Lark Service Worker CacheStorage (plain & sandboxed builds — never ScriptCache or login state)
        let feishuSWBaseRoots: [(label: String, root: String, profile: String)] = [
            ("Feishu", "\(home)/Library/Application Support/LarkShell/aha/users", "profile_explorer"),
            ("Lark", "\(home)/Library/Application Support/LarkInternational/aha/users", "profile_explorer"),
            ("Feishu (Sandbox)", "\(home)/Library/Containers/com.bytedance.macos.feishu/Data/Library/Application Support/LarkShell/aha/users", "profile_explorer"),
            ("Feishu", "\(home)/Library/Application Support/LarkShell/iron/users", "profile_main"),
            ("Lark", "\(home)/Library/Application Support/LarkInternational/iron/users", "profile_main"),
            ("Feishu (Sandbox)", "\(home)/Library/Containers/com.bytedance.macos.feishu/Data/Library/Application Support/LarkShell/iron/users", "profile_main")
        ]
        for fRoot in feishuSWBaseRoots {
            for uid in listImmediateChildNames(at: fRoot.root) {
                let swPath = "\(fRoot.root)/\(uid)/\(fRoot.profile)/Service Worker/CacheStorage"
                appendSpec(CandidateSpec(
                    category: .appCaches,
                    name: "\(fRoot.label) · Service Worker CacheStorage",
                    detail: L("飞书/Lark 文档页面预缓存（不触碰登录态与云端文档）", "Feishu/Lark Service Worker CacheStorage (auth untouched)"),
                    path: swPath,
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 1 * 1024 * 1024,
                    runningGuardTokens: ["com.electron.lark", "com.bytedance.macos.feishu", "feishu", "lark"]
                ))
            }
        }

        // User Essentials: Mail Downloads (>30d untouched attachment copies from sandbox & legacy paths) & Recent Items list
        let untouchedMailDownloads = collectUntouchedOldMailDownloadMembers(home: home, olderThanDays: 30)
        if !untouchedMailDownloads.isEmpty {
            let sandboxMailDir = "\(home)/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
            let legacyMailDir = "\(home)/Library/Mail Downloads"
            let mailDisplayPath = FileManager.default.fileExists(atPath: sandboxMailDir) ? sandboxMailDir : legacyMailDir
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: L("邮件下载旧附件 (>30 天未改动副本)", "Old Mail Downloads (>30d Untouched)"),
                detail: L("Apple Mail 超过 30 天且未被编辑过的本地预览附件副本（原邮件附件仍保留在邮箱中）", "Untouched Mail Downloads copies older than 30d (originals remain in Mail)"),
                path: mailDisplayPath,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 1 * 1024 * 1024,
                runningGuardTokens: ["com.apple.mail", "mail"],
                cleanupStrategyOverride: .trashFileList(members: untouchedMailDownloads),
                idOverride: "user::mail-downloads-old"
            ))
        }
        appendSpec(CandidateSpec(
            category: .appCaches,
            name: L("最近使用项目记录", "Recent Items List"),
            detail: L("系统“最近使用的项目”菜单历史记录（清理后重新累计）", "macOS Recent Items menu history"),
            path: "\(home)/Library/Preferences/com.apple.recentitems.plist",
            safety: .review,
            defaultSelected: false,
            emptiesContentsDirectly: false,
            minimumBytes: 1,
            runningGuardTokens: []
        ))

        // Office container logs (7-day retention)
        let officeLogTargets: [(name: String, relPath: String, guards: [String])] = [
            ("Microsoft Word Logs", "Library/Containers/com.microsoft.Word/Data/Library/Logs", ["com.microsoft.word", "microsoft word"]),
            ("Microsoft Excel Logs", "Library/Containers/com.microsoft.Excel/Data/Library/Logs", ["com.microsoft.excel", "microsoft excel"]),
            ("Microsoft PowerPoint Logs", "Library/Containers/com.microsoft.Powerpoint/Data/Library/Logs", ["com.microsoft.powerpoint", "microsoft powerpoint"])
        ]
        for ol in officeLogTargets {
            appendSpec(CandidateSpec(
                category: .systemLogs,
                name: ol.name,
                detail: L("Office 容器日志（仅清理 \(logRetentionDays) 天前旧日志）", "Office container logs (only older than \(logRetentionDays)d)"),
                path: "\(home)/\(ol.relPath)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 256 * 1024,
                runningGuardTokens: ol.guards,
                olderThanDays: logRetentionDays
            ))
        }

        // Dynamic Dropbox / Parallels prefix caches under ~/Library/Caches
        let cachesRoot = "\(home)/Library/Caches"
        for childName in listImmediateChildNames(at: cachesRoot) {
            let lowerChild = childName.lowercased()
            if lowerChild.hasPrefix("com.dropbox.") {
                appendSpec(CandidateSpec(
                    category: .appCaches,
                    name: childName,
                    detail: L("Dropbox 辅助缓存（不触碰同步文件）", "Dropbox helper cache"),
                    path: "\(cachesRoot)/\(childName)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: ["com.getdropbox.dropbox", "dropbox"]
                ))
            } else if lowerChild.hasPrefix("com.parallels.") {
                appendSpec(CandidateSpec(
                    category: .developerCaches,
                    name: childName,
                    detail: L("Parallels Desktop 缓存", "Parallels Desktop cache"),
                    path: "\(cachesRoot)/\(childName)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: ["com.parallels.desktop.console", "parallels"]
                ))
            }
        }

        // 6. Generic App & User Caches (~/Library/Caches/*, Safe Apple caches, Sandbox Containers, Saved State, App Support, Handoff)
        let safeAppleUserCaches: [(name: String, detail: String, relPath: String)] = [
            (L("QuickLook 缩略图缓存", "QuickLook Thumbnail Cache"), L("访达快速预览缩略图缓存（系统会自动重建）", "Finder QuickLook thumbnail cache"), "Library/Caches/com.apple.QuickLook.thumbnailcache"),
            (L("QuickLook 缓存", "QuickLook Cache"), L("系统快速预览缓存", "System QuickLook cache"), "Library/Caches/Quick Look"),
            (L("照片分析缓存", "Photo Analysis Cache"), L("系统照片视觉分析临时缓存", "macOS photoanalysisd cache"), "Library/Caches/com.apple.photoanalysisd"),
            (L("WebKit 网络缓存", "WebKit Networking Cache"), L("系统 WebKit 共享网络缓存", "Shared WebKit networking cache"), "Library/Caches/com.apple.WebKit.Networking"),
            (L("信息贴纸缓存", "Messages Sticker Cache"), L("iMessage 贴纸临时缓存（不触碰聊天记录）", "Messages sticker cache (chats untouched)"), "Library/Messages/StickerCache"),
            (L("信息附件预览缓存", "Messages Preview Cache"), L("iMessage 附件预览缩略图缓存（不触碰原附件）", "Messages attachment preview cache"), "Library/Messages/Caches/Previews/Attachments"),
            (L("信息贴纸预览缓存", "Messages Sticker Preview"), L("iMessage 贴纸预览缓存", "Messages sticker preview cache"), "Library/Messages/Caches/Previews/StickerCache"),
            (L("Apple 账号服务缓存 (akd)", "Apple AuthKit Cache (akd)"), L("系统 AuthKit 临时缓存（自动重建）", "System AuthKit cache"), "Library/Caches/com.apple.akd"),
            (L("系统身份图标缓存", "Identity Caches"), L("系统账户头像临时缓存", "System identity avatar cache"), "Library/IdentityCaches"),
            (L("App Store 容器缓存", "App Store Container Cache"), L("App Store 商店图片与接口缓存", "App Store media cache"), "Library/Containers/com.apple.AppStore/Data/Library/Caches"),
            (L("股市容器缓存", "Stocks Container Cache"), L("Apple 股市应用缓存", "Apple Stocks cache"), "Library/Containers/com.apple.stocks/Data/Library/Caches"),
            (L("Apple 媒体封面缓存", "AMP Artwork Cache"), L("Apple Music / TV 封面缓存", "Apple Media artwork cache"), "Library/Containers/com.apple.AMPArtworkAgent/Data/Library/Caches"),
            (L("CoreDevice 服务缓存", "CoreDevice Service Cache"), L("真机连接服务临时缓存", "CoreDevice service cache"), "Library/Containers/com.apple.CoreDevice.CoreDeviceService/Data/Library/Caches"),
            (L("AppleMediaServices 缓存", "AppleMediaServices Cache"), L("Apple 媒体服务临时缓存", "AppleMediaServices cache"), "Library/Caches/com.apple.AppleMediaServices"),
            (L("系统帮助文档缓存 (helpd)", "Help Viewer Cache (helpd)"), L("macOS 帮助索引缓存", "macOS Help Viewer cache"), "Library/Caches/com.apple.helpd"),
            (L("Siri 建议缓存 (duetexpertd)", "DuetExpert Cache"), L("系统智能建议临时缓存", "System duetexpertd cache"), "Library/Caches/com.apple.duetexpertd"),
            (L("聚焦搜索建议缓存 (parsecd)", "Spotlight Suggestions Cache"), L("聚焦在线建议缓存", "Spotlight parsecd cache"), "Library/Caches/com.apple.parsecd"),
            (L("Rosetta 更新缓存", "Rosetta Update Cache"), L("Rosetta 2 更新临时缓存", "Rosetta update cache"), "Library/Caches/com.apple.rosetta.update"),
            (L("Apple 媒体服务缓存", "AMP MediaServices Cache"), L("Apple 媒体守护进程缓存", "amp.mediasevicesd cache"), "Library/Caches/com.apple.amp.mediasevicesd"),
            (L("Apple Configurator 临时缓存", "Configurator Temp"), L("Apple Configurator 临时文件", "Configurator temp"), "Library/Containers/com.apple.configurator.xpc.InternetService/Data/tmp"),
            (L("动态壁纸扩展临时目录", "Aerials Extension Temp"), L("动态壁纸扩展临时文件（不触碰已下载视频）", "Aerials extension temp (videos untouched)"), "Library/Containers/com.apple.wallpaper.extension.aerials/Data/tmp"),
            (L("地图地理服务临时目录 (geod)", "GeoServices Temp"), L("地图服务临时文件", "GeoServices temp"), "Library/Containers/com.apple.geod/Data/tmp")
        ]
        for sc in safeAppleUserCaches {
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: sc.name,
                detail: sc.detail,
                path: "\(home)/\(sc.relPath)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 256 * 1024,
                runningGuardTokens: []
            ))
        }

        // Dynamic Apple safe caches: iconservices*, iWork.*, AddressBook Photos.cache
        for childName in listImmediateChildNames(at: cachesRoot) {
            if childName.hasPrefix("com.apple.iconservices") {
                appendSpec(CandidateSpec(
                    category: .appCaches,
                    name: "\(L("图标服务缓存", "Icon Services Cache")) · \(childName)",
                    detail: L("系统图标渲染缓存（自动重建）", "System icon rendering cache"),
                    path: "\(cachesRoot)/\(childName)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: []
                ))
            } else if childName.hasPrefix("com.apple.iWork.") {
                appendSpec(CandidateSpec(
                    category: .appCaches,
                    name: "iWork · \(childName)",
                    detail: L("Pages / Numbers / Keynote 临时缓存", "Apple iWork cache"),
                    path: "\(cachesRoot)/\(childName)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: ["com.apple.iwork.pages", "com.apple.iwork.numbers", "com.apple.iwork.keynote"]
                ))
            }
        }
        let abSourcesRoot = "\(home)/Library/Application Support/AddressBook/Sources"
        for srcID in listImmediateChildNames(at: abSourcesRoot) {
            let photosCache = "\(abSourcesRoot)/\(srcID)/Photos.cache"
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: L("通讯录头像缓存", "AddressBook Photos Cache"),
                detail: L("通讯录头像缩略图缓存（不触碰联系人数据）", "AddressBook photo cache"),
                path: photosCache,
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 256 * 1024,
                runningGuardTokens: ["com.apple.addressbook", "contacts"]
            ))
        }

        // Stale macOS wallpaper agent rendered BMP caches (> 7d, preserving newest digest per display size + newest overall)
        let staleWallpaperBMPs = collectStaleWallpaperRenderMembers(home: home)
        if !staleWallpaperBMPs.isEmpty {
            let wallpaperCacheDir = "\(home)/Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches"
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: L("旧版壁纸渲染缓存 (\(staleWallpaperBMPs.count) 张 BMP)", "Stale Wallpaper Renders (\(staleWallpaperBMPs.count) BMPs)"),
                detail: L("超过 7 天的过期壁纸渲染图（已保留各分辨率当前生效与最新壁纸，不触碰动态壁纸视频）", "Stale >7d wallpaper BMP renders (active & latest per display kept)"),
                path: wallpaperCacheDir,
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 1 * 1024 * 1024,
                runningGuardTokens: [],
                cleanupStrategyOverride: .trashFileList(members: staleWallpaperBMPs)
            ))
        }

        appendGenericCaches(in: cachesRoot)

        // Sandboxed App Container Caches (~/Library/Containers/<bundle>/Data/Library/Caches — Mole user.sh)
        let containersRoot = "\(home)/Library/Containers"
        for containerID in listImmediateChildNames(at: containersRoot) {
            if containerID.hasPrefix("com.apple.") {
                continue
            }
            let containerCachePath = "\(containersRoot)/\(containerID)/Data/Library/Caches"
            var st = stat()
            guard lstat(containerCachePath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: containerID,
                detail: L("沙盒应用容器缓存 (~/Library/Containers)", "Sandboxed app container cache"),
                path: containerCachePath,
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 512 * 1024,
                runningGuardTokens: [containerID]
            ))
        }

        // Application Support safe cache & log subdirectories only (enumerate actual names to avoid APFS case-insensitive duplicates)
        let appSupportRoot = "\(home)/Library/Application Support"
        let safeCacheLowerSet = Set(safeAppSupportCacheSubdirs.map { $0.lowercased() })
        for appFolder in listImmediateChildNames(at: appSupportRoot) {
            if appFolder.hasPrefix("com.apple.") || appFolder == "Apple" || appFolder == "CrashReporter" || appFolder == "MobileSync" {
                continue
            }
            let appFolderPath = "\(appSupportRoot)/\(appFolder)"
            var folderStat = stat()
            guard lstat(appFolderPath, &folderStat) == 0, (folderStat.st_mode & S_IFMT) == S_IFDIR else { continue }

            var guards = [appFolder]
            if appFolder == "Code" { guards.append(contentsOf: ["com.microsoft.vscode", "visual studio code"]) }
            if appFolder.lowercased().hasPrefix("antigravity") { guards.append("antigravity") }
            if appFolder.lowercased().hasPrefix("claude") { guards.append("claude") }

            for actualSub in listImmediateChildNames(at: appFolderPath) {
                let lowerSub = actualSub.lowercased()
                let subPath = "\(appFolderPath)/\(actualSub)"
                if safeCacheLowerSet.contains(lowerSub) {
                    appendSpec(CandidateSpec(
                        category: .appCaches,
                        name: "\(appFolder) · \(actualSub)",
                        detail: L("Application Support 缓存子目录", "Application Support cache subdir"),
                        path: subPath,
                        safety: .safe,
                        defaultSelected: true,
                        emptiesContentsDirectly: false,
                        minimumBytes: 256 * 1024,
                        runningGuardTokens: guards
                    ))
                } else if lowerSub == "logs" {
                    appendSpec(CandidateSpec(
                        category: .systemLogs,
                        name: "\(appFolder) · \(actualSub)",
                        detail: L("Application Support 日志子目录（仅清理 \(logRetentionDays) 天前旧日志）", "Application Support logs (only older than \(logRetentionDays)d)"),
                        path: subPath,
                        safety: .safe,
                        defaultSelected: true,
                        emptiesContentsDirectly: false,
                        minimumBytes: 256 * 1024,
                        runningGuardTokens: guards,
                        olderThanDays: logRetentionDays
                    ))
                }
            }
        }

        // Handoff shared clipboard cache
        appendSpec(CandidateSpec(
            category: .appCaches,
            name: L("Handoff 共享剪贴板缓存", "Handoff Clipboard Cache"),
            detail: L("跨设备接力剪贴板临时缓存", "Handoff shared pasteboard archives"),
            path: "\(home)/Library/Group Containers/group.com.apple.coreservices.useractivityd/shared-pasteboard/archives",
            safety: .safe,
            defaultSelected: true,
            emptiesContentsDirectly: false,
            minimumBytes: 256 * 1024,
            runningGuardTokens: []
        ))

        // Group Containers logs subdirectories (7-day retention)
        let groupContainersRoot = "\(home)/Library/Group Containers"
        for containerName in listImmediateChildNames(at: groupContainersRoot) {
            if containerName.hasPrefix("group.com.apple.") || containerName.hasPrefix("com.apple.") { continue }
            let containerPath = "\(groupContainersRoot)/\(containerName)"
            for actualSub in listImmediateChildNames(at: containerPath) where actualSub.lowercased() == "logs" {
                appendSpec(CandidateSpec(
                    category: .systemLogs,
                    name: "\(containerName) · \(actualSub)",
                    detail: L("Group Containers 日志目录（仅清理 \(logRetentionDays) 天前旧日志）", "Group Containers logs (only older than \(logRetentionDays)d)"),
                    path: "\(containerPath)/\(actualSub)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: [containerName],
                    olderThanDays: logRetentionDays
                ))
            }
        }

        // Saved Application State (30-day age threshold: stale >30d = safe & defaultSelected; recent = review)
        let savedStateRoot = "\(home)/Library/Saved Application State"
        let savedStateCutoffSec = Int(Date().timeIntervalSince1970) - savedStateRetentionDays * 86400
        for childName in listImmediateChildNames(at: savedStateRoot) where childName.hasSuffix(".savedState") {
            if childName.hasPrefix("com.apple.") { continue }
            let fullPath = "\(savedStateRoot)/\(childName)"
            var st = stat()
            guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            let isStale = st.st_mtimespec.tv_sec < savedStateCutoffSec
            let cleanName = childName.replacingOccurrences(of: ".savedState", with: "")
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: cleanName,
                detail: isStale
                    ? L("超过 \(savedStateRetentionDays) 天未更新的应用窗口恢复状态（可安全清理）", "Saved window state untouched for >\(savedStateRetentionDays)d (safe to clean)")
                    : L("近期应用窗口恢复状态（清理后下次打开不恢复上次窗口与标签）", "Recent saved window state (clears window/tab restore)"),
                path: fullPath,
                safety: isStale ? .safe : .review,
                defaultSelected: isStale,
                emptiesContentsDirectly: false,
                minimumBytes: 256 * 1024,
                runningGuardTokens: [cleanName]
            ))
        }

        // 7. System & Application Logs (7-day retention window)
        let logsRoot = "\(home)/Library/Logs"
        let logCutoffSec = Int(Date().timeIntervalSince1970) - logRetentionDays * 86400
        for childName in listImmediateChildNames(at: logsRoot) {
            if childName == "FinderX" { continue }
            let fullPath = "\(logsRoot)/\(childName)"
            var st = stat()
            guard lstat(fullPath, &st) == 0 else { continue }
            let modeType = st.st_mode & S_IFMT
            if modeType == S_IFLNK { continue }
            // Top-level regular log files must also exceed the 7-day retention window
            if modeType == S_IFREG && st.st_mtimespec.tv_sec >= logCutoffSec { continue }
            let isDiag = (childName == "DiagnosticReports")
            appendSpec(CandidateSpec(
                category: .systemLogs,
                name: isDiag ? L("诊断与崩溃报告", "Diagnostic & Crash Reports") : childName,
                detail: isDiag
                    ? L("超过 \(logRetentionDays) 天的崩溃与诊断报告（排查问题时有用，建议按需清理）", "Crash & diagnostic reports older than \(logRetentionDays)d")
                    : L("用户日志（仅清理 \(logRetentionDays) 天前旧日志，保留近期日志）", "User logs (only older than \(logRetentionDays)d kept fresh)"),
                path: fullPath,
                safety: isDiag ? .review : .safe,
                defaultSelected: !isDiag,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: isDiag ? [] : [childName],
                olderThanDays: modeType == S_IFDIR ? logRetentionDays : nil
            ))
        }

        // 8. Trash, Old Installers & Stale Incomplete Downloads in Downloads & Desktop
        appendSpec(CandidateSpec(
            category: .trashAndInstallers,
            name: L("系统废纸篓", "Trash"),
            detail: L("清理时将永久清空废纸篓中的文件", "Cleaning permanently empties files in Trash"),
            path: "\(home)/.Trash",
            safety: .review,
            defaultSelected: false,
            emptiesContentsDirectly: true,
            minimumBytes: 1,
            runningGuardTokens: []
        ))

        let downloadsPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? "\(home)/Downloads"
        let desktopPath = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? "\(home)/Desktop"
        let cutoffSec = Int((Calendar.current.date(byAdding: .day, value: -oldFileDays, to: Date()) ?? Date()).timeIntervalSince1970)
        let installerExts: Set<String> = ["dmg", "pkg", "mpkg", "iso"]
        let incompleteDownloadExts: Set<String> = ["download", "crdownload", "part"]
        let installerRoots: [(path: String, label: String, checkIncomplete: Bool)] = [
            (downloadsPath, L("下载目录", "Downloads"), true),
            (desktopPath, L("桌面", "Desktop"), false)
        ]
        for root in installerRoots {
            for childName in listImmediateChildNames(at: root.path) {
                let ext = (childName as NSString).pathExtension.lowercased()
                let fullPath = "\(root.path)/\(childName)"
                var st = stat()
                guard lstat(fullPath, &st) == 0 else { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }

                if installerExts.contains(ext) && modeType == S_IFREG {
                    if st.st_mtimespec.tv_sec < cutoffSec {
                        appendSpec(CandidateSpec(
                            category: .trashAndInstallers,
                            name: childName,
                            detail: L("\(root.label)中超过 \(oldFileDays) 天的安装包", "Installer in \(root.label) older than \(oldFileDays)d"),
                            path: fullPath,
                            safety: .review,
                            defaultSelected: false,
                            emptiesContentsDirectly: false,
                            minimumBytes: 1024 * 1024,
                            runningGuardTokens: []
                        ))
                    }
                } else if root.checkIncomplete && incompleteDownloadExts.contains(ext) && (modeType == S_IFREG || modeType == S_IFDIR) {
                    // Only surface incomplete downloads that are not held open by any active browser/downloader process
                    guard !isFileOpenByAnyProcess(path: fullPath) else { continue }
                    appendSpec(CandidateSpec(
                        category: .trashAndInstallers,
                        name: childName,
                        detail: L("下载目录中未完成的下载残留（已确认无进程占用）", "Incomplete download leftover in Downloads (verified idle)"),
                        path: fullPath,
                        safety: .review,
                        defaultSelected: false,
                        emptiesContentsDirectly: false,
                        minimumBytes: 1024 * 1024,
                        runningGuardTokens: []
                    ))
                }
            }
        }

        return (specs, skippedAppSet.sorted())
    }

    /// Collects stale macOS wallpaper agent rendered BMP files (> 7 days old), preserving the newest digest
    /// per `<width>x<height>` display resolution and the newest overall digest (Mole `_clean_wallpaper_renders` parity).
    private static func collectStaleWallpaperRenderMembers(home: String) -> [JunkFileListMember] {
        let baseDir = "\(home)/Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches"
        var baseSt = stat()
        guard lstat(baseDir, &baseSt) == 0, (baseSt.st_mode & S_IFMT) == S_IFDIR else { return [] }

        struct WallpaperBMP {
            let url: URL
            let digest: String
            let sizeKey: String
            let mtimeSec: Int
        }

        let cutoffSec = Int(Date().timeIntervalSince1970) - 7 * 86400
        let hexChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        var allBMPs: [WallpaperBMP] = []

        for extDirName in listImmediateChildNames(at: baseDir) where extDirName.hasPrefix("extension-com.apple.wallpaper.extension.") {
            let extDirPath = "\(baseDir)/\(extDirName)"
            for entry in listImmediateChildEntries(at: extDirPath) where !entry.isDirectory && !entry.isSymlink {
                guard entry.name.lowercased().hasSuffix(".bmp") else { continue }
                let stem = String(entry.name.dropLast(4))
                let parts = stem.split(separator: "-").map(String.init)
                // Expected format: <64-hex-digest>-<w>-<h>-<n>-<hex>
                guard parts.count >= 5,
                      parts[0].count == 64,
                      parts[0].unicodeScalars.allSatisfy({ hexChars.contains($0) }),
                      let _ = Int(parts[1]),
                      let _ = Int(parts[2]) else { continue }
                let fullPath = "\(extDirPath)/\(entry.name)"
                allBMPs.append(WallpaperBMP(
                    url: URL(fileURLWithPath: fullPath),
                    digest: parts[0].lowercased(),
                    sizeKey: "\(parts[1])x\(parts[2])",
                    mtimeSec: entry.mtimeSec
                ))
            }
        }

        guard !allBMPs.isEmpty else { return [] }

        // Keep newest digest per display resolution + newest overall digest
        var keepDigests = Set<String>()
        if let newestOverall = allBMPs.max(by: { $0.mtimeSec < $1.mtimeSec }) {
            keepDigests.insert(newestOverall.digest)
        }
        var newestBySize: [String: WallpaperBMP] = [:]
        for bmp in allBMPs {
            if let existing = newestBySize[bmp.sizeKey] {
                if bmp.mtimeSec > existing.mtimeSec {
                    newestBySize[bmp.sizeKey] = bmp
                }
            } else {
                newestBySize[bmp.sizeKey] = bmp
            }
        }
        for (_, bmp) in newestBySize {
            keepDigests.insert(bmp.digest)
        }

        return allBMPs
            .filter { !keepDigests.contains($0.digest) && $0.mtimeSec < cutoffSec }
            .sorted { $0.mtimeSec < $1.mtimeSec }
            .compactMap { bmp -> JunkFileListMember? in
                var st = stat()
                guard lstat(bmp.url.path, &st) == 0, st.st_mtimespec.tv_sec == bmp.mtimeSec,
                      let member = JunkFileListMember(url: bmp.url, stat: st, rule: .wallpaperStale(cutoff: cutoffSec, root: baseDir)),
                      member.matchesCurrentVersion() else { return nil }
                return member
            }
    }

    // MARK: - Mole Purge Project Artifact Discovery

    private static func collectPurgeArtifactSpecs(
        home: String,
        control: FileOperationCancellation,
        activeProcessCommands: [String]
    ) -> [CandidateSpec] {
        let searchRoots = discoverPurgeSearchRoots(home: home)
        guard !searchRoots.isEmpty else { return [] }

        let launchAgentProtectedPaths = collectLaunchAgentReferencedPaths(home: home)
        let gitBinary = resolveRealGitBinary()
        let xcodeDerivedDataPrefix = "\(home)/Library/Developer/Xcode/DerivedData".lowercased()
        let nowSec = Date().timeIntervalSince1970
        let minAgeDays = 7

        var results: [CandidateSpec] = []
        let maxDepth = 5

        func appendPurgeArtifact(
            fullPath: String,
            displayName: String,
            parentDir: String,
            parentEntries: [ChildEntry],
            artifactMtime: Int
        ) {
            let latestMtime = latestProjectActivityTimestamp(
                parentDir: parentDir,
                parentEntries: parentEntries,
                artifactPath: fullPath,
                artifactMtime: artifactMtime
            )
            let daysAgo = max(0, Int((nowSec - TimeInterval(latestMtime)) / 86400.0))
            let detail: String
            let tagText: String
            let tagStyle: JunkItemTagStyle
            if daysAgo < minAgeDays {
                let whenText = daysAgo == 0 ? L("今天", "today") : L("\(daysAgo) 天前", "\(daysAgo)d ago")
                detail = L("近期活跃（\(whenText)）· 清理后需重新构建", "Active (\(whenText)) · rebuild required")
                tagText = L("活跃", "Active")
                tagStyle = .active
            } else {
                detail = L("闲置 \(daysAgo) 天 · 项目构建产物，可重新构建", "Idle \(daysAgo)d · rebuildable project artifact")
                tagText = L("闲置 \(daysAgo) 天", "Idle \(daysAgo)d")
                tagStyle = .idle
            }

            results.append(CandidateSpec(
                category: .projectArtifacts,
                name: displayName,
                detail: detail,
                path: fullPath,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                minimumBytes: 1 * 1024 * 1024,
                runningGuardTokens: [],
                tagText: tagText,
                tagStyle: tagStyle
            ))
        }

        for root in searchRoots {
            guard !control.isCancelled else { break }
            var stack: [(path: String, depth: Int)] = [(root, 0)]
            while !stack.isEmpty && !control.isCancelled {
                let (dirPath, depth) = stack.removeLast()
                guard depth < maxDepth else { continue }

                let children = listImmediateChildEntries(at: dirPath)
                let childNamesSet = Set(children.map(\.name))

                for child in children {
                    guard !control.isCancelled else { break }
                    guard child.isDirectory && !child.isSymlink else { continue }

                    let name = child.name
                    let fullPath = dirPath == "/" ? "/\(name)" : "\(dirPath)/\(name)"

                    if name == ".git" || name == ".Trash" || name == "Library" || name == "Applications" {
                        continue
                    }

                    if purgeTargetNames.contains(name) {
                        // Never descend into matched artifact directories (avoid nested duplicates)
                        if fullPath.lowercased().hasPrefix(xcodeDerivedDataPrefix) {
                            continue
                        }

                        // SwiftPM .build granular handling (Mole parity): if .build holds checkouts/repositories/workspace-state.json,
                        // emit only rebuildable compiler/index output subdirectories so package checkouts stay intact.
                        if name == ".build" && isSwiftPMPackagedScratchDir(fullPath) {
                            let parentName = (dirPath as NSString).lastPathComponent
                            for outputName in swiftPMBuildOutputDirs {
                                let outPath = "\(fullPath)/\(outputName)"
                                var outSt = stat()
                                guard lstat(outPath, &outSt) == 0,
                                      (outSt.st_mode & S_IFMT) == S_IFDIR else { continue }
                                guard !isArtifactInUseByRunningProcess(artifactPath: outPath, parentProjectPath: dirPath, activeCommands: activeProcessCommands) else {
                                    continue
                                }
                                appendPurgeArtifact(
                                    fullPath: outPath,
                                    displayName: "\(parentName) / .build/\(outputName)",
                                    parentDir: dirPath,
                                    parentEntries: children,
                                    artifactMtime: outSt.st_mtimespec.tv_sec
                                )
                            }
                            continue
                        }

                        guard isSafePurgeArtifact(
                            artifactPath: fullPath,
                            artifactName: name,
                            parentDir: dirPath,
                            parentChildNames: childNamesSet,
                            launchAgentProtectedPaths: launchAgentProtectedPaths,
                            activeProcessCommands: activeProcessCommands,
                            gitBinary: gitBinary
                        ) else {
                            continue
                        }

                        let parentName = (dirPath as NSString).lastPathComponent
                        appendPurgeArtifact(
                            fullPath: fullPath,
                            displayName: "\(parentName) / \(name)",
                            parentDir: dirPath,
                            parentEntries: children,
                            artifactMtime: child.mtimeSec
                        )
                        continue
                    }

                    // Skip other hidden directories when recursing (e.g. .vscode, .idea, .cache)
                    if name.hasPrefix(".") {
                        continue
                    }
                    // Skip cloud sync roots inside user directories
                    if isCloudSyncPath(fullPath) {
                        continue
                    }
                    stack.append((fullPath, depth + 1))
                }
            }
        }
        return results
    }

    /// Returns all effective project purge search roots (well-known + auto-discovered $HOME containers + Mole config + FinderX custom paths).
    static func discoverPurgeSearchRoots(home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String] {
        var rawCandidates: [String] = [
            "\(home)/www",
            "\(home)/dev",
            "\(home)/Projects",
            "\(home)/GitHub",
            "\(home)/Code",
            "\(home)/Workspace",
            "\(home)/Repos",
            "\(home)/Development",
            "\(home)/Developer",
            "\(home)/Documents/Github",
            "\(home)/Documents/GitHub",
            "\(home)/Documents/Projects",
            "\(home)/Documents/Code",
            "\(home)/.codex/worktrees",
            "\(home)/.claude/worktrees",
            "\(home)/.t3/worktrees"
        ]

        // Auto-discover top-level project container directories under $HOME (Mole `discover_project_dirs` parity)
        let skippedHomeContainers: Set<String> = [
            "library", "applications", "movies", "music", "pictures", "public",
            "downloads", "desktop", "documents", "dropbox", "onedrive", "google drive",
            "icloud drive", "creative cloud files", "box", "mega"
        ]
        for entry in listImmediateChildEntries(at: home) where entry.isDirectory && !entry.isSymlink {
            let name = entry.name
            if name.hasPrefix(".") { continue }
            let lower = name.lowercased()
            if skippedHomeContainers.contains(lower) { continue }
            if purgeTargetNames.contains(name) { continue }
            let candidatePath = "\(home)/\(name)"
            if isCloudSyncPath(candidatePath) { continue }
            if directoryContainsProjectIndicator(at: candidatePath, maxDepth: 2) {
                rawCandidates.append(candidatePath)
            }
        }

        // Read optional Mole user-configured purge paths (~/.config/mole/purge_paths)
        let moleConfigPath = "\(home)/.config/mole/purge_paths"
        if let content = try? String(contentsOfFile: moleConfigPath, encoding: .utf8) {
            for rawLine in content.components(separatedBy: .newlines) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
                let expanded = (trimmed as NSString).expandingTildeInPath
                rawCandidates.append(expanded)
            }
        }

        // Read FinderX user-configured custom purge paths
        for custom in AppSettings.shared.customPurgePaths {
            let trimmed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            rawCandidates.append((trimmed as NSString).expandingTildeInPath)
        }

        // Canonicalize, verify existence as directory, skip cloud sync roots, deduplicate & remove nested roots
        var canonicalDirs: [String] = []
        var seen = Set<String>()
        for path in rawCandidates {
            var st = stat()
            guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
            guard !isCloudSyncPath(resolved) else { continue }
            let key = resolved.lowercased()
            if seen.insert(key).inserted {
                canonicalDirs.append(resolved)
            }
        }

        // Remove any candidate that is already a descendant of another root
        canonicalDirs.sort { $0.count < $1.count }
        var pruned: [String] = []
        for dir in canonicalDirs {
            let lowerDir = dir.lowercased()
            let covered = pruned.contains { existing in
                let prefix = existing.lowercased() + "/"
                return lowerDir.hasPrefix(prefix)
            }
            if !covered {
                pruned.append(dir)
            }
        }
        return pruned
    }

    private static func directoryContainsProjectIndicator(at rootPath: String, maxDepth: Int) -> Bool {
        var queue: [(path: String, depth: Int)] = [(rootPath, 0)]
        var visitedCount = 0
        while !queue.isEmpty && visitedCount < 160 {
            let (dir, depth) = queue.removeFirst()
            visitedCount += 1
            let children = listImmediateChildEntries(at: dir)
            for child in children {
                if purgeProjectIndicators.contains(child.name) {
                    return true
                }
            }
            guard depth < maxDepth else { continue }
            for child in children where child.isDirectory && !child.isSymlink {
                if child.name.hasPrefix(".") || purgeTargetNames.contains(child.name) { continue }
                let childPath = "\(dir)/\(child.name)"
                if isCloudSyncPath(childPath) { continue }
                queue.append((childPath, depth + 1))
            }
        }
        return false
    }

    private static func isSwiftPMPackagedScratchDir(_ buildPath: String) -> Bool {
        let names = Set(listImmediateChildNames(at: buildPath))
        return names.contains("checkouts") || names.contains("repositories") || names.contains("workspace-state.json")
    }

    private static func hasVerifiedBuildCacheDirTag(at dirPath: String) -> Bool {
        let tagPath = "\(dirPath)/CACHEDIR.TAG"
        guard let fh = FileHandle(forReadingAtPath: tagPath) else { return false }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 1024),
              let content = String(data: data, encoding: .utf8) else { return false }
        guard content.hasPrefix(cacheDirTagSignature) else { return false }
        return content.contains("created by cargo") || content.contains("Swift Package Manager") || purgeTargetNames.contains((dirPath as NSString).lastPathComponent)
    }

    nonisolated static func isCloudSyncPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("/library/cloudstorage")
            || lower.contains("/library/mobile documents")
            || lower.contains("/dropbox")
            || lower.contains("/onedrive")
            || lower.contains("/icloud")
    }

    private static func isSafePurgeArtifact(
        artifactPath: String,
        artifactName: String,
        parentDir: String,
        parentChildNames: Set<String>,
        launchAgentProtectedPaths: [String],
        activeProcessCommands: [String],
        gitBinary: String?
    ) -> Bool {
        // 1. vendor: ONLY allow for PHP Composer projects (protect Go/Rails/unknown vendor)
        if artifactName == "vendor" {
            guard parentChildNames.contains("composer.json") else { return false }
        }

        // 2. bin: ONLY allow for .NET projects with bin/Debug or bin/Release
        if artifactName == "bin" {
            let hasDotNetProj = parentChildNames.contains {
                $0.hasSuffix(".csproj") || $0.hasSuffix(".fsproj") || $0.hasSuffix(".vbproj")
            }
            guard hasDotNetProj else { return false }
            let binChildren = Set(listImmediateChildNames(at: artifactPath))
            guard binChildren.contains("Debug") || binChildren.contains("Release") else { return false }
        }

        // 2b. Python virtualenvs (.venv / venv): ONLY allow when a reproducible dependency manifest exists in parent
        if artifactName == ".venv" || artifactName == "venv" {
            let pythonManifests: Set<String> = [
                "pyproject.toml", "requirements.txt", "requirements-dev.txt",
                "Pipfile", "poetry.lock", "uv.lock", "setup.py", "setup.cfg",
                "environment.yml", "environment.yaml"
            ]
            guard !parentChildNames.isDisjoint(with: pythonManifests) else { return false }
        }

        // 3. Context-guarded names (build/target/dist/coverage/obj): require project indicator in parent or verified CACHEDIR.TAG
        if contextGuardedPurgeTargets.contains(artifactName) {
            let hasCacheTag = hasVerifiedBuildCacheDirTag(at: artifactPath)
            let hasProjectExt = parentChildNames.contains {
                $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") || $0.hasSuffix(".csproj")
            }
            let isInsideGitRepo = (findGitRepoRoot(for: parentDir) != nil)
            if isInsideGitRepo {
                let hasIndicator = !parentChildNames.isDisjoint(with: purgeProjectIndicators) || hasProjectExt || hasCacheTag
                guard hasIndicator else { return false }
            } else {
                // Outside Git repos, do not rely on a bare Makefile alone to classify build/dist/target as disposable
                let strongIndicators = purgeProjectIndicators.subtracting(["Makefile"])
                let hasStrongIndicator = !parentChildNames.isDisjoint(with: strongIndicators) || hasProjectExt || hasCacheTag
                guard hasStrongIndicator else { return false }
            }
        }

        // 4. Reject if artifact directory itself contains a project manifest, nested .git, or Solana/crypto *-keypair.json
        let innerNames = listImmediateChildNames(at: artifactPath)
        for inner in innerNames {
            if innerArtifactManifestBlocklist.contains(inner) {
                return false
            }
            if inner.hasSuffix("-keypair.json") {
                return false
            }
        }

        // 5. Reject if referenced by any LaunchAgent plist
        if !launchAgentProtectedPaths.isEmpty {
            let lowerArtifact = artifactPath.lowercased()
            let artifactPrefix = lowerArtifact + "/"
            for protected in launchAgentProtectedPaths {
                if protected == lowerArtifact || protected.hasPrefix(artifactPrefix) {
                    return false
                }
            }
        }

        // 6. Protect artifacts whose parent project or artifact path is actively used by a running process (Mole in-use guard)
        if isArtifactInUseByRunningProcess(artifactPath: artifactPath, parentProjectPath: parentDir, activeCommands: activeProcessCommands) {
            return false
        }

        // 7. Git tracked-files protection (Mole `mole_path_has_git_tracked_files` parity):
        // Never offer ambiguous artifact directories if Git tracks files inside them.
        if let gitBinary,
           (contextGuardedPurgeTargets.contains(artifactName) || artifactName == "vendor" || artifactName == "bin") {
            if pathHasGitTrackedFiles(artifactPath: artifactPath, gitBinary: gitBinary) {
                return false
            }
        }

        return true
    }

    nonisolated static func captureActiveProcessCommands() -> [String] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "command="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return [] }
            return text.components(separatedBy: .newlines).compactMap { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed.lowercased()
            }
        } catch {
            return []
        }
    }

    private static func isArtifactInUseByRunningProcess(
        artifactPath: String,
        parentProjectPath: String,
        activeCommands: [String]
    ) -> Bool {
        guard !activeCommands.isEmpty else { return false }
        let lowerArtifact = artifactPath.lowercased()
        let artifactName = (lowerArtifact as NSString).lastPathComponent
        let lowerParent = parentProjectPath.lowercased()

        for cmd in activeCommands {
            if cmd.contains(lowerArtifact) {
                return true
            }
            if (artifactName == "node_modules" || artifactName == ".venv" || artifactName == "venv" || artifactName == ".build"),
               lowerParent.count >= 8,
               cmd.contains(lowerParent + "/") {
                return true
            }
        }
        return false
    }

    /// Resolves a real git binary without invoking Apple's /usr/bin/git shim when CLT is absent.
    private static func resolveRealGitBinary() -> String? {
        let candidates = [
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git",
            "/Library/Developer/CommandLineTools/usr/bin/git",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func findGitRepoRoot(for path: String) -> String? {
        var current = (path as NSString).standardizingPath
        let fm = FileManager.default
        while current != "/" && !current.isEmpty {
            let dotGit = "\(current)/.git"
            if fm.fileExists(atPath: dotGit) {
                return current
            }
            let next = (current as NSString).deletingLastPathComponent
            if next == current { break }
            current = next
        }
        return nil
    }

    private static func pathHasGitTrackedFiles(artifactPath: String, gitBinary: String) -> Bool {
        let physical = URL(fileURLWithPath: artifactPath).resolvingSymlinksInPath().standardizedFileURL.path
        guard let repoRoot = findGitRepoRoot(for: physical) else { return false }
        guard physical.hasPrefix(repoRoot + "/") else { return false }
        let rel = String(physical.dropFirst(repoRoot.count + 1))
        guard !rel.isEmpty else { return false }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: gitBinary)
        proc.arguments = [
            "-c", "core.fsmonitor=false",
            "-C", repoRoot,
            "ls-files", "--", ":(top,literal,icase)\(rel)"
        ]
        var env = ProcessInfo.processInfo.environment
        env["GIT_OPTIONAL_LOCKS"] = "0"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return false }
            return !data.isEmpty
        } catch {
            return false
        }
    }

    private static func collectLaunchAgentReferencedPaths(home: String) -> [String] {
        let agentsDir = "\(home)/Library/LaunchAgents"
        var paths: [String] = []
        for fileName in listImmediateChildNames(at: agentsDir) where fileName.hasSuffix(".plist") {
            let plistPath = "\(agentsDir)/\(fileName)"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                continue
            }
            func collectString(_ val: String) {
                let expanded = (val as NSString).expandingTildeInPath
                if expanded.hasPrefix("/") {
                    paths.append(URL(fileURLWithPath: expanded).standardizedFileURL.path.lowercased())
                }
            }
            if let prog = plist["Program"] as? String { collectString(prog) }
            if let cwd = plist["WorkingDirectory"] as? String { collectString(cwd) }
            if let args = plist["ProgramArguments"] as? [String] {
                for a in args { collectString(a) }
            }
            if let env = plist["EnvironmentVariables"] as? [String: String] {
                for (_, v) in env { collectString(v) }
            }
        }
        return paths
    }

    private struct ChildEntry {
        let name: String
        let isDirectory: Bool
        let isSymlink: Bool
        let mtimeSec: Int
    }

    private static func listImmediateChildEntries(at dirPath: String) -> [ChildEntry] {
        guard let dir = opendir(dirPath) else { return [] }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        var entries: [ChildEntry] = []
        while let ent = readdir(dir) {
            let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." || name == ".DS_Store" { continue }
            var st = stat()
            guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let modeType = st.st_mode & S_IFMT
            entries.append(ChildEntry(
                name: name,
                isDirectory: modeType == S_IFDIR,
                isSymlink: modeType == S_IFLNK,
                mtimeSec: st.st_mtimespec.tv_sec
            ))
        }
        return entries
    }

    private static func latestProjectActivityTimestamp(
        parentDir: String,
        parentEntries: [ChildEntry],
        artifactPath: String,
        artifactMtime: Int
    ) -> Int {
        var latest = artifactMtime
        for entry in parentEntries {
            if purgeTargetNames.contains(entry.name) || entry.name == ".git" { continue }
            if entry.mtimeSec > latest {
                latest = entry.mtimeSec
            }
        }
        // Bounded deep check inside the artifact directory (up to 64 immediate/level-2 entries) for recent build output
        var inspected = 0
        for child in listImmediateChildEntries(at: artifactPath) {
            if child.mtimeSec > latest { latest = child.mtimeSec }
            inspected += 1
            if inspected >= 64 { break }
        }
        return latest
    }

    // MARK: - Semantic AI Model & Simulator Parsers

    private static func parseSemanticChildren(
        kind: JunkSubItemParserKind,
        rootPath: String,
        spec: CandidateSpec,
        control: FileOperationCancellation
    ) -> (children: [JunkItem], summaryNote: String?) {
        switch kind {
        case .none:
            return ([], nil)
        case .huggingFace:
            return parseHuggingFaceChildren(rootPath: rootPath, spec: spec, control: control)
        case .ollama:
            return parseOllamaChildren(rootPath: rootPath, spec: spec, control: control)
        case .lmStudio:
            return parseLMStudioChildren(rootPath: rootPath, spec: spec, control: control)
        case .modelScope:
            return parseModelScopeChildren(rootPath: rootPath, spec: spec, control: control)
        case .pytorch:
            return parsePyTorchChildren(rootPath: rootPath, spec: spec, control: control)
        case .iosSimulator:
            return parseIOSSimulatorChildren(rootPath: rootPath, spec: spec, control: control)
        }
    }

    private static func formatIdleDaysHint(from mtimeSec: Int) -> String {
        let nowSec = Int(Date().timeIntervalSince1970)
        let days = max(0, (nowSec - mtimeSec) / 86400)
        if days == 0 { return L("今天使用过", "Used today") }
        if days < 7 { return L("\(days) 天前使用", "Used \(days)d ago") }
        return L("闲置 \(days) 天", "Idle \(days)d")
    }

    private static func classifyModelFromDirectory(
        snapshotDir: String?,
        repoName: String
    ) -> (tag: String, style: JunkItemTagStyle, typeDesc: String) {
        let lowerRepo = repoName.lowercased()
        let quantSuffix = extractQuantizationHint(from: repoName)

        func withQuant(_ base: String) -> String {
            guard let q = quantSuffix else { return base }
            return "\(base) · \(q)"
        }

        if let dir = snapshotDir {
            let fm = FileManager.default
            if fm.fileExists(atPath: "\(dir)/model_index.json") {
                return (withQuant(L("图像/视频生成", "Diffusion")), .diffusion, L("Diffusers 生成模型", "Diffusers generative model"))
            }
            if fm.fileExists(atPath: "\(dir)/modules.json") || fm.fileExists(atPath: "\(dir)/config_sentence_transformers.json") {
                return (withQuant("Embedding"), .embedding, L("文本向量模型", "Sentence embedding model"))
            }
            let configPath = "\(dir)/config.json"
            if let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let modelType = (json["model_type"] as? String ?? "").lowercased()
                let archs = (json["architectures"] as? [String] ?? []).joined(separator: " ").lowercased()
                let combined = "\(modelType) \(archs) \(lowerRepo)"

                if combined.contains("vl") && (combined.contains("qwen") || combined.contains("intern") || combined.contains("minicpm") || combined.contains("glm"))
                    || combined.contains("llava") || combined.contains("pixtral") || combined.contains("paligemma")
                    || combined.contains("idefics") || combined.contains("florence") || combined.contains("vision2seq")
                    || combined.contains("conditionalgeneration") && combined.contains("vision")
                    || combined.contains("clip") || combined.contains("siglip") || combined.contains("blip")
                    || combined.contains("sam") || combined.contains("yolo") || combined.contains("dinov2") {
                    return (withQuant(L("多模态 VLM", "VLM")), .vlm, L("视觉/多模态模型", "Vision / multimodal model"))
                }
                if combined.contains("whisper") || combined.contains("wav2vec") || combined.contains("hubert")
                    || combined.contains("bark") || combined.contains("speech") || combined.contains("audio")
                    || combined.contains("tts") || combined.contains("asr") || combined.contains("cosyvoice")
                    || combined.contains("kokoro") || combined.contains("sensevoice") {
                    return (withQuant(L("语音模型", "Audio")), .audio, L("语音识别 / 合成模型", "Speech ASR / TTS model"))
                }
                if combined.contains("rerank") || combined.contains("bge") || combined.contains("gte-")
                    || combined.contains("e5-") || combined.contains("nomic-embed") || combined.contains("m3e")
                    || combined.contains("embedding") || combined.contains("sequenceclassification") {
                    return (withQuant("Embedding"), .embedding, L("向量 / 重排模型", "Embedding / rerank model"))
                }
                if combined.contains("causallm") || combined.contains("llama") || combined.contains("qwen")
                    || combined.contains("mistral") || combined.contains("mixtral") || combined.contains("gemma")
                    || combined.contains("deepseek") || combined.contains("phi") || combined.contains("gpt")
                    || combined.contains("chatglm") || combined.contains("baichuan") || combined.contains("internlm")
                    || combined.contains("starcoder") || combined.contains("olmo") || combined.contains("cohere") {
                    return (withQuant("LLM"), .llm, L("大语言模型", "Large language model"))
                }
            }
        }

        // Fallback heuristic from repo/file name
        if lowerRepo.contains("flux") || lowerRepo.contains("sdxl") || lowerRepo.contains("stable-diffusion")
            || lowerRepo.contains("controlnet") || lowerRepo.contains("lora") || lowerRepo.contains("wan2")
            || lowerRepo.contains("cogvideo") || lowerRepo.contains("hunyuanvideo") || lowerRepo.contains("vae") {
            return (withQuant(L("图像/视频生成", "Diffusion")), .diffusion, L("图像 / 视频生成模型", "Image / video diffusion model"))
        }
        if lowerRepo.contains("whisper") || lowerRepo.contains("tts") || lowerRepo.contains("asr")
            || lowerRepo.contains("bark") || lowerRepo.contains("cosyvoice") || lowerRepo.contains("kokoro")
            || lowerRepo.contains("sensevoice") || lowerRepo.contains("funasr") || lowerRepo.contains("wav2vec") {
            return (withQuant(L("语音模型", "Audio")), .audio, L("语音模型", "Audio / speech model"))
        }
        if lowerRepo.contains("embed") || lowerRepo.contains("bge") || lowerRepo.contains("rerank")
            || lowerRepo.contains("m3e") || lowerRepo.contains("gte") || lowerRepo.contains("e5") {
            return (withQuant("Embedding"), .embedding, L("向量 / 重排模型", "Embedding / rerank model"))
        }
        if lowerRepo.contains("-vl") || lowerRepo.contains("vl-") || lowerRepo.contains("llava")
            || lowerRepo.contains("vision") || lowerRepo.contains("clip") || lowerRepo.contains("siglip")
            || lowerRepo.contains("ocr") || lowerRepo.contains("moondream") {
            return (withQuant(L("多模态 VLM", "VLM")), .vlm, L("视觉 / 多模态模型", "Vision / multimodal model"))
        }
        if lowerRepo.contains("llama") || lowerRepo.contains("qwen") || lowerRepo.contains("deepseek")
            || lowerRepo.contains("mistral") || lowerRepo.contains("gemma") || lowerRepo.contains("phi")
            || lowerRepo.contains("glm") || lowerRepo.contains("yi-") || lowerRepo.contains("coder")
            || lowerRepo.contains("instruct") || lowerRepo.contains("chat") {
            return (withQuant("LLM"), .llm, L("大语言模型", "Large language model"))
        }

        return (withQuant(L("模型", "Model")), .modelOther, L("本地 AI 模型", "Local AI model"))
    }

    private static func extractQuantizationHint(from text: String) -> String? {
        let patterns = [
            "Q2_K", "Q3_K_S", "Q3_K_M", "Q3_K_L",
            "Q4_0", "Q4_K_S", "Q4_K_M", "IQ4_XS", "IQ4_NL",
            "Q5_0", "Q5_K_S", "Q5_K_M",
            "Q6_K", "Q8_0", "FP8", "FP16", "BF16", "F16",
            "AWQ", "GPTQ", "EXL2", "4bit", "8bit", "6bit", "3bit", "MLX"
        ]
        let upper = text.uppercased()
        for pat in patterns {
            if upper.contains(pat.uppercased()) {
                return pat
            }
        }
        return nil
    }

    private static func latestSnapshotDir(inside hfRepoDir: String) -> String? {
        let snapshotsPath = "\(hfRepoDir)/snapshots"
        let snaps = listImmediateChildEntries(at: snapshotsPath).filter { $0.isDirectory && !$0.isSymlink }
        guard let newest = snaps.max(by: { $0.mtimeSec < $1.mtimeSec }) else { return nil }
        return "\(snapshotsPath)/\(newest.name)"
    }

    private static func isHuggingFaceRepoDirName(_ name: String) -> Bool {
        name.hasPrefix("models--") || name.hasPrefix("datasets--") || name.hasPrefix("spaces--") || name.hasPrefix("kernels--")
    }

    private static func resolveRealPath(_ path: String) -> String? {
        guard let ptr = realpath(path, nil) else { return nil }
        defer { free(ptr) }
        return String(cString: ptr)
    }

    /// Collects resolved paths inside `sharedBlobsRealPrefix` (i.e. `<hub>/blobs/`) referenced by symlinks under a HF repo.
    private static func collectHuggingFaceSharedBlobs(
        inRepo repoPath: String,
        sharedBlobsRealPrefix: String,
        control: FileOperationCancellation?
    ) -> Set<String> {
        var referenced = Set<String>()
        var stack: [String] = ["\(repoPath)/snapshots", "\(repoPath)/blobs"]

        while !stack.isEmpty {
            if control?.isCancelled == true { break }
            let current = stack.removeLast()
            guard let dir = opendir(current) else { continue }
            let fd = dirfd(dir)
            while let ent = readdir(dir) {
                if control?.isCancelled == true { break }
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                let fullPath = "\(current)/\(name)"
                var st = stat()
                guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK {
                    if let target = resolveRealPath(fullPath), target.hasPrefix(sharedBlobsRealPrefix) {
                        referenced.insert(target)
                    }
                } else if modeType == S_IFDIR {
                    stack.append(fullPath)
                }
            }
            closedir(dir)
        }
        return referenced
    }

    /// Measures a directory while following symlinks to regular files (deduplicated by resolved path), used for HF snapshots drill-down.
    private static func measureDirectoryFollowingSymlinks(path: String, control: FileOperationCancellation) -> (bytes: Int64, files: Int) {
        var totalBytes: Int64 = 0
        var totalFiles = 0
        var seenTargets = Set<String>()
        var stack: [String] = [path]

        while !stack.isEmpty && !control.isCancelled {
            let current = stack.removeLast()
            guard let dir = opendir(current) else { continue }
            let fd = dirfd(dir)
            while !control.isCancelled, let ent = readdir(dir) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                let fullPath = current == "/" ? "/" + name : current + "/" + name
                var st = stat()
                if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK {
                    guard let target = resolveRealPath(fullPath) else { continue }
                    var targetSt = stat()
                    guard stat(target, &targetSt) == 0, (targetSt.st_mode & S_IFMT) == S_IFREG else { continue }
                    if seenTargets.insert(target).inserted {
                        totalBytes += Int64(targetSt.st_blocks) * 512
                        totalFiles += 1
                    }
                } else if modeType == S_IFDIR {
                    stack.append(fullPath)
                } else if modeType == S_IFREG {
                    if seenTargets.insert(fullPath).inserted {
                        totalBytes += Int64(st.st_blocks) * 512
                        totalFiles += 1
                    }
                }
            }
            closedir(dir)
        }
        return (totalBytes, totalFiles)
    }

    private static func parseHuggingFaceChildren(
        rootPath: String,
        spec: CandidateSpec,
        control: FileOperationCancellation
    ) -> (children: [JunkItem], summaryNote: String?) {
        var items: [JunkItem] = []
        var modelCount = 0
        var datasetCount = 0

        let hubPath = "\(rootPath)/hub"
        let hubURL = URL(fileURLWithPath: hubPath)
        let sharedBlobsPath = "\(hubPath)/blobs"
        let sharedBlobsRealPath: String? = {
            var st = stat()
            guard stat(sharedBlobsPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
            return resolveRealPath(sharedBlobsPath)
        }()
        let sharedBlobsRealPrefix = sharedBlobsRealPath.map { $0.hasSuffix("/") ? $0 : $0 + "/" }

        // Pre-pass: collect repo metadata & shared blob references so we can detect cross-repo sharing and orphan blobs.
        struct HFRepoCandidate {
            let entry: ChildEntry
            let fullPath: String
            let localBytes: Int64
            let localFiles: Int
            let sharedBlobs: Set<String>
            let sharedBytes: Int64
        }

        var repoCandidates: [HFRepoCandidate] = []
        var sharedBlobRefCounts: [String: Int] = [:]
        var sharedBlobSizeCache: [String: Int64] = [:]

        let hubEntries = listImmediateChildEntries(at: hubPath)
        for entry in hubEntries {
            guard !control.isCancelled else { break }
            guard entry.isDirectory && !entry.isSymlink else { continue }
            let name = entry.name
            let fullPath = "\(hubPath)/\(name)"

            if isHuggingFaceRepoDirName(name) {
                let measured = measureDirectory(path: fullPath, control: control)
                var referencedShared = Set<String>()
                var sharedBytes: Int64 = 0
                if let prefix = sharedBlobsRealPrefix {
                    referencedShared = collectHuggingFaceSharedBlobs(inRepo: fullPath, sharedBlobsRealPrefix: prefix, control: control)
                    for blobPath in referencedShared {
                        sharedBlobRefCounts[blobPath, default: 0] += 1
                        if let cached = sharedBlobSizeCache[blobPath] {
                            sharedBytes += cached
                        } else {
                            var st = stat()
                            let sz: Int64 = (lstat(blobPath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG) ? Int64(st.st_blocks) * 512 : 0
                            sharedBlobSizeCache[blobPath] = sz
                            sharedBytes += sz
                        }
                    }
                }
                guard measured.bytes + sharedBytes > 0 else { continue }
                repoCandidates.append(HFRepoCandidate(
                    entry: entry,
                    fullPath: fullPath,
                    localBytes: measured.bytes,
                    localFiles: measured.files,
                    sharedBlobs: referencedShared,
                    sharedBytes: sharedBytes
                ))
            } else if name != "blobs" && name != ".locks" {
                // Surface any unexpected large folder inside hub/ so nothing goes unaccounted for
                let measured = measureDirectory(path: fullPath, control: control)
                guard measured.bytes >= 10 * 1024 * 1024 else { continue }
                items.append(JunkItem(
                    id: fullPath,
                    category: spec.category,
                    name: "hub/\(name)",
                    detail: L("Hugging Face Hub 其他缓存目录", "Other Hugging Face Hub cache folder"),
                    url: URL(fileURLWithPath: fullPath),
                    bytes: measured.bytes,
                    fileCount: measured.files,
                    safety: .review,
                    defaultSelected: false,
                    emptiesContentsDirectly: false,
                    modified: Date(timeIntervalSince1970: TimeInterval(entry.mtimeSec)),
                    tagText: L("缓存", "Cache"),
                    tagStyle: .info,
                    isDirectory: true,
                    isExpandable: true,
                    fileIdentity: captureFileIdentity(at: fullPath),
                    runningGuardTokens: spec.runningGuardTokens
                ))
            }
        }

        for cand in repoCandidates {
            let name = cand.entry.name
            let fullPath = cand.fullPath
            let parts = name.components(separatedBy: "--")
            let kindPrefix = parts.first ?? "models"
            let repoDisplay: String
            if parts.count >= 3 {
                repoDisplay = "\(parts[1])/\(parts.dropFirst(2).joined(separator: "/"))"
            } else if parts.count == 2 {
                repoDisplay = parts[1]
            } else {
                repoDisplay = name
            }

            // Use most recent mtime across repo dir, refs, and snapshots
            var latestMtime = cand.entry.mtimeSec
            for sub in listImmediateChildEntries(at: "\(fullPath)/snapshots") where sub.mtimeSec > latestMtime {
                latestMtime = sub.mtimeSec
            }
            for sub in listImmediateChildEntries(at: "\(fullPath)/refs") where sub.mtimeSec > latestMtime {
                latestMtime = sub.mtimeSec
            }
            let idleText = formatIdleDaysHint(from: latestMtime)

            let hasCrossRepoShared = cand.sharedBlobs.contains { (sharedBlobRefCounts[$0] ?? 0) > 1 }
            let sharedHint: String
            if hasCrossRepoShared {
                sharedHint = L(" · 含共用权重（删时自动保留其他模型所需块）", " · shares blobs (other models stay safe)")
            } else if cand.sharedBytes > 0 {
                sharedHint = L(" · 含共享池权重（清理时一并回收）", " · includes hub/blobs weights")
            } else {
                sharedHint = ""
            }

            let tagText: String
            let tagStyle: JunkItemTagStyle
            let detail: String

            if kindPrefix == "datasets" {
                datasetCount += 1
                tagText = L("数据集", "Dataset")
                tagStyle = .dataset
                detail = "\(idleText) · Hugging Face \(L("数据集", "Dataset"))\(sharedHint)"
            } else if kindPrefix == "spaces" {
                tagText = "Space"
                tagStyle = .info
                detail = "\(idleText) · Hugging Face Space\(sharedHint)"
            } else if kindPrefix == "kernels" {
                tagText = "Kernel"
                tagStyle = .info
                detail = "\(idleText) · Hugging Face Kernel\(sharedHint)"
            } else {
                modelCount += 1
                let snapDir = latestSnapshotDir(inside: fullPath)
                let cls = classifyModelFromDirectory(snapshotDir: snapDir, repoName: repoDisplay)
                tagText = cls.tag
                tagStyle = cls.style
                detail = "\(idleText) · \(cls.typeDesc)\(sharedHint)"
            }

            let repoURL = URL(fileURLWithPath: fullPath)
            let strategy: JunkCleanupStrategy = (sharedBlobsRealPath != nil)
                ? .huggingFaceRepo(repoURL: repoURL, hubRootURL: hubURL)
                : .trashURL

            items.append(JunkItem(
                id: fullPath,
                category: spec.category,
                name: repoDisplay,
                detail: detail,
                url: repoURL,
                bytes: cand.localBytes + cand.sharedBytes,
                fileCount: cand.localFiles + cand.sharedBlobs.count,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                modified: Date(timeIntervalSince1970: TimeInterval(latestMtime)),
                tagText: tagText,
                tagStyle: tagStyle,
                isDirectory: true,
                isExpandable: true,
                cleanupStrategy: strategy,
                fileIdentity: captureFileIdentity(at: fullPath),
                runningGuardTokens: spec.runningGuardTokens
            ))
        }

        // Surface any unreferenced orphan blobs inside hub/blobs/ (e.g. from previously deleted repos or aborted downloads)
        if let sharedBlobsDir = sharedBlobsRealPath {
            var orphanBytes: Int64 = 0
            var orphanCount = 0
            var latestOrphanMtime = 0
            var stack: [String] = [sharedBlobsDir]
            while !stack.isEmpty && !control.isCancelled {
                let current = stack.removeLast()
                guard let dir = opendir(current) else { continue }
                let fd = dirfd(dir)
                while !control.isCancelled, let ent = readdir(dir) {
                    let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                        ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                    }
                    if name == "." || name == ".." || name.hasPrefix(".") || name == "CACHEDIR.TAG" { continue }
                    let fullPath = "\(current)/\(name)"
                    var st = stat()
                    guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                    let modeType = st.st_mode & S_IFMT
                    if modeType == S_IFDIR {
                        stack.append(fullPath)
                    } else if modeType == S_IFREG {
                        if sharedBlobRefCounts[fullPath] == nil {
                            orphanBytes += Int64(st.st_blocks) * 512
                            orphanCount += 1
                            if st.st_mtimespec.tv_sec > latestOrphanMtime {
                                latestOrphanMtime = st.st_mtimespec.tv_sec
                            }
                        }
                    }
                }
                closedir(dir)
            }
            if orphanBytes >= 1 * 1024 * 1024 {
                items.append(JunkItem(
                    id: "hf-orphan-blobs::\(sharedBlobsPath)",
                    category: spec.category,
                    name: L("未被引用的共享权重 (hub/blobs)", "Unreferenced Shared Blobs (hub/blobs)"),
                    detail: L("\(orphanCount) 个孤立权重文件，未被任何现有模型引用，可安全回收", "\(orphanCount) orphan blob(s) not referenced by any local model"),
                    url: URL(fileURLWithPath: sharedBlobsPath),
                    bytes: orphanBytes,
                    fileCount: orphanCount,
                    safety: .review,
                    defaultSelected: false,
                    emptiesContentsDirectly: false,
                    modified: latestOrphanMtime > 0 ? Date(timeIntervalSince1970: TimeInterval(latestOrphanMtime)) : nil,
                    tagText: L("孤立权重", "Orphan Blobs"),
                    tagStyle: .info,
                    isDirectory: false,
                    isExpandable: false,
                    cleanupStrategy: .huggingFaceOrphanBlobs(hubRootURL: hubURL),
                    fileIdentity: captureFileIdentity(at: sharedBlobsPath),
                    runningGuardTokens: spec.runningGuardTokens
                ))
            }
        }

        // Also surface non-hub significant subdirectories (e.g. xet/, datasets/, transformers/) if >= 10 MB
        for entry in listImmediateChildEntries(at: rootPath) {
            guard !control.isCancelled else { break }
            guard entry.isDirectory && !entry.isSymlink && entry.name != "hub" else { continue }
            let fullPath = "\(rootPath)/\(entry.name)"
            let measured = measureDirectory(path: fullPath, control: control)
            guard measured.bytes >= 10 * 1024 * 1024 else { continue }
            items.append(JunkItem(
                id: fullPath,
                category: spec.category,
                name: entry.name,
                detail: L("Hugging Face 辅助缓存目录", "Hugging Face auxiliary cache"),
                url: URL(fileURLWithPath: fullPath),
                bytes: measured.bytes,
                fileCount: measured.files,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                modified: Date(timeIntervalSince1970: TimeInterval(entry.mtimeSec)),
                tagText: L("缓存", "Cache"),
                tagStyle: .info,
                isDirectory: true,
                isExpandable: true,
                fileIdentity: captureFileIdentity(at: fullPath),
                runningGuardTokens: spec.runningGuardTokens
            ))
        }

        items.sort { $0.bytes > $1.bytes }
        var noteParts: [String] = []
        if modelCount > 0 { noteParts.append(L("\(modelCount) 个模型", "\(modelCount) models")) }
        if datasetCount > 0 { noteParts.append(L("\(datasetCount) 个数据集", "\(datasetCount) datasets")) }
        let summary = noteParts.isEmpty
            ? spec.detail
            : L("已识别 \(noteParts.joined(separator: "、")) · 展开可按模型勾选清理", "Detected \(noteParts.joined(separator: ", ")) · expand to select per model")
        return (items, summary)
    }

    /// Safely removes a Hugging Face repo folder and trashes any blobs in `<hub>/blobs/` no longer referenced by remaining repos.
    nonisolated static func cleanHuggingFaceRepo(repoURL: URL, hubRootURL: URL, fm: FileManager) throws -> Int64 {
        let sharedBlobsPath = hubRootURL.appendingPathComponent("blobs", isDirectory: true).path
        let sharedBlobsRealPath = resolveRealPath(sharedBlobsPath)
        let sharedBlobsRealPrefix = sharedBlobsRealPath.map { $0.hasSuffix("/") ? $0 : $0 + "/" }

        let localSize = measureDirectory(path: repoURL.path, control: FileOperationCancellation()).bytes
        let targetBlobs: Set<String>
        if let prefix = sharedBlobsRealPrefix {
            targetBlobs = collectHuggingFaceSharedBlobs(inRepo: repoURL.path, sharedBlobsRealPrefix: prefix, control: nil)
        } else {
            targetBlobs = []
        }

        try fm.trashItem(at: repoURL, resultingItemURL: nil)
        var reclaimedBytes = localSize

        guard let prefix = sharedBlobsRealPrefix, !targetBlobs.isEmpty else {
            return reclaimedBytes
        }

        var stillReferenced = Set<String>()
        for entry in listImmediateChildEntries(at: hubRootURL.path) where entry.isDirectory && !entry.isSymlink {
            guard isHuggingFaceRepoDirName(entry.name) else { continue }
            let otherRepoPath = hubRootURL.appendingPathComponent(entry.name).path
            stillReferenced.formUnion(collectHuggingFaceSharedBlobs(inRepo: otherRepoPath, sharedBlobsRealPrefix: prefix, control: nil))
        }

        for blobPath in targetBlobs where !stillReferenced.contains(blobPath) {
            var st = stat()
            if lstat(blobPath, &st) == 0 {
                let sz = Int64(st.st_blocks) * 512
                if (try? fm.trashItem(at: URL(fileURLWithPath: blobPath), resultingItemURL: nil)) != nil {
                    reclaimedBytes += sz
                }
            }
        }
        return reclaimedBytes
    }

    /// Safely trashes all unreferenced orphan blobs inside `<hub>/blobs/` while preserving every blob referenced by any repo.
    nonisolated static func cleanHuggingFaceOrphanBlobs(hubRootURL: URL, fm: FileManager) throws -> Int64 {
        let sharedBlobsPath = hubRootURL.appendingPathComponent("blobs", isDirectory: true).path
        guard let sharedBlobsDir = resolveRealPath(sharedBlobsPath) else { return 0 }
        let prefix = sharedBlobsDir.hasSuffix("/") ? sharedBlobsDir : sharedBlobsDir + "/"

        var stillReferenced = Set<String>()
        for entry in listImmediateChildEntries(at: hubRootURL.path) where entry.isDirectory && !entry.isSymlink {
            guard isHuggingFaceRepoDirName(entry.name) else { continue }
            let repoPath = hubRootURL.appendingPathComponent(entry.name).path
            stillReferenced.formUnion(collectHuggingFaceSharedBlobs(inRepo: repoPath, sharedBlobsRealPrefix: prefix, control: nil))
        }

        var reclaimedBytes: Int64 = 0
        var stack: [String] = [sharedBlobsDir]
        while !stack.isEmpty {
            let current = stack.removeLast()
            guard let dir = opendir(current) else { continue }
            let fd = dirfd(dir)
            while let ent = readdir(dir) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." || name.hasPrefix(".") || name == "CACHEDIR.TAG" { continue }
                let fullPath = "\(current)/\(name)"
                var st = stat()
                guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFDIR {
                    stack.append(fullPath)
                } else if modeType == S_IFREG, !stillReferenced.contains(fullPath) {
                    let sz = Int64(st.st_blocks) * 512
                    if (try? fm.trashItem(at: URL(fileURLWithPath: fullPath), resultingItemURL: nil)) != nil {
                        reclaimedBytes += sz
                    }
                }
            }
            closedir(dir)
        }
        return reclaimedBytes
    }

    private static func parseOllamaChildren(
        rootPath: String,
        spec: CandidateSpec,
        control: FileOperationCancellation
    ) -> (children: [JunkItem], summaryNote: String?) {
        let manifestsRoot = "\(rootPath)/manifests"
        let blobsRoot = "\(rootPath)/blobs"
        let modelsRootURL = URL(fileURLWithPath: rootPath)
        var items: [JunkItem] = []

        var stack: [String] = [manifestsRoot]
        while !stack.isEmpty && !control.isCancelled {
            let dir = stack.removeLast()
            for entry in listImmediateChildEntries(at: dir) {
                let fullPath = "\(dir)/\(entry.name)"
                if entry.isDirectory && !entry.isSymlink {
                    stack.append(fullPath)
                } else if !entry.isDirectory && !entry.isSymlink {
                    // Relative path like registry.ollama.ai/library/qwen2.5/14b
                    let rel = String(fullPath.dropFirst(manifestsRoot.count + 1))
                    let comps = rel.split(separator: "/").map(String.init)
                    guard comps.count >= 2 else { continue }
                    let tag = comps.last ?? "latest"
                    let modelName: String
                    if comps.count >= 4 && comps[1] == "library" {
                        modelName = comps[2]
                    } else if comps.count >= 3 {
                        modelName = comps.dropFirst().dropLast().joined(separator: "/")
                    } else {
                        modelName = comps[0]
                    }
                    let displayName = "\(modelName):\(tag)"

                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: fullPath)),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                    var digests: [String] = []
                    var fallbackBytes: Int64 = 0
                    if let cfg = json["config"] as? [String: Any] {
                        if let d = cfg["digest"] as? String { digests.append(d) }
                        if let sz = cfg["size"] as? NSNumber { fallbackBytes += sz.int64Value }
                    }
                    if let layers = json["layers"] as? [[String: Any]] {
                        for layer in layers {
                            if let d = layer["digest"] as? String { digests.append(d) }
                            if let sz = layer["size"] as? NSNumber { fallbackBytes += sz.int64Value }
                        }
                    }

                    var actualBytes: Int64 = 0
                    var blobFiles = 1
                    for digest in Set(digests) {
                        let blobName = digest.replacingOccurrences(of: ":", with: "-")
                        let blobPath = "\(blobsRoot)/\(blobName)"
                        var st = stat()
                        if lstat(blobPath, &st) == 0 {
                            actualBytes += Int64(st.st_blocks) * 512
                            blobFiles += 1
                        }
                    }
                    let totalBytes = actualBytes > 0 ? actualBytes : fallbackBytes
                    let cls = classifyModelFromDirectory(snapshotDir: nil, repoName: displayName)
                    let idleText = formatIdleDaysHint(from: entry.mtimeSec)
                    let manifestURL = URL(fileURLWithPath: fullPath)

                    items.append(JunkItem(
                        id: "ollama::\(fullPath)",
                        category: spec.category,
                        name: displayName,
                        detail: "\(idleText) · Ollama \(cls.typeDesc)（\(L("清理时自动回收孤立权重", "auto-reclaims unused blobs"))）",
                        url: manifestURL,
                        bytes: totalBytes,
                        fileCount: blobFiles,
                        safety: .review,
                        defaultSelected: false,
                        emptiesContentsDirectly: false,
                        modified: Date(timeIntervalSince1970: TimeInterval(entry.mtimeSec)),
                        tagText: cls.tag,
                        tagStyle: cls.style,
                        isDirectory: false,
                        isExpandable: false,
                        cleanupStrategy: .ollamaManifest(manifestURL: manifestURL, modelsRootURL: modelsRootURL),
                        fileIdentity: captureFileIdentity(at: fullPath),
                        runningGuardTokens: spec.runningGuardTokens
                    ))
                }
            }
        }

        items.sort { $0.bytes > $1.bytes }
        let summary = items.isEmpty
            ? spec.detail
            : L("已识别 \(items.count) 个 Ollama 模型 · 展开可单独清理并回收权重", "Detected \(items.count) Ollama models · expand to remove individually")
        return (items, summary)
    }

    /// Safely removes an Ollama model manifest and moves any newly unreferenced blobs to Trash.
    nonisolated static func cleanOllamaModel(manifestURL: URL, modelsRootURL: URL, fm: FileManager) throws -> Int64 {
        let blobsDir = modelsRootURL.appendingPathComponent("blobs", isDirectory: true)
        let manifestsDir = modelsRootURL.appendingPathComponent("manifests", isDirectory: true)

        func collectDigests(fromManifest fileURL: URL) -> Set<String> {
            guard let data = try? Data(contentsOf: fileURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
            var set = Set<String>()
            if let cfg = json["config"] as? [String: Any], let d = cfg["digest"] as? String {
                set.insert(d.replacingOccurrences(of: ":", with: "-"))
            }
            if let layers = json["layers"] as? [[String: Any]] {
                for l in layers {
                    if let d = l["digest"] as? String {
                        set.insert(d.replacingOccurrences(of: ":", with: "-"))
                    }
                }
            }
            return set
        }

        let targetDigests = collectDigests(fromManifest: manifestURL)
        try fm.trashItem(at: manifestURL, resultingItemURL: nil)

        // Collect all digests still referenced by any remaining manifest
        var stillReferenced = Set<String>()
        if let enumerator = fm.enumerator(at: manifestsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    stillReferenced.formUnion(collectDigests(fromManifest: fileURL))
                }
            }
        }

        var reclaimedBytes: Int64 = 0
        for blobName in targetDigests where !stillReferenced.contains(blobName) {
            let blobURL = blobsDir.appendingPathComponent(blobName)
            var st = stat()
            if lstat(blobURL.path, &st) == 0 {
                let sz = Int64(st.st_blocks) * 512
                if (try? fm.trashItem(at: blobURL, resultingItemURL: nil)) != nil {
                    reclaimedBytes += sz
                }
            }
        }
        return reclaimedBytes
    }

    private static func parseLMStudioChildren(
        rootPath: String,
        spec: CandidateSpec,
        control: FileOperationCancellation
    ) -> (children: [JunkItem], summaryNote: String?) {
        var items: [JunkItem] = []

        func scanDir(_ dirPath: String, depth: Int) {
            guard depth <= 3, !control.isCancelled else { return }
            let entries = listImmediateChildEntries(at: dirPath)
            let namesSet = Set(entries.map(\.name))

            // If this folder is a self-contained MLX/Transformers model folder (config.json + safetensors)
            if depth >= 1 && namesSet.contains("config.json") && entries.contains(where: { $0.name.hasSuffix(".safetensors") }) {
                let measured = measureDirectory(path: dirPath, control: control)
                guard measured.bytes > 0 else { return }
                let rel = String(dirPath.dropFirst(rootPath.count + 1))
                let cls = classifyModelFromDirectory(snapshotDir: dirPath, repoName: rel)
                var st = stat()
                let mtime = (lstat(dirPath, &st) == 0) ? st.st_mtimespec.tv_sec : Int(Date().timeIntervalSince1970)
                items.append(JunkItem(
                    id: dirPath,
                    category: spec.category,
                    name: rel,
                    detail: "\(formatIdleDaysHint(from: mtime)) · LM Studio \(cls.typeDesc)",
                    url: URL(fileURLWithPath: dirPath),
                    bytes: measured.bytes,
                    fileCount: measured.files,
                    safety: .review,
                    defaultSelected: false,
                    emptiesContentsDirectly: false,
                    modified: Date(timeIntervalSince1970: TimeInterval(mtime)),
                    tagText: cls.tag,
                    tagStyle: cls.style,
                    isDirectory: true,
                    isExpandable: true,
                    fileIdentity: captureFileIdentity(at: dirPath),
                    runningGuardTokens: spec.runningGuardTokens
                ))
                return
            }

            for entry in entries {
                guard !control.isCancelled else { break }
                let fullPath = "\(dirPath)/\(entry.name)"
                if entry.isDirectory && !entry.isSymlink {
                    scanDir(fullPath, depth: depth + 1)
                } else if !entry.isDirectory && !entry.isSymlink && entry.name.lowercased().hasSuffix(".gguf") {
                    var st = stat()
                    guard lstat(fullPath, &st) == 0 else { continue }
                    let bytes = Int64(st.st_blocks) * 512
                    let relParent = (dirPath.count > rootPath.count) ? String(dirPath.dropFirst(rootPath.count + 1)) : ""
                    let displayName = relParent.isEmpty ? entry.name : "\(relParent)/\(entry.name)"
                    let cls = classifyModelFromDirectory(snapshotDir: nil, repoName: displayName)
                    items.append(JunkItem(
                        id: fullPath,
                        category: spec.category,
                        name: entry.name,
                        detail: "\(formatIdleDaysHint(from: entry.mtimeSec)) · GGUF \(relParent.isEmpty ? "" : "(\(relParent))")",
                        url: URL(fileURLWithPath: fullPath),
                        bytes: bytes,
                        fileCount: 1,
                        safety: .review,
                        defaultSelected: false,
                        emptiesContentsDirectly: false,
                        modified: Date(timeIntervalSince1970: TimeInterval(entry.mtimeSec)),
                        tagText: cls.tag,
                        tagStyle: cls.style,
                        isDirectory: false,
                        isExpandable: false,
                        fileIdentity: captureFileIdentity(at: fullPath),
                        runningGuardTokens: spec.runningGuardTokens
                    ))
                }
            }
        }

        scanDir(rootPath, depth: 0)
        items.sort { $0.bytes > $1.bytes }
        let summary = items.isEmpty
            ? spec.detail
            : L("已识别 \(items.count) 个 LM Studio 模型 · 展开可按模型勾选", "Detected \(items.count) LM Studio models · expand to select per model")
        return (items, summary)
    }

    private static func parseModelScopeChildren(
        rootPath: String,
        spec: CandidateSpec,
        control: FileOperationCancellation
    ) -> (children: [JunkItem], summaryNote: String?) {
        var items: [JunkItem] = []
        let candidates = ["\(rootPath)/hub/models", "\(rootPath)/hub"]
        var visited = Set<String>()

        for base in candidates {
            for orgEntry in listImmediateChildEntries(at: base) where orgEntry.isDirectory && !orgEntry.isSymlink {
                guard !control.isCancelled else { break }
                if orgEntry.name == "models" || orgEntry.name.hasPrefix(".") { continue }
                let orgPath = "\(base)/\(orgEntry.name)"
                for repoEntry in listImmediateChildEntries(at: orgPath) where repoEntry.isDirectory && !repoEntry.isSymlink {
                    guard !control.isCancelled else { break }
                    let repoPath = "\(orgPath)/\(repoEntry.name)"
                    guard visited.insert(repoPath.lowercased()).inserted else { continue }
                    let measured = measureDirectory(path: repoPath, control: control)
                    guard measured.bytes >= 1 * 1024 * 1024 else { continue }
                    let displayName = "\(orgEntry.name)/\(repoEntry.name)"
                    let cls = classifyModelFromDirectory(snapshotDir: repoPath, repoName: displayName)
                    items.append(JunkItem(
                        id: repoPath,
                        category: spec.category,
                        name: displayName,
                        detail: "\(formatIdleDaysHint(from: repoEntry.mtimeSec)) · ModelScope \(cls.typeDesc)",
                        url: URL(fileURLWithPath: repoPath),
                        bytes: measured.bytes,
                        fileCount: measured.files,
                        safety: .review,
                        defaultSelected: false,
                        emptiesContentsDirectly: false,
                        modified: Date(timeIntervalSince1970: TimeInterval(repoEntry.mtimeSec)),
                        tagText: cls.tag,
                        tagStyle: cls.style,
                        isDirectory: true,
                        isExpandable: true,
                        fileIdentity: captureFileIdentity(at: repoPath),
                        runningGuardTokens: spec.runningGuardTokens
                    ))
                }
            }
        }

        items.sort { $0.bytes > $1.bytes }
        let summary = items.isEmpty
            ? spec.detail
            : L("已识别 \(items.count) 个 ModelScope 模型 · 展开可按模型勾选", "Detected \(items.count) ModelScope models · expand to select per model")
        return (items, summary)
    }

    private static func parsePyTorchChildren(
        rootPath: String,
        spec: CandidateSpec,
        control: FileOperationCancellation
    ) -> (children: [JunkItem], summaryNote: String?) {
        var items: [JunkItem] = []
        let ckptDir = "\(rootPath)/hub/checkpoints"
        for entry in listImmediateChildEntries(at: ckptDir) {
            guard !control.isCancelled else { break }
            let fullPath = "\(ckptDir)/\(entry.name)"
            let bytes: Int64
            let files: Int
            if entry.isDirectory && !entry.isSymlink {
                let m = measureDirectory(path: fullPath, control: control)
                bytes = m.bytes; files = m.files
            } else if !entry.isSymlink {
                var st = stat()
                guard lstat(fullPath, &st) == 0 else { continue }
                bytes = Int64(st.st_blocks) * 512; files = 1
            } else {
                continue
            }
            guard bytes >= 1024 * 1024 else { continue }
            let cls = classifyModelFromDirectory(snapshotDir: nil, repoName: entry.name)
            items.append(JunkItem(
                id: fullPath,
                category: spec.category,
                name: entry.name,
                detail: "\(formatIdleDaysHint(from: entry.mtimeSec)) · PyTorch Checkpoint",
                url: URL(fileURLWithPath: fullPath),
                bytes: bytes,
                fileCount: files,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                modified: Date(timeIntervalSince1970: TimeInterval(entry.mtimeSec)),
                tagText: cls.style == .modelOther ? "PyTorch" : cls.tag,
                tagStyle: cls.style,
                isDirectory: entry.isDirectory,
                isExpandable: entry.isDirectory,
                fileIdentity: captureFileIdentity(at: fullPath),
                runningGuardTokens: spec.runningGuardTokens
            ))
        }

        items.sort { $0.bytes > $1.bytes }
        let summary = items.isEmpty
            ? spec.detail
            : L("已识别 \(items.count) 个 PyTorch 权重文件 · 展开可单独勾选", "Detected \(items.count) PyTorch checkpoints · expand to select individually")
        return (items, summary)
    }

    private static func parseIOSSimulatorChildren(
        rootPath: String,
        spec: CandidateSpec,
        control: FileOperationCancellation
    ) -> (children: [JunkItem], summaryNote: String?) {
        var items: [JunkItem] = []
        for entry in listImmediateChildEntries(at: rootPath) where entry.isDirectory && !entry.isSymlink {
            guard !control.isCancelled else { break }
            let deviceDir = "\(rootPath)/\(entry.name)"
            let plistPath = "\(deviceDir)/device.plist"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                continue
            }
            let measured = measureDirectory(path: deviceDir, control: control)
            guard measured.bytes >= 1 * 1024 * 1024 else { continue }

            let deviceName = (plist["name"] as? String) ?? entry.name
            let rawRuntime = (plist["runtime"] as? String) ?? ""
            let osLabel: String
            if let range = rawRuntime.range(of: "SimRuntime.") {
                let tail = String(rawRuntime[range.upperBound...])
                let parts = tail.split(separator: "-")
                if parts.count >= 3 {
                    osLabel = "\(parts[0]) \(parts[1]).\(parts[2])"
                } else {
                    osLabel = tail.replacingOccurrences(of: "-", with: " ")
                }
            } else {
                osLabel = "Simulator"
            }

            let stateNum = (plist["state"] as? Int) ?? 1
            let stateText = (stateNum == 3) ? L("运行中", "Booted") : L("已关机", "Shutdown")
            let bootInfo: String
            if let lastBooted = plist["lastBootedAt"] as? Date {
                let days = max(0, Calendar.current.dateComponents([.day], from: lastBooted, to: Date()).day ?? 0)
                bootInfo = days == 0 ? L("今天启动过", "Booted today") : L("上次启动 \(days) 天前", "Last booted \(days)d ago")
            } else {
                bootInfo = L("从未启动", "Never booted")
            }

            items.append(JunkItem(
                id: deviceDir,
                category: spec.category,
                name: deviceName,
                detail: "\(stateText) · \(bootInfo) · \(entry.name.prefix(8))",
                url: URL(fileURLWithPath: deviceDir),
                bytes: measured.bytes,
                fileCount: measured.files,
                safety: .review,
                defaultSelected: false,
                emptiesContentsDirectly: false,
                modified: (plist["lastBootedAt"] as? Date) ?? Date(timeIntervalSince1970: TimeInterval(entry.mtimeSec)),
                tagText: osLabel,
                tagStyle: .simulator,
                isDirectory: true,
                isExpandable: true,
                fileIdentity: captureFileIdentity(at: deviceDir),
                runningGuardTokens: spec.runningGuardTokens
            ))
        }

        items.sort { $0.bytes > $1.bytes }
        let summary = items.isEmpty
            ? spec.detail
            : L("共 \(items.count) 台模拟器设备 · 展开可按机型与系统版本勾选", "\(items.count) simulator devices · expand to select per device")
        return (items, summary)
    }

    // MARK: - On-Demand Generic Directory Child Loading (In-Place Drill-Down)

    static func loadChildren(
        for parent: JunkItem,
        control: FileOperationCancellation,
        completion: @escaping @MainActor ([JunkItem]) -> Void
    ) {
        if !parent.children.isEmpty {
            DispatchQueue.main.async { if !control.isCancelled { completion(parent.children) } }
            return
        }
        let parentPath = parent.url.path
        let isHFSnapshotTree = parentPath.contains("/huggingface/hub/")
        queue.async {
            let entries = listImmediateChildEntries(at: parentPath)
            var result: [JunkItem] = []
            for entry in entries {
                if control.isCancelled { break }
                let fullPath = parentPath == "/" ? "/\(entry.name)" : "\(parentPath)/\(entry.name)"
                let bytes: Int64
                let files: Int
                var isLinkedBlob = false
                if entry.isSymlink {
                    guard isHFSnapshotTree, parentPath.contains("/snapshots") else { continue }
                    guard let target = resolveRealPath(fullPath) else { continue }
                    var targetSt = stat()
                    guard stat(target, &targetSt) == 0, (targetSt.st_mode & S_IFMT) == S_IFREG else { continue }
                    bytes = Int64(targetSt.st_blocks) * 512
                    files = 1
                    isLinkedBlob = true
                } else if entry.isDirectory {
                    let measured = (isHFSnapshotTree && (entry.name == "snapshots" || parentPath.contains("/snapshots")))
                        ? measureDirectoryFollowingSymlinks(path: fullPath, control: control)
                        : measureDirectory(path: fullPath, control: control)
                    bytes = measured.bytes
                    files = measured.files
                } else {
                    var st = stat()
                    guard lstat(fullPath, &st) == 0 else { continue }
                    bytes = Int64(st.st_blocks) * 512
                    files = 1
                }
                guard bytes > 0 else { continue }
                let modified = Date(timeIntervalSince1970: TimeInterval(entry.mtimeSec))
                let detail: String
                if isLinkedBlob {
                    detail = L("权重文件链接 · \(formatIdleDaysHint(from: entry.mtimeSec))", "Linked weight file · \(formatIdleDaysHint(from: entry.mtimeSec))")
                } else if entry.isDirectory {
                    detail = L("\(files) 个文件 · \(formatIdleDaysHint(from: entry.mtimeSec))", "\(files) files · \(formatIdleDaysHint(from: entry.mtimeSec))")
                } else {
                    detail = formatIdleDaysHint(from: entry.mtimeSec)
                }
                let childIdentity = captureFileIdentity(at: fullPath, allowSymlink: isLinkedBlob)
                result.append(JunkItem(
                    id: fullPath,
                    category: parent.category,
                    name: entry.name,
                    detail: detail,
                    url: URL(fileURLWithPath: fullPath),
                    bytes: bytes,
                    fileCount: files,
                    safety: parent.safety,
                    defaultSelected: false,
                    emptiesContentsDirectly: false,
                    modified: modified,
                    isDirectory: entry.isDirectory,
                    isExpandable: entry.isDirectory && files > 0,
                    fileIdentity: childIdentity,
                    runningGuardTokens: parent.runningGuardTokens,
                    isScopedCacheLeaf: parent.isScopedCacheLeaf
                ))
            }
            result.sort {
                if $0.bytes == $1.bytes {
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return $0.bytes > $1.bytes
            }
            DispatchQueue.main.async {
                if !control.isCancelled {
                    completion(result)
                }
            }
        }
    }

    /// Returns stale versioned CLI release paths in `versionsDir`, always keeping the active symlink target and the newest 1 version.
    private static func findStaleVersionedReleases(versionsDir: String, activeSymlink: String?) -> [String] {
        let entries = listImmediateChildEntries(at: versionsDir).filter { $0.isDirectory && !$0.isSymlink
            && $0.name.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil }
        guard entries.count >= 2 else { return [] }

        var activeResolved: String?
        if let link = activeSymlink {
            let url = URL(fileURLWithPath: link).resolvingSymlinksInPath().standardizedFileURL.path
            activeResolved = url.lowercased()
        }

        let sortedByNewest = entries.sorted { $0.name.compare($1.name, options: .numeric) == .orderedDescending }
        let newestName = sortedByNewest.first?.name

        var stale: [String] = []
        for entry in sortedByNewest.dropFirst() {
            if entry.name == newestName { continue }
            let fullPath = "\(versionsDir)/\(entry.name)"
            let lowerFull = URL(fileURLWithPath: fullPath).standardizedFileURL.path.lowercased()
            if let active = activeResolved, (active == lowerFull || active.hasPrefix(lowerFull + "/")) {
                continue
            }
            stale.append(fullPath)
        }
        return stale
    }

    // MARK: - Gemini Task Backup Discovery (Gemini-only layout)

    struct GeminiTaskBackupCandidate {
        let taskID: String
        let backupPath: String
        let activitySec: Int
        let backedUpTargets: [String]
    }

    /// Finds Gemini Task-mode snapshots at `~/.gemini/tasks/<taskID>/backup`.
    /// Gemini is the only app that creates this layout. The sibling `workspace/` is
    /// deliberately ignored (it can contain task output), and symlinked backups or paths
    /// resolving outside `~/.gemini/tasks` are rejected. `activitySec` is the latest
    /// mtime across the backup subtree, sibling workspace subtree, and task directory.
    static func discoverGeminiTaskBackups(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [GeminiTaskBackupCandidate] {
        let tasksRoot = "\(home)/.gemini/tasks"
        var rootSt = stat()
        guard lstat(tasksRoot, &rootSt) == 0, (rootSt.st_mode & S_IFMT) == S_IFDIR else { return [] }
        let rootReal = URL(fileURLWithPath: tasksRoot).resolvingSymlinksInPath().standardizedFileURL.path

        var results: [GeminiTaskBackupCandidate] = []
        for entry in listImmediateChildEntries(at: tasksRoot) {
            guard entry.isDirectory, !entry.isSymlink else { continue }
            let taskDir = "\(tasksRoot)/\(entry.name)"
            let backupPath = "\(taskDir)/backup"
            var backupSt = stat()
            guard lstat(backupPath, &backupSt) == 0, (backupSt.st_mode & S_IFMT) == S_IFDIR else { continue }
            // Reject a symlinked tasks root / task dir escaping ~/.gemini/tasks.
            let resolvedBackup = URL(fileURLWithPath: backupPath).resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedBackup.hasPrefix(rootReal + "/") else { continue }

            var latestActivity = max(0, Int(backupSt.st_mtimespec.tv_sec))
            latestActivity = max(latestActivity, entry.mtimeSec)
            latestActivity = max(latestActivity, latestBoundedMtime(in: backupPath))
            let workspacePath = "\(taskDir)/workspace"
            var workspaceSt = stat()
            if lstat(workspacePath, &workspaceSt) == 0, (workspaceSt.st_mode & S_IFMT) != S_IFLNK {
                latestActivity = max(latestActivity, Int(workspaceSt.st_mtimespec.tv_sec))
                if (workspaceSt.st_mode & S_IFMT) == S_IFDIR {
                    latestActivity = max(latestActivity, latestBoundedMtime(in: workspacePath))
                }
            }
            let backedUpTargets = summarizeGeminiBackupTargets(at: backupPath)
            results.append(GeminiTaskBackupCandidate(
                taskID: entry.name,
                backupPath: backupPath,
                activitySec: latestActivity,
                backedUpTargets: backedUpTargets
            ))
        }
        return results.sorted { $0.activitySec > $1.activitySec }
    }

    /// Bounded recursive mtime scan (never following symlinks) so nested file edits inside
    /// `workspace/` or `backup/` keep active tasks classified as active.
    private static func latestBoundedMtime(in rootPath: String, maxDepth: Int = 4, maxEntries: Int = 256) -> Int {
        var latest = 0
        var visited = 0
        var queue: [(path: String, depth: Int)] = [(rootPath, 0)]
        var head = 0

        while head < queue.count && visited < maxEntries {
            let (current, depth) = queue[head]
            head += 1
            guard let dir = opendir(current) else { continue }
            let fd = dirfd(dir)
            while visited < maxEntries, let ent = readdir(dir) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                if ent.pointee.d_type == DT_LNK { continue }
                var st = stat()
                if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }
                visited += 1
                latest = max(latest, Int(st.st_mtimespec.tv_sec))
                if modeType == S_IFDIR && depth < maxDepth {
                    queue.append((current + "/" + name, depth + 1))
                }
            }
            closedir(dir)
        }
        return latest
    }

    /// Summarizes top-level backed-up folder names (e.g. `Documents`, `Desktop`) from
    /// `backup/Users/<user>/...`, falling back to immediate children of `backup/`.
    private static func summarizeGeminiBackupTargets(at backupPath: String, maxTargets: Int = 3) -> [String] {
        let usersDir = "\(backupPath)/Users"
        var usersSt = stat()
        if lstat(usersDir, &usersSt) == 0, (usersSt.st_mode & S_IFMT) == S_IFDIR {
            var targets: [String] = []
            for userEntry in listImmediateChildEntries(at: usersDir).sorted(by: { $0.name < $1.name }) {
                guard userEntry.isDirectory, !userEntry.isSymlink, !userEntry.name.hasPrefix(".") else { continue }
                let userHomeBackup = "\(usersDir)/\(userEntry.name)"
                for child in listImmediateChildEntries(at: userHomeBackup).sorted(by: { $0.name < $1.name }) {
                    guard !child.isSymlink, !child.name.hasPrefix(".") else { continue }
                    targets.append(child.name)
                    if targets.count >= maxTargets { return targets }
                }
            }
            if !targets.isEmpty { return targets }
        }
        return listImmediateChildEntries(at: backupPath)
            .filter { !$0.isSymlink && !$0.name.hasPrefix(".") }
            .map(\.name)
            .sorted()
            .prefix(maxTargets)
            .map { $0 }
    }

    /// Minimum idle days before a Gemini task recovery backup is offered for cleanup.
    /// Gemini documents auto-deletion after 24h or on the next task; 3 days provides a safe buffer.
    static let geminiTaskBackupActiveProtectionDays = 3

    /// Returns cleanup presentation for stale Gemini task backups, or `nil` while the task is
    /// still within the active protection window so recovery backups cannot be deleted.
    static func geminiTaskBackupPresentation(
        activitySec: Int,
        nowSec: Int,
        backedUpTargets: [String] = []
    ) -> (detail: String, tagText: String, tagStyle: JunkItemTagStyle)? {
        let elapsed = max(0, nowSec - activitySec)
        let daysAgo = elapsed / 86400
        guard daysAgo >= geminiTaskBackupActiveProtectionDays else {
            return nil
        }
        let zhTargets = backedUpTargets.isEmpty ? "" : "（含 \(backedUpTargets.joined(separator: "、"))）"
        let enTargets = backedUpTargets.isEmpty ? "" : " (includes \(backedUpTargets.joined(separator: ", ")))"
        return (
            L(
                "闲置 \(daysAgo) 天\(zhTargets) · 用于恢复 Gemini 任务改动前的文件，确认无需回滚后再清理（不影响 workspace；APFS 克隆副本实际释放可能小于显示值）",
                "Idle \(daysAgo)d\(enTargets) · Used to recover files before Gemini task edits; review before removing (workspace untouched; APFS clones may free less space than shown)"
            ),
            L("闲置 \(daysAgo) 天", "Idle \(daysAgo)d"),
            .idle
        )
    }

    static func isProtectedPath(_ path: String) -> Bool {
        if path.contains("/.gemini/tasks/") && (path.hasSuffix("/workspace") || path.contains("/workspace/")) {
            return true
        }
        for keyword in protectedPathKeywords {
            if path.contains(keyword) {
                return true
            }
            if keyword.hasSuffix("/") {
                let trimmed = String(keyword.dropLast())
                if !trimmed.isEmpty && path.hasSuffix(trimmed) {
                    return true
                }
            }
        }
        return false
    }

    private static func listImmediateChildNames(at dirPath: String) -> [String] {
        guard let dir = opendir(dirPath) else { return [] }
        defer { closedir(dir) }
        var names: [String] = []
        while let ent = readdir(dir) {
            let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." || name == ".DS_Store" { continue }
            names.append(name)
        }
        return names
    }

    private struct InodeKey: Hashable {
        let dev: dev_t
        let ino: ino_t
    }

    private static func measureDirectory(path: String, control: FileOperationCancellation) -> (bytes: Int64, files: Int) {
        var totalBytes: Int64 = 0
        var totalFiles = 0
        var seenHardlinks = Set<InodeKey>()
        var stack: [String] = [path]

        while !stack.isEmpty && !control.isCancelled {
            let current = stack.removeLast()
            guard let dir = opendir(current) else { continue }
            let fd = dirfd(dir)
            while !control.isCancelled, let ent = readdir(dir) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                if ent.pointee.d_type == DT_LNK { continue }
                var st = stat()
                if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }
                if modeType == S_IFDIR {
                    stack.append(current == "/" ? "/" + name : current + "/" + name)
                } else if modeType == S_IFREG {
                    if st.st_nlink > 1 {
                        let key = InodeKey(dev: st.st_dev, ino: st.st_ino)
                        if !seenHardlinks.insert(key).inserted { continue }
                    }
                    totalBytes += Int64(st.st_blocks) * 512
                    totalFiles += 1
                }
            }
            closedir(dir)
        }
        return (totalBytes, totalFiles)
    }

    private final class AtomicIndex: @unchecked Sendable {
        private let lock = NSLock()
        private var current = 0
        func next() -> Int {
            lock.lock()
            let v = current
            current += 1
            lock.unlock()
            return v
        }
    }
}

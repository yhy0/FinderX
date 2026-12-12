import AppKit
import Darwin
import Foundation

// MARK: - Mole-Inspired Junk Cleanup Models

enum JunkCategory: String, CaseIterable, Hashable {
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
        case .largeCaches: return L("大模型与模拟器缓存", "Large Models & Simulators")
        case .trashAndInstallers: return L("废纸篓与旧安装包", "Trash & Old Installers")
        }
    }

    var subtitle: String {
        switch self {
        case .appCaches:
            return L("用户缓存、沙盒容器缓存、App Support 缓存子目录、QuickLook 与 Handoff（自动跳过运行中的应用）", "User, sandbox container, App Support caches, QuickLook & Handoff (running apps skipped)")
        case .browserCaches:
            return L("仅清理浏览器缓存目录与旧版本框架，绝不触碰书签、密码与 Cookie", "Cache folders & old versions only; bookmarks, passwords, and cookies stay untouched")
        case .systemLogs:
            return L("应用运行日志、Group Containers 日志与诊断崩溃报告", "Application logs, Group Container logs, and diagnostic crash reports")
        case .developerCaches:
            return L("Xcode、Homebrew、Node/Python/Rust/Go/Ruby/PHP/Docker/Gradle 等构建与包缓存", "Xcode, Homebrew, Node/Python/Rust/Go/Ruby/PHP/Docker/Gradle caches")
        case .projectArtifacts:
            return L("扫描各代码仓库的 node_modules、target、build、dist、.venv 等构建产物（默认不勾选，请按需挑选）", "Scans code repositories for node_modules, target, build, dist, .venv, and build artifacts (unchecked by default)")
        case .aiToolCaches:
            return L("Claude Code / Codex / Cursor 等客户端缓存、旧 CLI 版本与日志（严格保护记忆、技能与配置）", "Client caches, old CLI versions & logs (memories, skills, and configs protected)")
        case .largeCaches:
            return L("Hugging Face / Ollama 模型缓存与 iOS 模拟器数据（默认不勾选，请按需核对）", "Hugging Face / Ollama models & iOS Simulator data (unchecked by default)")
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

enum JunkSafetyLevel: Equatable {
    case safe
    case review

    var badgeText: String {
        switch self {
        case .safe: return L("安全可清", "Safe")
        case .review: return L("需确认", "Review")
        }
    }
}

struct JunkItem: Identifiable, Hashable {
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

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: JunkItem, rhs: JunkItem) -> Bool {
        lhs.id == rhs.id
    }
}

struct JunkCategorySummary {
    let category: JunkCategory
    var items: [JunkItem]

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var totalFiles: Int { items.reduce(0) { $0 + $1.fileCount } }
}

struct JunkScanReport {
    let categories: [JunkCategorySummary]
    let skippedRunningApps: [String]
    let scannedAt: Date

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

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("FinderX", isDirectory: true)
        self.fileURL = dir.appendingPathComponent("junk_cleanup_history.json")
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
        "/.cursor/rules",
        "/.cursor/mcp",
        "/.cargo/bin",
        "/.cargo/registry/src",
        "/.cargo/registry/index",
        "/.rustup/toolchains",
        "/pypoetry/virtualenvs",
        "/ms-playwright",
        "/puppeteer",
        "/camoufox"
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
    }

    private struct RunningAppSnapshot {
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

        func matchingRunningAppDisplayName(forTokens tokens: [String]) -> String? {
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
            }
            return nil
        }
    }

    static func startScan(
        control: FileOperationCancellation,
        progress: @escaping @MainActor (JunkCategory, JunkScanReport) -> Void,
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
            let report = scanSync(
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
                }
            )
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
            progress: { _, _ in }
        )
    }

    private static func buildReport(from items: [JunkItem], skippedRunningApps: [String]) -> JunkScanReport {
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
            scannedAt: Date()
        )
    }

    private static func scanSync(
        oldFileDays: Int,
        ignoredPaths: Set<String>,
        runningApps: RunningAppSnapshot,
        control: FileOperationCancellation,
        progress: (JunkCategory, JunkScanReport) -> Void
    ) -> JunkScanReport {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let buildResult = buildCandidateSpecs(
            home: home,
            oldFileDays: oldFileDays,
            ignoredPaths: ignoredPaths,
            runningApps: runningApps,
            control: control
        )
        let specs = buildResult.specs
        let skippedNames = buildResult.skippedRunningApps

        var collected: [JunkItem] = []
        let lock = NSLock()
        var lastEmitTime: TimeInterval = 0

        let workerCount = min(max(2, ProcessInfo.processInfo.activeProcessorCount / 2), 4)
        let nextIndex = AtomicIndex()

        DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
            while !control.isCancelled {
                let idx = nextIndex.next()
                guard idx < specs.count else { break }
                let spec = specs[idx]
                autoreleasepool {
                    guard !isProtectedPath(spec.path) else { return }
                    let stdPath = URL(fileURLWithPath: spec.path).standardizedFileURL.path
                    guard !ignoredPaths.contains(stdPath) else { return }

                    var st = stat()
                    guard lstat(stdPath, &st) == 0 else { return }
                    let modeType = st.st_mode & S_IFMT
                    if modeType == S_IFLNK { return }

                    let bytes: Int64
                    let files: Int
                    if modeType == S_IFDIR {
                        let measured = measureDirectory(path: stdPath, control: control)
                        bytes = measured.bytes
                        files = measured.files
                    } else if modeType == S_IFREG {
                        bytes = Int64(st.st_blocks) * 512
                        files = 1
                    } else {
                        return
                    }

                    guard !control.isCancelled, bytes >= spec.minimumBytes, files > 0 else { return }
                    let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                    let item = JunkItem(
                        id: stdPath,
                        category: spec.category,
                        name: spec.name,
                        detail: spec.detail,
                        url: URL(fileURLWithPath: stdPath),
                        bytes: bytes,
                        fileCount: files,
                        safety: spec.safety,
                        defaultSelected: spec.defaultSelected,
                        emptiesContentsDirectly: spec.emptiesContentsDirectly,
                        modified: modified
                    )
                    var snapshotToEmit: JunkScanReport?
                    lock.lock()
                    collected.append(item)
                    let now = ProcessInfo.processInfo.systemUptime
                    if collected.count == 1 || now - lastEmitTime >= 0.14 {
                        lastEmitTime = now
                        snapshotToEmit = buildReport(from: collected, skippedRunningApps: skippedNames)
                    }
                    lock.unlock()
                    if let snapshotToEmit {
                        progress(spec.category, snapshotToEmit)
                    }
                }
            }
        }

        return buildReport(from: collected, skippedRunningApps: skippedNames)
    }

    // MARK: - Declarative Candidate Builder

    private static func buildCandidateSpecs(
        home: String,
        oldFileDays: Int,
        ignoredPaths: Set<String>,
        runningApps: RunningAppSnapshot,
        control: FileOperationCancellation
    ) -> (specs: [CandidateSpec], skippedRunningApps: [String]) {
        var specs: [CandidateSpec] = []
        var seenPaths = Set<String>()
        var skippedAppSet = Set<String>()

        func appendSpec(_ spec: CandidateSpec) {
            let std = URL(fileURLWithPath: spec.path).standardizedFileURL.path
            let dedupKey = std.lowercased()
            guard !ignoredPaths.contains(std), !isProtectedPath(std) else { return }
            if !spec.runningGuardTokens.isEmpty,
               let runningName = runningApps.matchingRunningAppDisplayName(forTokens: spec.runningGuardTokens) {
                skippedAppSet.insert(runningName)
                return
            }
            guard seenPaths.insert(dedupKey).inserted else { return }
            specs.append(spec)
        }

        // 1. Browser Caches (cache subdirectories ONLY — never profiles/bookmarks/passwords; skip running browsers)
        let browserTargets: [(name: String, detail: String, relPath: String, guards: [String])] = [
            ("Google Chrome", L("Chrome 浏览器缓存", "Chrome browser cache"), "Library/Caches/Google/Chrome", ["com.google.chrome", "google chrome"]),
            ("Google Chrome Canary", L("Chrome Canary 缓存", "Chrome Canary cache"), "Library/Caches/Google/Chrome Canary", ["com.google.chrome.canary", "google chrome canary"]),
            ("Arc", L("Arc 浏览器缓存", "Arc browser cache"), "Library/Caches/company.thebrowser.Browser", ["company.thebrowser.browser", "arc"]),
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

        // Browser old framework versions (e.g. Edge/Chrome leftover versions after update)
        let browserFrameworks: [(appName: String, fwPath: String, guards: [String])] = [
            ("Microsoft Edge", "/Applications/Microsoft Edge.app/Contents/Frameworks/Microsoft Edge Framework.framework/Versions", ["com.microsoft.edgemac", "microsoft edge"]),
            ("Google Chrome", "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions", ["com.google.chrome", "google chrome"])
        ]
        for bf in browserFrameworks {
            let currentLink = "\(bf.fwPath)/Current"
            guard let resolvedCurrent = try? FileManager.default.destinationOfSymbolicLink(atPath: currentLink) else { continue }
            let currentVersionName = (resolvedCurrent as NSString).lastPathComponent
            for verName in listImmediateChildNames(at: bf.fwPath) where verName != "Current" && verName != currentVersionName {
                appendSpec(CandidateSpec(
                    category: .browserCaches,
                    name: "\(bf.appName) \(L("旧版本", "Old Version")) \(verName)",
                    detail: L("浏览器更新后残留的旧版本框架目录", "Leftover old browser framework version"),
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
            ("Xcode DerivedData", L("Xcode 编译中间产物（可自动重建）", "Xcode build intermediates (auto-rebuilt)"), "Library/Developer/Xcode/DerivedData", .safe, true, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode Previews Cache", L("SwiftUI 预览缓存", "SwiftUI Previews cache"), "Library/Developer/Xcode/UserData/Previews", .safe, true, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode IB Support", L("Interface Builder 缓存", "Interface Builder cache"), "Library/Developer/Xcode/UserData/IB Support", .safe, true, ["com.apple.dt.xcode", "xcode"]),
            ("CoreSimulator Caches", L("iOS 模拟器运行时缓存", "iOS Simulator runtime caches"), "Library/Developer/CoreSimulator/Caches", .safe, true, ["com.apple.dt.xcode", "com.apple.iphonesimulator", "simulator"]),
            ("XCTest Devices", L("XCTest 临时测试设备数据", "XCTest temporary device data"), "Library/Developer/XCTestDevices", .safe, true, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode iOS DeviceSupport", L("旧版 iOS 真机调试符号（连接真机会自动重建）", "Old iOS device debug symbols"), "Library/Developer/Xcode/iOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode macOS DeviceSupport", L("旧版 macOS 调试符号", "Old macOS device debug symbols"), "Library/Developer/Xcode/macOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode watchOS DeviceSupport", L("旧版 watchOS 调试符号", "Old watchOS device debug symbols"), "Library/Developer/Xcode/watchOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode tvOS DeviceSupport", L("旧版 tvOS 调试符号", "Old tvOS device debug symbols"), "Library/Developer/Xcode/tvOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode visionOS DeviceSupport", L("旧版 visionOS 调试符号", "Old visionOS device debug symbols"), "Library/Developer/Xcode/visionOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode Archives", L("历史打包归档（如已上传可清理）", "Past app build archives"), "Library/Developer/Xcode/Archives", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("CocoaPods Cache", L("CocoaPods 下载缓存", "CocoaPods pod cache"), "Library/Caches/CocoaPods", .safe, true, []),
            ("SwiftPM Cache", L("Swift Package Manager 缓存", "SwiftPM repository cache"), "Library/Caches/org.swift.swiftpm", .safe, true, []),
            ("SwiftPM CLI Cache", L("SwiftPM ~/.cache 缓存", "SwiftPM ~/.cache directory"), ".cache/swift-package-manager", .safe, true, []),

            // Homebrew
            ("Homebrew Cache", L("Homebrew 下载安装包缓存", "Homebrew downloaded bottle cache"), "Library/Caches/Homebrew", .safe, true, []),

            // Node / Frontend
            ("npm Cache", L("npm 包下载缓存", "npm package download cache"), ".npm/_cacache", .safe, true, []),
            ("npm Prebuilds", L("npm 预编译二进制缓存", "npm prebuilt binaries cache"), ".npm/_prebuilds", .safe, true, []),
            ("npm Logs", L("npm 调试日志", "npm debug logs"), ".npm/_logs", .safe, true, []),
            ("tnpm Cache", L("tnpm 包下载缓存", "tnpm package cache"), ".tnpm/_cacache", .safe, true, []),
            ("tnpm Logs", L("tnpm 调试日志", "tnpm debug logs"), ".tnpm/_logs", .safe, true, []),
            ("pnpm Store Cache", L("pnpm 缓存目录", "pnpm cache directory"), "Library/Caches/pnpm", .safe, true, []),
            ("Corepack Cache", L("Node Corepack 缓存", "Node Corepack cache"), "Library/Caches/node/corepack", .safe, true, []),
            ("Corepack ~/.cache", L("Node Corepack ~/.cache 缓存", "Node Corepack ~/.cache"), ".cache/node/corepack", .safe, true, []),
            ("Yarn Cache", L("Yarn 包缓存", "Yarn package cache"), "Library/Caches/Yarn", .safe, true, []),
            ("Bun Cache", L("Bun 安装包缓存", "Bun package install cache"), ".bun/install/cache", .safe, true, []),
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
            ("pip Cache", L("Python pip 下载缓存", "Python pip wheel cache"), "Library/Caches/pip", .safe, true, []),
            ("uv Cache", L("Python uv 包缓存", "Python uv package cache"), ".cache/uv", .safe, true, []),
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
            ("Rust Cargo Cache", L("Cargo crate 下载包缓存（不影响已安装工具链与二进制）", "Cargo crate download cache (bins & toolchains safe)"), ".cargo/registry/cache", .safe, true, ["cargo", "rustc"]),
            ("Rustup Downloads", L("Rustup 工具链安装包下载缓存", "Rustup download cache"), ".rustup/downloads", .safe, true, ["rustup", "cargo"]),

            // Go
            ("Go Build Cache", L("Go 编译构建缓存", "Go build cache"), "Library/Caches/go-build", .safe, true, []),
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
            ("Docker BuildX Cache", L("Docker BuildX 本地构建缓存", "Docker BuildX build cache"), ".docker/buildx/cache", .safe, true, []),
            ("Android Build Cache", L("Android 构建缓存", "Android build cache"), ".android/build-cache", .safe, true, []),
            ("Android Cache", L("Android SDK 临时缓存", "Android SDK temp cache"), ".android/cache", .safe, true, []),
            ("Expo Go Cache", L("Expo Go 下载缓存", "Expo Go download cache"), ".expo/expo-go", .safe, true, []),
            ("Expo Native Modules Cache", L("Expo 原生模块缓存", "Expo native modules cache"), ".expo/native-modules-cache", .safe, true, []),
            ("Expo Template Cache", L("Expo 模板与版本缓存", "Expo template cache"), ".expo/template-cache", .safe, true, []),
            ("JetBrains Caches", L("JetBrains IDE 索引与临时缓存", "JetBrains IDE caches"), "Library/Caches/JetBrains", .safe, true, ["com.jetbrains.intellij", "com.jetbrains.pycharm", "com.jetbrains.goland", "com.jetbrains.webstorm"]),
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

        // 3. Project Build Artifacts (Mole Purge — integrated as a unified review-only category)
        if !control.isCancelled {
            let purgeSpecs = collectPurgeArtifactSpecs(home: home, control: control)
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
            ("Claude Desktop Cache", L("Claude 客户端缓存", "Claude desktop cache"), "Library/Caches/com.anthropic.claudefordesktop", ["com.anthropic.claudefordesktop", "claude"])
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

        // Old versioned AI CLI binaries (keep active symlink target + newest 1 version)
        let versionedAICLIs: [(label: String, versionsDir: String, activeSymlink: String?, guards: [String])] = [
            ("Claude CLI", "\(home)/.local/share/claude/versions", "\(home)/.local/bin/claude", ["claude"]),
            ("Cursor Agent CLI", "\(home)/.local/share/cursor-agent/versions", "\(home)/.local/bin/cursor-agent", ["cursor-agent", "cursor"]),
            ("Cursor Worker Agent CLI", "\(home)/Library/Application Support/Cursor/User/globalStorage/anysphere.cursor-agent-worker/agent-cli/.local/share/cursor-agent/versions", nil, ["cursor-agent", "cursor"]),
            ("GitHub Copilot CLI", "\(home)/.copilot/pkg/universal", "\(home)/.local/bin/copilot", ["copilot"])
        ]
        for cli in versionedAICLIs {
            for oldVerPath in findStaleVersionedReleases(versionsDir: cli.versionsDir, activeSymlink: cli.activeSymlink) {
                let verName = (oldVerPath as NSString).lastPathComponent
                appendSpec(CandidateSpec(
                    category: .aiToolCaches,
                    name: "\(cli.label) \(L("旧版本", "Old Version")) \(verName)",
                    detail: L("AI CLI 升级后保留的旧版本二进制（已保留当前生效与最新版）", "Old AI CLI release (active & latest kept)"),
                    path: oldVerPath,
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 1 * 1024 * 1024,
                    runningGuardTokens: cli.guards
                ))
            }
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
                detail: L("自动化浏览器残留临时配置目录（超过 2 小时）", "Stale automation browser temp profile (>2h)"),
                path: fullPath,
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: []
            ))
        }

        // 5. Large Model & Simulator Caches (Mole Large Files — ALWAYS .review & unchecked by default!)
        let largeTargets: [(name: String, detail: String, relPath: String, guards: [String])] = [
            ("Hugging Face Cache", L("本地 Hugging Face 模型与数据集缓存（请确认不再使用后清理）", "Local Hugging Face model cache (review before removing)"), ".cache/huggingface", []),
            ("Ollama Models", L("本地 Ollama 大模型权重目录（请确认不再使用后清理）", "Local Ollama LLM models (review before removing)"), ".ollama/models", ["ollama"]),
            ("iOS Simulator Devices", L("Xcode iOS 模拟器设备数据（可按需清理旧设备）", "Xcode iOS Simulator device data"), "Library/Developer/CoreSimulator/Devices", ["com.apple.iphonesimulator", "simulator"])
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
                minimumBytes: 50 * 1024 * 1024,
                runningGuardTokens: lg.guards
            ))
        }

        // 6. Generic App & User Caches (~/Library/Caches/*, Safe Apple caches, Sandbox Containers, Saved State, App Support, Handoff)
        let safeAppleUserCaches: [(name: String, detail: String, relPath: String)] = [
            (L("QuickLook 缩略图缓存", "QuickLook Thumbnail Cache"), L("访达快速预览缩略图缓存（系统会自动重建）", "Finder QuickLook thumbnail cache"), "Library/Caches/com.apple.QuickLook.thumbnailcache"),
            (L("QuickLook 缓存", "QuickLook Cache"), L("系统快速预览缓存", "System QuickLook cache"), "Library/Caches/Quick Look"),
            (L("照片分析缓存", "Photo Analysis Cache"), L("系统照片视觉分析临时缓存", "macOS photoanalysisd cache"), "Library/Caches/com.apple.photoanalysisd"),
            (L("WebKit 网络缓存", "WebKit Networking Cache"), L("系统 WebKit 共享网络缓存", "Shared WebKit networking cache"), "Library/Caches/com.apple.WebKit.Networking"),
            (L("信息贴纸缓存", "Messages Sticker Cache"), L("iMessage 贴纸临时缓存（不触碰聊天记录）", "Messages sticker cache (chats untouched)"), "Library/Messages/StickerCache"),
            (L("信息附件预览缓存", "Messages Preview Cache"), L("iMessage 附件预览缩略图缓存（不触碰原附件）", "Messages attachment preview cache"), "Library/Messages/Caches/Previews/Attachments"),
            (L("信息贴纸预览缓存", "Messages Sticker Preview"), L("iMessage 贴纸预览缓存", "Messages sticker preview cache"), "Library/Messages/Caches/Previews/StickerCache")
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

        let cachesRoot = "\(home)/Library/Caches"
        let lowerExcludedPrefixes = excludedGenericCachePrefixes.map { $0.lowercased() }
        for childName in listImmediateChildNames(at: cachesRoot) {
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

        // Sandboxed App Container Caches (~/Library/Containers/<bundle>/Data/Library/Caches — Mole user.sh)
        let containersRoot = "\(home)/Library/Containers"
        for containerID in listImmediateChildNames(at: containersRoot) {
            if containerID.hasPrefix("com.apple.") && containerID != "com.apple.mediaanalysisd" {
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
                        detail: L("Application Support 日志子目录", "Application Support log subdir"),
                        path: subPath,
                        safety: .safe,
                        defaultSelected: true,
                        emptiesContentsDirectly: false,
                        minimumBytes: 256 * 1024,
                        runningGuardTokens: guards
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

        // Group Containers logs subdirectories
        let groupContainersRoot = "\(home)/Library/Group Containers"
        for containerName in listImmediateChildNames(at: groupContainersRoot) {
            if containerName.hasPrefix("group.com.apple.") || containerName.hasPrefix("com.apple.") { continue }
            let containerPath = "\(groupContainersRoot)/\(containerName)"
            for actualSub in listImmediateChildNames(at: containerPath) where actualSub.lowercased() == "logs" {
                appendSpec(CandidateSpec(
                    category: .systemLogs,
                    name: "\(containerName) · \(actualSub)",
                    detail: L("Group Containers 日志目录", "Group Containers logs"),
                    path: "\(containerPath)/\(actualSub)",
                    safety: .safe,
                    defaultSelected: true,
                    emptiesContentsDirectly: false,
                    minimumBytes: 256 * 1024,
                    runningGuardTokens: [containerName]
                ))
            }
        }

        let savedStateRoot = "\(home)/Library/Saved Application State"
        for childName in listImmediateChildNames(at: savedStateRoot) where childName.hasSuffix(".savedState") {
            if childName.hasPrefix("com.apple.") { continue }
            let cleanName = childName.replacingOccurrences(of: ".savedState", with: "")
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: cleanName,
                detail: L("应用窗口恢复状态", "Saved window state"),
                path: "\(savedStateRoot)/\(childName)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 256 * 1024,
                runningGuardTokens: [cleanName]
            ))
        }

        // 7. System & Application Logs
        let logsRoot = "\(home)/Library/Logs"
        for childName in listImmediateChildNames(at: logsRoot) {
            let isDiag = (childName == "DiagnosticReports")
            appendSpec(CandidateSpec(
                category: .systemLogs,
                name: isDiag ? L("诊断与崩溃报告", "Diagnostic & Crash Reports") : childName,
                detail: L("用户日志目录 (~/Library/Logs)", "User logs (~/Library/Logs)"),
                path: "\(logsRoot)/\(childName)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 128 * 1024,
                runningGuardTokens: isDiag ? [] : [childName]
            ))
        }

        // 8. Trash & Old Installers in Downloads & Desktop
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
        let installerRoots: [(path: String, label: String)] = [
            (downloadsPath, L("下载目录", "Downloads")),
            (desktopPath, L("桌面", "Desktop"))
        ]
        for root in installerRoots {
            for childName in listImmediateChildNames(at: root.path) {
                let ext = (childName as NSString).pathExtension.lowercased()
                guard installerExts.contains(ext) else { continue }
                let fullPath = "\(root.path)/\(childName)"
                var st = stat()
                guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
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
            }
        }

        return (specs, skippedAppSet.sorted())
    }

    // MARK: - Mole Purge Project Artifact Discovery

    private static func collectPurgeArtifactSpecs(
        home: String,
        control: FileOperationCancellation
    ) -> [CandidateSpec] {
        let searchRoots = discoverPurgeSearchRoots(home: home)
        guard !searchRoots.isEmpty else { return [] }

        let launchAgentProtectedPaths = collectLaunchAgentReferencedPaths(home: home)
        let xcodeDerivedDataPrefix = "\(home)/Library/Developer/Xcode/DerivedData".lowercased()
        let nowSec = Date().timeIntervalSince1970
        let minAgeDays = 7

        var results: [CandidateSpec] = []
        let maxDepth = 5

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
                        guard isSafePurgeArtifact(
                            artifactPath: fullPath,
                            artifactName: name,
                            parentChildNames: childNamesSet,
                            launchAgentProtectedPaths: launchAgentProtectedPaths
                        ) else {
                            continue
                        }

                        let latestMtime = latestProjectActivityTimestamp(
                            parentDir: dirPath,
                            parentEntries: children,
                            artifactMtime: child.mtimeSec
                        )
                        let daysAgo = max(0, Int((nowSec - TimeInterval(latestMtime)) / 86400.0))
                        let parentName = (dirPath as NSString).lastPathComponent
                        let displayName = "\(parentName) / \(name)"
                        let detail: String
                        if daysAgo < minAgeDays {
                            let whenText = daysAgo == 0 ? L("今天", "today") : L("\(daysAgo) 天前", "\(daysAgo)d ago")
                            detail = L("近期活跃（\(whenText)）· 清理后需重新构建", "Active (\(whenText)) · rebuild required")
                        } else {
                            detail = L("闲置 \(daysAgo) 天 · 项目构建产物，可重新构建", "Idle \(daysAgo)d · rebuildable project artifact")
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
                            runningGuardTokens: []
                        ))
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

    private static func discoverPurgeSearchRoots(home: String) -> [String] {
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

    private static func isCloudSyncPath(_ path: String) -> Bool {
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
        parentChildNames: Set<String>,
        launchAgentProtectedPaths: [String]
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

        // 3. Context-guarded names (build/target/dist/coverage/obj): require project indicator in parent
        if contextGuardedPurgeTargets.contains(artifactName) {
            let hasIndicator = !parentChildNames.isDisjoint(with: purgeProjectIndicators)
                || parentChildNames.contains {
                    $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") || $0.hasSuffix(".csproj")
                }
            guard hasIndicator else { return false }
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

        return true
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
        artifactMtime: Int
    ) -> Int {
        var latest = artifactMtime
        for entry in parentEntries {
            if purgeTargetNames.contains(entry.name) || entry.name == ".git" { continue }
            if entry.mtimeSec > latest {
                latest = entry.mtimeSec
            }
        }
        return latest
    }

    /// Returns stale versioned CLI release paths in `versionsDir`, always keeping the active symlink target and the newest 1 version.
    private static func findStaleVersionedReleases(versionsDir: String, activeSymlink: String?) -> [String] {
        let entries = listImmediateChildEntries(at: versionsDir)
        guard entries.count >= 2 else { return [] }

        var activeResolved: String?
        if let link = activeSymlink {
            let url = URL(fileURLWithPath: link).resolvingSymlinksInPath().standardizedFileURL.path
            activeResolved = url.lowercased()
        }

        let sortedByNewest = entries.sorted { $0.mtimeSec > $1.mtimeSec }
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

    private static func isProtectedPath(_ path: String) -> Bool {
        for keyword in protectedPathKeywords where path.contains(keyword) {
            return true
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

    private static func measureDirectory(path: String, control: FileOperationCancellation) -> (bytes: Int64, files: Int) {
        var totalBytes: Int64 = 0
        var totalFiles = 0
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

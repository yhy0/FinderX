import Darwin
import Foundation

// MARK: - Mole-Inspired Junk Cleanup Models

enum JunkCategory: String, CaseIterable, Hashable {
    case appCaches
    case browserCaches
    case systemLogs
    case developerCaches
    case aiToolCaches
    case trashAndInstallers

    var title: String {
        switch self {
        case .appCaches: return L("应用与用户缓存", "App & User Caches")
        case .browserCaches: return L("浏览器缓存", "Browser Caches")
        case .systemLogs: return L("系统与应用日志", "System & App Logs")
        case .developerCaches: return L("开发者工具缓存", "Developer Caches")
        case .aiToolCaches: return L("AI 工具缓存", "AI Tool Caches")
        case .trashAndInstallers: return L("废纸篓与旧安装包", "Trash & Old Installers")
        }
    }

    var subtitle: String {
        switch self {
        case .appCaches:
            return L("应用临时缓存、HTTP 缓存与窗口恢复状态", "Temporary app caches, HTTP storage, and saved states")
        case .browserCaches:
            return L("仅清理浏览器缓存目录，绝不触碰书签、密码与 Cookie", "Cache folders only; bookmarks, passwords, and cookies stay untouched")
        case .systemLogs:
            return L("应用运行日志与诊断崩溃报告", "Application logs and diagnostic crash reports")
        case .developerCaches:
            return L("Xcode、Homebrew、Node/Python/Go/Gradle 等构建与包缓存", "Xcode, Homebrew, Node/Python/Go/Gradle build & package caches")
        case .aiToolCaches:
            return L("Claude Code / Codex / Cursor 等客户端缓存与日志（保护记忆、技能与配置）", "Client caches & logs (memories, skills, and configs protected)")
        case .trashAndInstallers:
            return L("废纸篓内容与下载目录中超过设定天数的 DMG/PKG 安装包", "Trash contents and old DMG/PKG installers in Downloads")
        }
    }

    var symbolName: String {
        switch self {
        case .appCaches: return "internaldrive"
        case .browserCaches: return "globe"
        case .systemLogs: return "doc.text.magnifyingglass"
        case .developerCaches: return "hammer"
        case .aiToolCaches: return "sparkles"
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
    let scannedAt: Date

    var totalBytes: Int64 { categories.reduce(0) { $0 + $1.totalBytes } }
    var totalItems: Int { categories.reduce(0) { $0 + $1.items.count } }
    var recommendedBytes: Int64 {
        categories.flatMap(\.items).filter(\.defaultSelected).reduce(0) { $0 + $1.bytes }
    }
}

// MARK: - Targeted Rule-Based Junk Scanner (Mole-Inspired)

enum JunkCleanupScanner {
    private static let queue = DispatchQueue(label: "com.FinderX.junk-cleanup", qos: .utility, attributes: .concurrent)

    /// Prefixes under ~/Library/Caches handled by dedicated categories (avoid double counting)
    /// or critical Apple/system/credential stores that must never be touched.
    private static let excludedGenericCachePrefixes: [String] = [
        "com.apple.",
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
        "CocoaPods",
        "org.swift.swiftpm",
        "JetBrains",
        "com.todesktop.230313mzl4w4u92", // Cursor updater/cache handled in AI category
        "com.anthropic.",
        "ms-playwright",
        "puppeteer",
        "camoufox",
        "Cypress"
    ]

    /// High-risk path substrings that are NEVER eligible for junk cleanup (Mole safety boundary).
    private static let protectedPathKeywords: [String] = [
        "/Keychains/",
        "/Cookies/",
        "/Accounts/",
        "/Mail/",
        "/Messages/",
        "/Safari/Bookmarks",
        "/Safari/History",
        "/Login Data",
        "/.ssh",
        "/.gnupg",
        "/.aws",
        "/.kube",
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
        "/.rustup/toolchains",
        "/ms-playwright",
        "/puppeteer",
        "/camoufox"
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
        queue.async {
            let report = scanSync(
                oldFileDays: oldDays,
                ignoredPaths: ignoredSet,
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
                    completion(report)
                }
            }
        }
    }

    private static func buildReport(from items: [JunkItem]) -> JunkScanReport {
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
        return JunkScanReport(categories: summaries, scannedAt: Date())
    }

    private static func scanSync(
        oldFileDays: Int,
        ignoredPaths: Set<String>,
        control: FileOperationCancellation,
        progress: (JunkCategory, JunkScanReport) -> Void
    ) -> JunkScanReport {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let specs = buildCandidateSpecs(home: home, oldFileDays: oldFileDays, ignoredPaths: ignoredPaths)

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
                        snapshotToEmit = buildReport(from: collected)
                    }
                    lock.unlock()
                    if let snapshotToEmit {
                        progress(spec.category, snapshotToEmit)
                    }
                }
            }
        }

        return buildReport(from: collected)
    }

    // MARK: - Declarative Candidate Builder

    private static func buildCandidateSpecs(
        home: String,
        oldFileDays: Int,
        ignoredPaths: Set<String>
    ) -> [CandidateSpec] {
        var specs: [CandidateSpec] = []
        var seenPaths = Set<String>()

        func appendSpec(_ spec: CandidateSpec) {
            let std = URL(fileURLWithPath: spec.path).standardizedFileURL.path
            guard !ignoredPaths.contains(std), !isProtectedPath(std), seenPaths.insert(std).inserted else { return }
            specs.append(spec)
        }

        // 1. Browser Caches (cache subdirectories ONLY — never profiles/bookmarks/passwords)
        let browserTargets: [(name: String, detail: String, relPath: String)] = [
            ("Google Chrome", L("Chrome 浏览器缓存", "Chrome browser cache"), "Library/Caches/Google/Chrome"),
            ("Google Chrome Canary", L("Chrome Canary 缓存", "Chrome Canary cache"), "Library/Caches/Google/Chrome Canary"),
            ("Arc", L("Arc 浏览器缓存", "Arc browser cache"), "Library/Caches/company.thebrowser.Browser"),
            ("Microsoft Edge", L("Edge 浏览器缓存", "Edge browser cache"), "Library/Caches/Microsoft Edge"),
            ("Brave Browser", L("Brave 浏览器缓存", "Brave browser cache"), "Library/Caches/BraveSoftware/Brave-Browser"),
            ("Firefox", L("Firefox 浏览器缓存", "Firefox browser cache"), "Library/Caches/Firefox"),
            ("Vivaldi", L("Vivaldi 浏览器缓存", "Vivaldi browser cache"), "Library/Caches/Vivaldi"),
            ("Opera", L("Opera 浏览器缓存", "Opera browser cache"), "Library/Caches/com.operasoftware.Opera"),
            ("Safari", L("Safari 网页缓存", "Safari web cache"), "Library/Caches/com.apple.Safari"),
            ("Safari WebKit", L("Safari WebKit 缓存", "Safari WebKit cache"), "Library/Containers/com.apple.Safari/Data/Library/Caches")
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
                minimumBytes: 128 * 1024
            ))
        }

        // 2. Developer Tool Caches
        let devTargets: [(name: String, detail: String, relPath: String, safety: JunkSafetyLevel, defaultSelected: Bool)] = [
            ("Xcode DerivedData", L("Xcode 编译中间产物（可自动重建）", "Xcode build intermediates (auto-rebuilt)"), "Library/Developer/Xcode/DerivedData", .safe, true),
            ("Xcode Previews Cache", L("SwiftUI 预览缓存", "SwiftUI Previews cache"), "Library/Developer/Xcode/UserData/Previews", .safe, true),
            ("CoreSimulator Caches", L("iOS 模拟器运行时缓存", "iOS Simulator runtime caches"), "Library/Developer/CoreSimulator/Caches", .safe, true),
            ("Xcode iOS DeviceSupport", L("旧版真机调试符号（重新连接真机会自动下载）", "Old iOS device debug symbols"), "Library/Developer/Xcode/iOS DeviceSupport", .review, false),
            ("Xcode Archives", L("历史打包归档（如已上传可清理）", "Past app build archives"), "Library/Developer/Xcode/Archives", .review, false),
            ("Homebrew Cache", L("Homebrew 下载安装包缓存", "Homebrew downloaded bottle cache"), "Library/Caches/Homebrew", .safe, true),
            ("npm Cache", L("npm 包下载缓存", "npm package download cache"), ".npm/_cacache", .safe, true),
            ("pnpm Store Cache", L("pnpm 缓存目录", "pnpm cache directory"), "Library/Caches/pnpm", .safe, true),
            ("Yarn Cache", L("Yarn 包缓存", "Yarn package cache"), "Library/Caches/Yarn", .safe, true),
            ("Bun Cache", L("Bun 安装包缓存", "Bun package install cache"), ".bun/install/cache", .safe, true),
            ("pip Cache", L("Python pip 下载缓存", "Python pip wheel cache"), "Library/Caches/pip", .safe, true),
            ("uv Cache", L("Python uv 包缓存", "Python uv package cache"), ".cache/uv", .safe, true),
            ("Go Build Cache", L("Go 编译构建缓存", "Go build cache"), "Library/Caches/go-build", .safe, true),
            ("Gradle Caches", L("Gradle 依赖与构建缓存", "Gradle dependency & build caches"), ".gradle/caches", .review, false),
            ("CocoaPods Cache", L("CocoaPods 下载缓存", "CocoaPods pod cache"), "Library/Caches/CocoaPods", .safe, true),
            ("SwiftPM Cache", L("Swift Package Manager 缓存", "SwiftPM repository cache"), "Library/Caches/org.swift.swiftpm", .safe, true),
            ("JetBrains Caches", L("JetBrains IDE 索引与临时缓存", "JetBrains IDE caches"), "Library/Caches/JetBrains", .safe, true)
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
                minimumBytes: 256 * 1024
            ))
        }

        // 3. AI Tool Caches (strictly excluding memories, skills, plans, configs, auth)
        let aiTargets: [(name: String, detail: String, relPath: String, safety: JunkSafetyLevel, defaultSelected: Bool)] = [
            ("Cursor Cache", L("Cursor 编辑器临时缓存", "Cursor editor cache"), "Library/Application Support/Cursor/Cache", .safe, true),
            ("Cursor CachedData", L("Cursor 字节码缓存", "Cursor cached data"), "Library/Application Support/Cursor/CachedData", .safe, true),
            ("Cursor Code Cache", L("Cursor JS 代码缓存", "Cursor code cache"), "Library/Application Support/Cursor/Code Cache", .safe, true),
            ("Cursor Updater Cache", L("Cursor 更新包下载缓存", "Cursor updater cache"), "Library/Caches/com.todesktop.230313mzl4w4u92.ShipIt", .safe, true),
            ("Claude Code Debug Logs", L("Claude Code 调试日志（不触碰记忆与配置）", "Claude Code debug logs (memories & config safe)"), ".claude/debug", .safe, true),
            ("Codex Logs", L("Codex 运行日志（不触碰记忆、技能与登录态）", "Codex runtime logs (memories & skills safe)"), ".codex/log", .safe, true),
            ("Windsurf Cache", L("Windsurf 编辑器缓存", "Windsurf editor cache"), "Library/Application Support/Windsurf/Cache", .safe, true),
            ("Windsurf Code Cache", L("Windsurf 代码缓存", "Windsurf code cache"), "Library/Application Support/Windsurf/Code Cache", .safe, true),
            ("ChatGPT Cache", L("ChatGPT 客户端缓存", "ChatGPT desktop cache"), "Library/Caches/com.openai.chat", .safe, true),
            ("Claude Desktop Cache", L("Claude 客户端缓存", "Claude desktop cache"), "Library/Caches/com.anthropic.claudefordesktop", .safe, true)
        ]
        for ai in aiTargets {
            appendSpec(CandidateSpec(
                category: .aiToolCaches,
                name: ai.name,
                detail: ai.detail,
                path: "\(home)/\(ai.relPath)",
                safety: ai.safety,
                defaultSelected: ai.defaultSelected,
                emptiesContentsDirectly: false,
                minimumBytes: 64 * 1024
            ))
        }

        // 4. Generic App & User Caches (~/Library/Caches/*, HTTPStorages, Saved Application State)
        let cachesRoot = "\(home)/Library/Caches"
        for childName in listImmediateChildNames(at: cachesRoot) {
            if excludedGenericCachePrefixes.contains(where: { childName.hasPrefix($0) || childName.caseInsensitiveCompare($0) == .orderedSame }) {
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
                minimumBytes: 512 * 1024
            ))
        }

        let savedStateRoot = "\(home)/Library/Saved Application State"
        for childName in listImmediateChildNames(at: savedStateRoot) where childName.hasSuffix(".savedState") {
            if childName.hasPrefix("com.apple.") { continue }
            appendSpec(CandidateSpec(
                category: .appCaches,
                name: childName.replacingOccurrences(of: ".savedState", with: ""),
                detail: L("应用窗口恢复状态", "Saved window state"),
                path: "\(savedStateRoot)/\(childName)",
                safety: .safe,
                defaultSelected: true,
                emptiesContentsDirectly: false,
                minimumBytes: 256 * 1024
            ))
        }

        // 5. System & Application Logs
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
                minimumBytes: 128 * 1024
            ))
        }

        // 6. Trash & Old Installers in Downloads
        appendSpec(CandidateSpec(
            category: .trashAndInstallers,
            name: L("系统废纸篓", "Trash"),
            detail: L("清理时将永久清空废纸篓中的文件", "Cleaning permanently empties files in Trash"),
            path: "\(home)/.Trash",
            safety: .review,
            defaultSelected: false,
            emptiesContentsDirectly: true,
            minimumBytes: 1
        ))

        let downloadsPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? "\(home)/Downloads"
        let cutoffSec = Int((Calendar.current.date(byAdding: .day, value: -oldFileDays, to: Date()) ?? Date()).timeIntervalSince1970)
        let installerExts: Set<String> = ["dmg", "pkg", "mpkg", "iso"]
        for childName in listImmediateChildNames(at: downloadsPath) {
            let ext = (childName as NSString).pathExtension.lowercased()
            guard installerExts.contains(ext) else { continue }
            let fullPath = "\(downloadsPath)/\(childName)"
            var st = stat()
            guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            if st.st_mtimespec.tv_sec < cutoffSec {
                appendSpec(CandidateSpec(
                    category: .trashAndInstallers,
                    name: childName,
                    detail: L("下载目录中超过 \(oldFileDays) 天的安装包", "Installer in Downloads older than \(oldFileDays)d"),
                    path: fullPath,
                    safety: .review,
                    defaultSelected: false,
                    emptiesContentsDirectly: false,
                    minimumBytes: 1024 * 1024
                ))
            }
        }

        return specs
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

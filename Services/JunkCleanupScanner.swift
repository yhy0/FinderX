import AppKit
import Darwin
import Foundation

// MARK: - Mole-Inspired Junk Cleanup Models

enum JunkCategory: String, CaseIterable, Hashable {
    case appCaches
    case browserCaches
    case systemLogs
    case developerCaches
    case aiToolCaches
    case largeCaches
    case trashAndInstallers

    var title: String {
        switch self {
        case .appCaches: return L("应用与用户缓存", "App & User Caches")
        case .browserCaches: return L("浏览器缓存", "Browser Caches")
        case .systemLogs: return L("系统与应用日志", "System & App Logs")
        case .developerCaches: return L("开发者工具缓存", "Developer Caches")
        case .aiToolCaches: return L("AI 工具缓存", "AI Tool Caches")
        case .largeCaches: return L("大模型与模拟器缓存", "Large Models & Simulators")
        case .trashAndInstallers: return L("废纸篓与旧安装包", "Trash & Old Installers")
        }
    }

    var subtitle: String {
        switch self {
        case .appCaches:
            return L("用户缓存、Application Support 缓存子目录、Group Containers 缓存与 Handoff 剪贴板（自动跳过运行中的应用）", "User caches, App Support cache subdirs & Handoff (running apps skipped)")
        case .browserCaches:
            return L("仅清理浏览器缓存目录与旧版本框架，绝不触碰书签、密码与 Cookie", "Cache folders & old versions only; bookmarks, passwords, and cookies stay untouched")
        case .systemLogs:
            return L("应用运行日志、Group Containers 日志与诊断崩溃报告", "Application logs, Group Container logs, and diagnostic crash reports")
        case .developerCaches:
            return L("Xcode、Homebrew、Node/Python/Go/Gradle 等构建与包缓存", "Xcode, Homebrew, Node/Python/Go/Gradle build & package caches")
        case .aiToolCaches:
            return L("Claude Code / Codex / Cursor 等客户端缓存与日志（严格保护记忆、技能与配置）", "Client caches & logs (memories, skills, and configs protected)")
        case .largeCaches:
            return L("Hugging Face / Ollama 模型缓存与 iOS 模拟器数据（默认不勾选，请按需核对）", "Hugging Face / Ollama models & iOS Simulator data (unchecked by default)")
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
        "gopls",
        "CocoaPods",
        "org.swift.swiftpm",
        "JetBrains",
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
                    DebugLog.info("JunkScan", "Finished junk scan: items=\(report.totalItems), totalBytes=\(report.totalBytes), skippedApps=\(report.skippedRunningApps.count)")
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
            runningApps: runningApps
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
        runningApps: RunningAppSnapshot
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

        // Browser old framework versions (e.g. Edge/Chrome leftover versions after update — Mole found 596MB!)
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

        // 2. Developer Tool Caches
        let devTargets: [(name: String, detail: String, relPath: String, safety: JunkSafetyLevel, defaultSelected: Bool, guards: [String])] = [
            ("Xcode DerivedData", L("Xcode 编译中间产物（可自动重建）", "Xcode build intermediates (auto-rebuilt)"), "Library/Developer/Xcode/DerivedData", .safe, true, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode Previews Cache", L("SwiftUI 预览缓存", "SwiftUI Previews cache"), "Library/Developer/Xcode/UserData/Previews", .safe, true, ["com.apple.dt.xcode", "xcode"]),
            ("CoreSimulator Caches", L("iOS 模拟器运行时缓存", "iOS Simulator runtime caches"), "Library/Developer/CoreSimulator/Caches", .safe, true, ["com.apple.dt.xcode", "com.apple.iphonesimulator", "simulator"]),
            ("Xcode iOS DeviceSupport", L("旧版真机调试符号（重新连接真机会自动下载）", "Old iOS device debug symbols"), "Library/Developer/Xcode/iOS DeviceSupport", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Xcode Archives", L("历史打包归档（如已上传可清理）", "Past app build archives"), "Library/Developer/Xcode/Archives", .review, false, ["com.apple.dt.xcode", "xcode"]),
            ("Homebrew Cache", L("Homebrew 下载安装包缓存", "Homebrew downloaded bottle cache"), "Library/Caches/Homebrew", .safe, true, []),
            ("npm Cache", L("npm 包下载缓存", "npm package download cache"), ".npm/_cacache", .safe, true, []),
            ("npm Logs", L("npm 调试日志", "npm debug logs"), ".npm/_logs", .safe, true, []),
            ("pnpm Store Cache", L("pnpm 缓存目录", "pnpm cache directory"), "Library/Caches/pnpm", .safe, true, []),
            ("Corepack Cache", L("Node Corepack 缓存", "Node Corepack cache"), "Library/Caches/node/corepack", .safe, true, []),
            ("Yarn Cache", L("Yarn 包缓存", "Yarn package cache"), "Library/Caches/Yarn", .safe, true, []),
            ("Bun Cache", L("Bun 安装包缓存", "Bun package install cache"), ".bun/install/cache", .safe, true, []),
            ("pip Cache", L("Python pip 下载缓存", "Python pip wheel cache"), "Library/Caches/pip", .safe, true, []),
            ("uv Cache", L("Python uv 包缓存", "Python uv package cache"), ".cache/uv", .safe, true, []),
            ("Go Build Cache", L("Go 编译构建缓存", "Go build cache"), "Library/Caches/go-build", .safe, true, []),
            ("gopls Cache", L("Go 语言服务器索引缓存", "gopls language server cache"), "Library/Caches/gopls", .safe, true, []),
            ("GitHub CLI Cache", L("gh CLI 缓存", "GitHub CLI cache"), ".cache/gh", .safe, true, []),
            ("Gradle Caches", L("Gradle 依赖与构建缓存", "Gradle dependency & build caches"), ".gradle/caches", .review, false, []),
            ("CocoaPods Cache", L("CocoaPods 下载缓存", "CocoaPods pod cache"), "Library/Caches/CocoaPods", .safe, true, []),
            ("SwiftPM Cache", L("Swift Package Manager 缓存", "SwiftPM repository cache"), "Library/Caches/org.swift.swiftpm", .safe, true, []),
            ("JetBrains Caches", L("JetBrains IDE 索引与临时缓存", "JetBrains IDE caches"), "Library/Caches/JetBrains", .safe, true, ["com.jetbrains.intellij", "com.jetbrains.pycharm", "com.jetbrains.goland", "com.jetbrains.webstorm"])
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

        // 3. AI Tool Caches (strictly excluding memories, skills, plans, configs, auth; skip running AI apps)
        let aiTargets: [(name: String, detail: String, relPath: String, guards: [String])] = [
            ("Cursor Cache", L("Cursor 编辑器临时缓存", "Cursor editor cache"), "Library/Application Support/Cursor/Cache", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Cursor CachedData", L("Cursor 字节码缓存", "Cursor cached data"), "Library/Application Support/Cursor/CachedData", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Cursor Code Cache", L("Cursor JS 代码缓存", "Cursor code cache"), "Library/Application Support/Cursor/Code Cache", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Cursor Updater Cache", L("Cursor 更新包下载缓存", "Cursor updater cache"), "Library/Caches/com.todesktop.230313mzl4w4u92.ShipIt", ["com.todesktop.230313mzl4w4u92", "cursor"]),
            ("Claude Code Debug Logs", L("Claude Code 调试日志（不触碰记忆与配置）", "Claude Code debug logs (memories & config safe)"), ".claude/debug", ["claude"]),
            ("Claude CLI Cache", L("Claude CLI Node 缓存", "Claude CLI Node cache"), "Library/Caches/claude-cli-nodejs", ["claude"]),
            ("Codex Logs", L("Codex 运行日志（不触碰记忆、技能与登录态）", "Codex runtime logs (memories & skills safe)"), ".codex/log", ["codex"]),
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

        // 4. Large Model & Simulator Caches (Mole Large Files — ALWAYS .review & unchecked by default!)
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

        // 5. Generic App & User Caches (~/Library/Caches/*, Saved Application State, Application Support cache subdirs, Handoff)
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

        // Group Containers logs subdirectories (enumerate actual names to avoid APFS case-insensitive duplicates)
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

        // 6. System & Application Logs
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

        // 7. Trash & Old Installers in Downloads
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
                    minimumBytes: 1024 * 1024,
                    runningGuardTokens: []
                ))
            }
        }

        return (specs, skippedAppSet.sorted())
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

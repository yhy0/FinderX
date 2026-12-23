import AppKit
import Darwin
import Foundation

// MARK: - Models

struct AppAssociatedItem: Identifiable, Hashable {
    enum Category: String, CaseIterable {
        case appBundle
        case applicationSupport
        case caches
        case containers
        case groupContainers
        case preferences
        case savedState
        case logs
        case httpStorages
        case webKit
        case launchAgents
        case scripts
        case cookies
        case homeHidden

        var title: String {
            switch self {
            case .appBundle: return L("应用本体", "App Bundle")
            case .applicationSupport: return "Application Support"
            case .caches: return L("缓存 (Caches)", "Caches")
            case .containers: return "Containers"
            case .groupContainers: return "Group Containers"
            case .preferences: return L("偏好设置", "Preferences")
            case .savedState: return L("窗口状态", "Saved State")
            case .logs: return L("日志 (Logs)", "Logs")
            case .httpStorages: return "HTTPStorages"
            case .webKit: return "WebKit"
            case .launchAgents: return L("启动项 (LaunchAgents)", "LaunchAgents")
            case .scripts: return "Application Scripts"
            case .cookies: return "Cookies"
            case .homeHidden: return L("主目录隐藏项", "Home Hidden")
            }
        }
    }

    var id: String { url.standardizedFileURL.path }
    let url: URL
    let category: Category
    let bytes: Int64
    let modified: Date?
    let isDirectory: Bool

    static func == (lhs: AppAssociatedItem, rhs: AppAssociatedItem) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct InstalledAppInfo: Identifiable {
    var id: String { url.standardizedFileURL.path }
    let url: URL
    let name: String
    let bundleID: String?
    let version: String?
    let modified: Date?
    let appBytes: Int64
    var associatedItems: [AppAssociatedItem]

    var associatedBytes: Int64 {
        associatedItems.filter { $0.category != .appBundle }.reduce(0) { $0 + $1.bytes }
    }

    var totalBytes: Int64 {
        appBytes + associatedBytes
    }
}

struct OrphanLeftoverItem: Identifiable {
    enum Group: Equatable {
        case library
        case homeHidden

        var title: String {
            switch self {
            case .library: return L("Library 残留", "Library Leftover")
            case .homeHidden: return L("主目录隐藏项", "Home Hidden")
            }
        }
    }

    var id: String { url.standardizedFileURL.path }
    let url: URL
    let name: String
    let group: Group
    let locationLabel: String
    let bytes: Int64
    let modified: Date?
    let isDirectory: Bool
    /// True for high-confidence cache/log/saved-state/stub items eligible for one-click selection.
    let isSafeAutoSelect: Bool

    func daysAgo(from now: Date = Date()) -> Int? {
        guard let modified else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: modified, to: now).day ?? 0)
    }
}

// MARK: - App Uninstaller & Orphaned Leftover Scanner (Pearcleaner & Mole Inspired)

enum AppUninstallerScanner {
    private static let queue = DispatchQueue(label: "com.FinderX.app-uninstaller", qos: .utility, attributes: .concurrent)

    private struct LibraryTarget {
        let relativePath: String
        let category: AppAssociatedItem.Category
        let label: String
    }

    private static let userLibraryTargets: [LibraryTarget] = [
        LibraryTarget(relativePath: "Library/Application Support", category: .applicationSupport, label: "Application Support"),
        LibraryTarget(relativePath: "Library/Caches", category: .caches, label: "Caches"),
        LibraryTarget(relativePath: "Library/Containers", category: .containers, label: "Containers"),
        LibraryTarget(relativePath: "Library/Group Containers", category: .groupContainers, label: "Group Containers"),
        LibraryTarget(relativePath: "Library/Preferences", category: .preferences, label: "Preferences"),
        LibraryTarget(relativePath: "Library/Saved Application State", category: .savedState, label: "Saved State"),
        LibraryTarget(relativePath: "Library/Logs", category: .logs, label: "Logs"),
        LibraryTarget(relativePath: "Library/HTTPStorages", category: .httpStorages, label: "HTTPStorages"),
        LibraryTarget(relativePath: "Library/WebKit", category: .webKit, label: "WebKit"),
        LibraryTarget(relativePath: "Library/LaunchAgents", category: .launchAgents, label: "LaunchAgents"),
        LibraryTarget(relativePath: "Library/Application Scripts", category: .scripts, label: "Application Scripts"),
        LibraryTarget(relativePath: "Library/Cookies", category: .cookies, label: "Cookies")
    ]

    /// Generic words that must never match on name alone to avoid false positives.
    private static let genericNames: Set<String> = [
        "app", "apps", "helper", "agent", "launcher", "updater", "update", "sync",
        "data", "tools", "tool", "utils", "utility", "client", "server", "desktop",
        "mac", "macos", "osx", "apple", "system", "cloud", "drive", "mail", "notes",
        "music", "video", "photo", "photos", "files", "file", "code", "studio",
        "player", "viewer", "reader", "editor", "manager", "monitor", "cleaner",
        "service", "services", "daemon", "core", "shared", "common", "default"
    ]

    /// Conservative system, vendor & developer library entries excluded from Orphan Leftover detection.
    private static let protectedLibraryNames: Set<String> = [
        "apple", "addressbook", "animoji", "assistant", "audiocomponentregistrar",
        "callhistorydb", "callhistorytransactions", "clouddocs", "cloudkit", "contacts",
        "coredata", "coresimulator", "crashreporter", "crashpad", "developer", "diagnosticreports",
        "dock", "fileprovider", "geoservices", "icloud", "knowledge", "launchservices",
        "mail", "messages", "metadata", "mobile documents", "mobilesync", "passkit",
        "photos", "preferences", "quick look", "safari", "spotlight", "syncedpreferences",
        "tcc", "xcode", "homebrew", "pip", "cocoapods", "yarn", "go-build", "node-gyp",
        "typescript", "pnpm", "bun", "cargo", "rustup", "uv", "poetry", "pre-commit",
        "huggingface", "torch", "ollama", "google", "microsoft", "adobe", "jetbrains",
        "mozilla", "nvidia", "intel", "oracle", "python", "ruby", "perl", "java",
        "tencent", "bytedance", "lark", "feishu", "alibaba", "netease", "electron",
        "chromium", "sparkle", "sentry", "github", "gitlab", "caches", "webkit",
        "httpstorages", "cef", "cefcache", "webview", "opengl", "metal", "swiftpm",
        "org.swift.swiftpm", "cloudtelemetry", "siri", "bird", "nsurlsessiond",
        "geod", "imcore", "sharedfilelists", "application scripts",
        // Non-com.apple.* macOS system daemons & frameworks
        "networkserviceproxy", "differentialprivacy", "familycircled", "familycircle",
        "syncservices", "askpermissiond", "mbuseragent", "icdd", "siriknowledged",
        "localizationswitcherd", "sharedfilelistd", "icloudmailagent", "locationaccessstored",
        "homeenergyd", "intelligenceflow", "instruments", "diskimages", "sirittsservice",
        "baseband", "gamekit", "cups", "swift-frontend", "databases", "webpush",
        "embeddedbinaryvalidationutility", "skgactivityjournal", "group.is.workflow.my.app",
        "org.cups.printingprefs",
        // Developer CLI tools & browser automation binaries
        "ms-playwright", "puppeteer", "camoufox", "gitkrakencli", "gopls", "go",
        "httpx", "mkcert", "katana", "subfinder", "nuclei", "pdtm", "turborepo",
        "vitest", "tree-sitter", "pyinstaller", "virtualenv", "kotlin", "nextjs-nodejs",
        "astro", "fastmcp", "bottom", "cmux", "uncover", "segment", "agently-cli",
        "firestore", "sentrycrash", "installation", "(null)", "~",
        // Active suite / vendor helpers
        "codebuddyextension", "chatgpthelper", "logipluginservicenative", "logitech",
        "ioacloudl", "ubf8t346g9"
    ]

    /// OS-critical hidden files under $HOME that must never be attached to any app uninstaller.
    private static let osCriticalHomeHidden: Set<String> = [
        ".trash", ".ds_store", ".localized", ".cfusertextencoding", ".cups", ".hushlogin",
        ".ssh", ".gnupg", ".gitconfig", ".gitignore", ".gitignore_global", ".git-credentials",
        ".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout", ".zsh_history", ".zsh_sessions",
        ".bashrc", ".bash_profile", ".bash_history", ".bash_sessions", ".profile", ".inputrc",
        ".config", ".local", ".cache", ".state", ".share"
    ]

    /// Lightweight known mapping for popular apps whose .app name differs from their ~/.xxx or ~/.config/xxx folder.
    private static let knownHomeHiddenByAppKey: [String: [String]] = [
        "visual studio code": [".vscode"],
        "com.microsoft.vscode": [".vscode"],
        "visual studio code - insiders": [".vscode-insiders"],
        "cursor": [".cursor"],
        "com.todesktop.230313mzl4w4u92": [".cursor"],
        "windsurf": [".windsurf", ".codeium"],
        "antigravity": [".antigravity", ".gemini"],
        "claude": [".claude"],
        "com.anthropic.claudefordesktop": [".claude"],
        "docker": [".docker"],
        "com.docker.docker": [".docker"],
        "orbstack": [".orbstack"],
        "dev.kdrag0n.macvirt": [".orbstack"],
        "ollama": [".ollama"],
        "android studio": [".android"],
        "warp": [".warp", ".config/warp-terminal"],
        "ghostty": [".config/ghostty"],
        "alacritty": [".config/alacritty"],
        "zed": [".config/zed"],
        "wezterm": [".config/wezterm", ".wezterm.lua"],
        "kitty": [".config/kitty"],
        "clashx": [".config/clash"],
        "clash verge": [".config/clash-verge"],
        "wireshark": [".config/wireshark"],
        "sublime text": [".sublime-text"],
        "karabiner-elements": [".config/karabiner"]
    ]

    /// Strict whitelist of essential macOS & developer CLI hidden files/folders under $HOME (~/.xxx).
    private static let protectedHomeHiddenNames: Set<String> = [
        ".trash", ".ds_store", ".localized", ".cfusertextencoding", ".cups", ".hushlogin",
        ".ssh", ".gnupg", ".gitconfig", ".gitignore", ".gitignore_global", ".git-credentials",
        ".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout", ".zsh_history", ".zsh_sessions",
        ".bashrc", ".bash_profile", ".bash_history", ".bash_sessions", ".profile", ".inputrc",
        ".oh-my-zsh", ".p10k.zsh", ".zcompdump", ".fzf", ".fzf.zsh", ".fzf.bash",
        ".vim", ".vimrc", ".viminfo", ".nvim", ".tmux", ".tmux.conf", ".screenrc",
        ".config", ".local", ".cache", ".state", ".share",
        ".cargo", ".rustup", ".go", ".npm", ".npmrc", ".nvm", ".pnpm-store", ".yarn", ".yarnrc",
        ".bun", ".deno", ".pyenv", ".conda", ".condarc", ".virtualenvs", ".ipython", ".jupyter",
        ".m2", ".gradle", ".ivy2", ".sbt", ".android", ".flutter", ".pub-cache", ".dart",
        ".docker", ".kube", ".helm", ".minikube", ".colima", ".orbstack", ".lima",
        ".aws", ".gcloud", ".azure", ".aliyun", ".tencent", ".terraform.d", ".vault-token",
        ".codex", ".claude", ".cursor", ".vscode", ".vscode-insiders", ".gemini", ".ollama",
        ".swiftpm", ".cocoapods", ".gem", ".rbenv", ".rvm", ".asdf", ".mise", ".nix-profile",
        ".homebrew", ".netrc", ".curlrc", ".wgetrc", ".wget-hsts", ".lesshst",
        ".python_history", ".node_repl_history", ".sqlite_history", ".mysql_history", ".psql_history",
        ".oracle_jre_usage", ".subversion", ".hg", ".hgignore"
    ]

    // MARK: - Installed Apps + Associated Files

    static func scanInstalledApps(
        control: FileOperationCancellation,
        progress: @escaping @MainActor (Int, Int, [InstalledAppInfo]) -> Void,
        completion: @escaping @MainActor ([InstalledAppInfo]) -> Void
    ) {
        queue.async {
            let sorted = HeavyScanCoordinator.shared.run(name: "AppUninstaller", lane: .interactive, control: control) { () -> [InstalledAppInfo] in
                let fm = FileManager.default
                let home = fm.homeDirectoryForCurrentUser
                let appDirs = [
                    URL(fileURLWithPath: "/Applications", isDirectory: true),
                    home.appendingPathComponent("Applications", isDirectory: true)
                ]

                var appURLs: [URL] = []
                for dir in appDirs {
                    guard let children = try? fm.contentsOfDirectory(
                        at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                        options: [.skipsHiddenFiles]
                    ) else { continue }
                    for child in children {
                        if child.pathExtension.lowercased() == "app" {
                            appURLs.append(child.standardizedFileURL)
                        } else if (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                            // Scan 1 level deep for vendor folders like /Applications/Setapp or /Applications/Utilities
                            if let nested = try? fm.contentsOfDirectory(
                                at: child, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                            ) {
                                for sub in nested where sub.pathExtension.lowercased() == "app" {
                                    appURLs.append(sub.standardizedFileURL)
                                }
                            }
                        }
                    }
                }

                // Pre-list ~/Library targets & ~/.xxx once (avoids repeating readdir per app!)
                let libraryCatalog = buildLibraryCatalog(home: home)
                let homeHiddenEntries = listHomeHiddenEntries(home: home)
                let total = appURLs.count
                DispatchQueue.main.async { if !control.isCancelled { progress(0, total, []) } }

                var results = [InstalledAppInfo?](repeating: nil, count: total)
                let lock = NSLock()
                var completed = 0
                var lastEmitTime: TimeInterval = 0
                let nextIndex = LockedCounter()
                let workerCount = HeavyScanCoordinator.recommendedWorkerCount(itemCount: total, maxWorkers: 4)

                let runWorker = {
                    while !control.isCancelled {
                        let idx = nextIndex.next()
                        guard idx < total else { break }
                        let appURL = appURLs[idx]
                        let info = autoreleasepool {
                            inspectApp(
                                at: appURL,
                                libraryCatalog: libraryCatalog,
                                homeHiddenEntries: homeHiddenEntries,
                                control: control
                            )
                        }
                        var snapshotToEmit: (Int, [InstalledAppInfo])?
                        lock.lock()
                        results[idx] = info
                        completed += 1
                        let now = ProcessInfo.processInfo.systemUptime
                        if completed == total || completed == 1 || now - lastEmitTime >= 0.45 {
                            lastEmitTime = now
                            let partial = results.compactMap { $0 }.sorted { $0.totalBytes > $1.totalBytes }
                            snapshotToEmit = (completed, partial)
                        }
                        lock.unlock()
                        if let (done, partial) = snapshotToEmit {
                            DispatchQueue.main.async {
                                if !control.isCancelled { progress(done, total, partial) }
                            }
                        }
                    }
                }

                if workerCount <= 1 {
                    runWorker()
                } else {
                    DispatchQueue.concurrentPerform(iterations: workerCount) { _ in runWorker() }
                }

                return results.compactMap { $0 }.sorted { $0.totalBytes > $1.totalBytes }
            }
            guard let sorted else { return }
            DispatchQueue.main.async {
                if !control.isCancelled { completion(sorted) }
            }
        }
    }

    /// Inspects a single app bundle and all its associated files on demand (fast, for right-click uninstall).
    static func inspectSingleApp(
        at appURL: URL,
        control: FileOperationCancellation,
        completion: @escaping @MainActor (InstalledAppInfo) -> Void
    ) {
        queue.async {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let catalog = buildLibraryCatalog(home: home)
            let hidden = listHomeHiddenEntries(home: home)
            let info = inspectApp(at: appURL.standardizedFileURL, libraryCatalog: catalog, homeHiddenEntries: hidden, control: control)
            DispatchQueue.main.async {
                if !control.isCancelled { completion(info) }
            }
        }
    }

    // MARK: - Orphaned Leftovers Scan (~/Library + ~/ Hidden Dotfiles)

    private struct RunningAppSnapshot: Sendable {
        let localizedName: String?
        let bundleIdentifier: String?
        let bundleURL: URL?

        @MainActor
        static func captureAll() -> [RunningAppSnapshot] {
            NSWorkspace.shared.runningApplications.map {
                RunningAppSnapshot(
                    localizedName: $0.localizedName,
                    bundleIdentifier: $0.bundleIdentifier,
                    bundleURL: $0.bundleURL
                )
            }
        }
    }

    @MainActor
    static func scanOrphanLeftovers(
        ignoredPaths: Set<String>,
        control: FileOperationCancellation,
        progress: @escaping @MainActor (Int, Int, [OrphanLeftoverItem]) -> Void,
        completion: @escaping @MainActor ([OrphanLeftoverItem]) -> Void
    ) {
        let runningApps = RunningAppSnapshot.captureAll()
        queue.async {
            let finalItems = HeavyScanCoordinator.shared.run(name: "OrphanLeftovers", lane: .interactive, control: control) { () -> [OrphanLeftoverItem] in
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser

            // 1. Build comprehensive set of ALL installed apps (user + system + CoreServices)
            let installedTokens = collectAllInstalledAppTokens(home: home, runningApps: runningApps)

            // 2. Gather candidate entries in ~/Library and curated GUI-only ~/.xxx dirs
            // Mole-aligned 60-day inactivity window (checking up to 2 levels inside directories so nested writes aren't missed);
            // verified empty container stubs use a shorter 7-day window.
            let orphanCutoff = Date(timeIntervalSinceNow: -60 * 24 * 3600)
            let stubCutoff = Date(timeIntervalSinceNow: -7 * 24 * 3600)
            let safeAutoSelectCategories: Set<AppAssociatedItem.Category> = [
                .caches, .savedState, .logs, .httpStorages, .webKit
            ]
            struct RawCandidate {
                let url: URL
                let name: String
                let group: OrphanLeftoverItem.Group
                let locationLabel: String
                let isDirectory: Bool
                let modified: Date?
                let isContainerStub: Bool
                let isSafeAutoSelect: Bool
            }
            var candidates: [RawCandidate] = []

            // Group A: ~/Library
            for target in userLibraryTargets {
                guard !control.isCancelled else { break }
                let dirURL = home.appendingPathComponent(target.relativePath, isDirectory: true)
                guard let children = try? fm.contentsOfDirectory(
                    at: dirURL,
                    includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for child in children {
                    let stdPath = child.standardizedFileURL.path
                    if ignoredPaths.contains(stdPath) { continue }
                    if JunkCleanupScanner.isProtectedPath(stdPath) { continue }
                    let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey])
                    if values?.isSymbolicLink == true { continue }

                    let name = child.lastPathComponent
                    if isProtectedOrInstalledLibraryEntry(name: name, installedTokens: installedTokens) {
                        continue
                    }

                    // For LaunchAgents, skip any plist whose target executable still exists on disk (e.g. Homebrew CLI / system helper) or lives on an unmounted external volume.
                    if target.category == .launchAgents, !isBrokenLaunchAgentPlist(at: child) {
                        continue
                    }

                    let isDir = values?.isDirectory ?? false
                    let isStub = (target.category == .containers && isDir && isOrphanedContainerStub(at: child, fm: fm))
                    let effectiveMod = latestActivityDate(at: child, isDirectory: isDir, topLevelMtime: values?.contentModificationDate)
                    let cutoff = isStub ? stubCutoff : orphanCutoff
                    if let mod = effectiveMod, mod > cutoff { continue }

                    let isSafe = isStub || safeAutoSelectCategories.contains(target.category)
                    candidates.append(RawCandidate(
                        url: child.standardizedFileURL,
                        name: name,
                        group: .library,
                        locationLabel: isStub ? L("空壳容器 (Containers)", "Container Stub") : target.label,
                        isDirectory: isDir,
                        modified: effectiveMod,
                        isContainerStub: isStub,
                        isSafeAutoSelect: isSafe
                    ))
                }
            }

            // Group B: ~/ hidden directories — grouped by target path so all associated app names, bundle IDs,
            // AND CLI binaries are checked together. Shared CLI-core dirs (.claude, .gemini, .docker, .ollama) are excluded.
            let orphanHomeHiddenSpecs: [(relPath: String, appKeys: [String], cliBinaries: [String])] = [
                (".vscode", ["visual studio code", "com.microsoft.vscode"], ["code"]),
                (".vscode-insiders", ["visual studio code - insiders", "com.microsoft.vscodeinsiders"], ["code-insiders"]),
                (".cursor", ["cursor", "com.todesktop.230313mzl4w4u92"], ["cursor"]),
                (".windsurf", ["windsurf", "com.exafunction.windsurf"], ["windsurf"]),
                (".codeium", ["windsurf", "com.exafunction.windsurf"], ["windsurf"]),
                (".antigravity", ["antigravity"], ["antigravity"]),
                (".warp", ["warp", "dev.warp.warp-stable"], ["warp"]),
                (".config/warp-terminal", ["warp", "dev.warp.warp-stable"], ["warp"]),
                (".config/ghostty", ["ghostty", "com.mitchellh.ghostty"], ["ghostty"]),
                (".config/alacritty", ["alacritty", "org.alacritty"], ["alacritty"]),
                (".config/zed", ["zed", "dev.zed.zed"], ["zed"]),
                (".config/wezterm", ["wezterm", "com.github.wez.wezterm"], ["wezterm"]),
                (".config/kitty", ["kitty", "net.kovidgoyal.kitty"], ["kitty"]),
                (".config/clash", ["clashx", "clash verge", "mihomo"], ["clash", "mihomo"]),
                (".config/clash-verge", ["clash verge", "io.github.clash-verge-rev.clash-verge-rev"], ["clash-verge"]),
                (".config/wireshark", ["wireshark", "org.wireshark.wireshark"], ["wireshark", "tshark"]),
                (".sublime-text", ["sublime text", "com.sublimetext.4", "com.sublimetext.3"], ["subl"]),
                (".config/karabiner", ["karabiner-elements", "org.pqrs.karabiner-elements.preferences"], ["karabiner_cli"])
            ]
            for spec in orphanHomeHiddenSpecs where !control.isCancelled {
                let anyAppInstalled = spec.appKeys.contains { key in
                    installedTokens.bundleIDs.contains(key)
                        || installedTokens.names.contains(key)
                        || installedTokens.names.contains(key.replacingOccurrences(of: " ", with: ""))
                        || installedTokens.productTokens.contains(key)
                }
                if anyAppInstalled { continue }
                if spec.cliBinaries.contains(where: { isCLIBinaryInstalled($0, home: home) }) { continue }

                let targetURL = home.appendingPathComponent(spec.relPath).standardizedFileURL
                let stdPath = targetURL.path
                if ignoredPaths.contains(stdPath) || JunkCleanupScanner.isProtectedPath(stdPath) { continue }
                let values = try? targetURL.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                let effectiveMod = latestActivityDate(at: targetURL, isDirectory: true, topLevelMtime: values?.contentModificationDate)
                if let mod = effectiveMod, mod > orphanCutoff { continue }
                candidates.append(RawCandidate(
                    url: targetURL,
                    name: targetURL.lastPathComponent,
                    group: .homeHidden,
                    locationLabel: L("主目录隐藏项", "Home Hidden"),
                    isDirectory: true,
                    modified: effectiveMod,
                    isContainerStub: false,
                    isSafeAutoSelect: false
                ))
            }

            // 3. Measure sizes concurrently across 2-4 workers on .utility QoS and stream live snapshots
            let total = candidates.count
            DispatchQueue.main.async { if !control.isCancelled { progress(0, total, []) } }

            var measured = [OrphanLeftoverItem?](repeating: nil, count: total)
            let lock = NSLock()
            var done = 0
            var lastEmitTime: TimeInterval = 0
            let nextIndex = LockedCounter()
            let workerCount = HeavyScanCoordinator.recommendedWorkerCount(itemCount: total, maxWorkers: 4)

            let runWorker = {
                while !control.isCancelled {
                    let idx = nextIndex.next()
                    guard idx < total else { break }
                    let c = candidates[idx]
                    let bytes = autoreleasepool {
                        measureSize(of: c.url, isDirectory: c.isDirectory, control: control)
                    }
                    let item = OrphanLeftoverItem(
                        url: c.url,
                        name: c.name,
                        group: c.group,
                        locationLabel: c.locationLabel,
                        bytes: bytes,
                        modified: c.modified,
                        isDirectory: c.isDirectory,
                        isSafeAutoSelect: c.isSafeAutoSelect
                    )
                    var snapshotToEmit: (Int, [OrphanLeftoverItem])?
                    lock.lock()
                    measured[idx] = item
                    done += 1
                    let now = ProcessInfo.processInfo.systemUptime
                    if done == total || done == 1 || now - lastEmitTime >= 0.45 {
                        lastEmitTime = now
                        let partial = measured.compactMap { $0 }
                            .filter { $0.bytes > 0 || $0.isDirectory }
                            .sorted { $0.bytes > $1.bytes }
                        snapshotToEmit = (done, partial)
                    }
                    lock.unlock()
                    if let (countNow, partial) = snapshotToEmit {
                        DispatchQueue.main.async {
                            if !control.isCancelled { progress(countNow, total, partial) }
                        }
                    }
                }
            }

            if workerCount <= 1 {
                runWorker()
            } else {
                DispatchQueue.concurrentPerform(iterations: workerCount) { _ in runWorker() }
            }

            // Filter out 0-byte / tiny (< 4 KB) non-stub entries, while keeping verified orphaned container stubs.
            var filtered: [OrphanLeftoverItem] = []
            for (idx, item) in measured.enumerated() {
                guard let item else { continue }
                if item.bytes >= 4096 || candidates[idx].isContainerStub {
                    filtered.append(item)
                }
            }
            return filtered.sorted { $0.bytes > $1.bytes }
            }
            guard let finalItems else { return }
            DispatchQueue.main.async {
                if !control.isCancelled { completion(finalItems) }
            }
        }
    }

    /// Detects an orphaned sandbox container stub (contains `.com.apple.containermanagerd.metadata.plist` and no user data).
    private static func isOrphanedContainerStub(at containerURL: URL, fm: FileManager) -> Bool {
        guard let entries = try? fm.contentsOfDirectory(at: containerURL, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return false
        }
        guard !entries.isEmpty else { return false }
        var sawMetadata = false
        for entry in entries {
            let name = entry.lastPathComponent
            if name == ".com.apple.containermanagerd.metadata.plist" || name == "Container.plist" || name == ".DS_Store" {
                if name.hasSuffix(".plist") { sawMetadata = true }
                continue
            }
            if name == "Data" {
                let dataChildren = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                if dataChildren.isEmpty { continue }
                return false
            }
            return false
        }
        return sawMetadata
    }

    /// Re-validates an orphan leftover right before moving it to Trash (protects against symlink swaps, protected/cloud paths, and newly launched apps).
    /// Returns a localized skip reason when unsafe, or `nil` when safe to trash.
    @MainActor
    static func validateOrphanBeforeTrash(url: URL, expectedIsDirectory: Bool) -> String? {
        let stdPath = url.standardizedFileURL.path
        if JunkCleanupScanner.isProtectedPath(stdPath) {
            return L("位于受保护路径，已跳过", "Protected path")
        }
        if JunkCleanupScanner.isCloudSyncPath(stdPath) {
            return L("位于云同步目录，已跳过", "Inside cloud sync folder")
        }
        var st = stat()
        guard lstat(stdPath, &st) == 0 else {
            return L("目标已不存在", "Target no longer exists")
        }
        let modeType = st.st_mode & S_IFMT
        if modeType == S_IFLNK {
            return L("目标已变为符号链接，已跳过", "Target is a symlink")
        }
        let isDirNow = (modeType == S_IFDIR)
        if isDirNow != expectedIsDirectory {
            return L("扫描后目标类型已变更，已跳过", "Target type changed since scan")
        }
        // Re-check currently running apps to ensure the owner wasn't launched after the scan
        let nameLower = url.lastPathComponent.lowercased()
        for running in NSWorkspace.shared.runningApplications {
            if let bid = running.bundleIdentifier?.lowercased(), !bid.isEmpty {
                if nameLower == bid || nameLower.hasPrefix(bid + ".") || nameLower.contains("." + bid) {
                    let display = running.localizedName ?? bid
                    return L("应用「\(display)」正在运行，已跳过", "Skipped because \(display) is running")
                }
            }
        }
        return nil
    }

    /// Unloads a user LaunchAgent plist via `launchctl bootout` before moving it to Trash.
    static func bootoutLaunchAgentIfNeeded(at url: URL) {
        let stdPath = url.standardizedFileURL.path
        guard stdPath.contains("/Library/LaunchAgents/"), stdPath.hasSuffix(".plist") else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = ["bootout", "gui/\(getuid())", stdPath]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
    }

    /// Bounded 2-level mtime check so active subdirectories (e.g. App Support DB writes) are not misclassified by an old top-level folder mtime.
    private static func latestActivityDate(at url: URL, isDirectory: Bool, topLevelMtime: Date?) -> Date? {
        guard isDirectory else { return topLevelMtime }
        var latestSec = Int(topLevelMtime?.timeIntervalSince1970 ?? 0)
        var inspected = 0
        let maxInspect = 128

        func scanLevel(_ path: String, depth: Int) {
            guard depth <= 2, inspected < maxInspect, let dir = opendir(path) else { return }
            defer { closedir(dir) }
            let fd = dirfd(dir)
            while inspected < maxInspect, let ent = readdir(dir) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." || name == ".DS_Store" { continue }
                inspected += 1
                var st = stat()
                guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }
                if st.st_mtimespec.tv_sec > latestSec {
                    latestSec = st.st_mtimespec.tv_sec
                }
                if modeType == S_IFDIR && depth < 2 {
                    scanLevel(path + "/" + name, depth: depth + 1)
                }
            }
        }

        scanLevel(url.path, depth: 1)
        return latestSec > 0 ? Date(timeIntervalSince1970: TimeInterval(latestSec)) : topLevelMtime
    }

    /// Returns true ONLY if a LaunchAgent plist points to a missing local binary (never flags active Homebrew/CLI agents or unmounted /Volumes/ paths).
    private static func isBrokenLaunchAgentPlist(at plistURL: URL) -> Bool {
        guard plistURL.pathExtension.lowercased() == "plist" else { return false }
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return false
        }
        let program: String?
        if let p = dict["Program"] as? String, !p.isEmpty {
            program = p
        } else if let args = dict["ProgramArguments"] as? [String], let first = args.first, !first.isEmpty {
            program = first
        } else {
            return false
        }
        guard let rawProg = program else { return false }
        let expanded = (rawProg as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return false }
        if expanded.hasPrefix("/Volumes/") { return false }
        return !FileManager.default.fileExists(atPath: expanded)
    }

    private static func isCLIBinaryInstalled(_ name: String, home: URL) -> Bool {
        let searchDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            home.appendingPathComponent(".local/bin").path,
            home.appendingPathComponent(".cargo/bin").path,
            home.appendingPathComponent("go/bin").path
        ]
        let fm = FileManager.default
        for dir in searchDirs {
            if fm.isExecutableFile(atPath: "\(dir)/\(name)") {
                return true
            }
        }
        return false
    }

    /// Gently terminates running instances of an app before moving it to Trash.
    @MainActor
    static func terminateRunningApp(bundleID: String?) {
        guard let bundleID, !bundleID.isEmpty else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        for app in running {
            app.terminate()
        }
    }

    // MARK: - Private Helpers

    private struct CatalogEntry {
        let url: URL
        let name: String
        let lowerName: String
        let category: AppAssociatedItem.Category
        let isDirectory: Bool
        let modified: Date?
    }

    private struct HiddenHomeEntry {
        let url: URL
        let name: String
        let isDirectory: Bool
        let modified: Date?
    }

    private static func buildLibraryCatalog(home: URL) -> [CatalogEntry] {
        let fm = FileManager.default
        var entries: [CatalogEntry] = []
        for target in userLibraryTargets {
            let dir = home.appendingPathComponent(target.relativePath, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for child in children {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { continue }
                let name = child.lastPathComponent
                entries.append(CatalogEntry(
                    url: child.standardizedFileURL,
                    name: name,
                    lowerName: name.lowercased(),
                    category: target.category,
                    isDirectory: values?.isDirectory ?? false,
                    modified: values?.contentModificationDate
                ))
            }
        }
        return entries
    }

    private static func listHomeHiddenEntries(home: URL) -> [HiddenHomeEntry] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: home,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey],
            options: []
        ) else { return [] }

        var result: [HiddenHomeEntry] = []
        for child in children {
            let name = child.lastPathComponent
            guard name.hasPrefix("."), name != ".", name != ".." else { continue }
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            result.append(HiddenHomeEntry(
                url: child.standardizedFileURL,
                name: name,
                isDirectory: values?.isDirectory ?? false,
                modified: values?.contentModificationDate
            ))
        }
        return result
    }

    private static func readAppMetadata(at appURL: URL) -> (bundleID: String?, bundleName: String?, displayName: String?, version: String?) {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return (nil, nil, nil, nil)
        }
        let bid = (dict["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bName = (dict["CFBundleName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let dName = (dict["CFBundleDisplayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ver = (dict["CFBundleShortVersionString"] as? String) ?? (dict["CFBundleVersion"] as? String)
        return (bid, bName, dName, ver)
    }

    private static func inspectApp(
        at appURL: URL,
        libraryCatalog: [CatalogEntry],
        homeHiddenEntries: [HiddenHomeEntry],
        control: FileOperationCancellation
    ) -> InstalledAppInfo {
        let meta = readAppMetadata(at: appURL)
        let stem = appURL.deletingPathExtension().lastPathComponent
        let displayName = (meta.displayName?.isEmpty == false ? meta.displayName : nil)
            ?? (meta.bundleName?.isEmpty == false ? meta.bundleName : nil)
            ?? stem
        let appModified = (try? appURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let appBytes = measureSize(of: appURL, isDirectory: true, control: control)

        var associated: [AppAssociatedItem] = [
            AppAssociatedItem(
                url: appURL,
                category: .appBundle,
                bytes: appBytes,
                modified: appModified,
                isDirectory: true
            )
        ]

        // Build conservative match keys
        let lowerBundleID = meta.bundleID?.lowercased()
        var exactNames = Set<String>()
        for candidate in [stem, meta.bundleName, meta.displayName].compactMap({ $0?.lowercased() }) {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 4 && !genericNames.contains(trimmed) {
                exactNames.insert(trimmed)
                let compact = trimmed.replacingOccurrences(of: " ", with: "")
                if compact.count >= 4 && !genericNames.contains(compact) {
                    exactNames.insert(compact)
                }
            }
        }

        // Match ~/Library catalog
        for entry in libraryCatalog where !control.isCancelled {
            if matchesApp(entryLowerName: entry.lowerName, bundleID: lowerBundleID, exactNames: exactNames) {
                let bytes = measureSize(of: entry.url, isDirectory: entry.isDirectory, control: control)
                associated.append(AppAssociatedItem(
                    url: entry.url,
                    category: entry.category,
                    bytes: bytes,
                    modified: entry.modified,
                    isDirectory: entry.isDirectory
                ))
            }
        }

        // Match ~/ hidden dotfiles/dotdirs & ~/.config/<app> via automatic rules + known-app mapping
        // (Home hidden items are default-unchecked in UI so users can opt in safely.)
        let home = FileManager.default.homeDirectoryForCurrentUser
        var seenHiddenPaths = Set<String>()
        var dotTokens = exactNames
        if let bid = lowerBundleID, let lastSeg = bid.split(separator: ".").last.map(String.init), lastSeg.count >= 3, !genericNames.contains(lastSeg) {
            dotTokens.insert(lastSeg)
        }

        // 1. Curated known-app hidden paths (~/.vscode, ~/.cursor, ~/.config/ghostty, etc.)
        var knownRelPaths: [String] = []
        for key in [stem.lowercased(), displayName.lowercased(), lowerBundleID].compactMap({ $0 }) {
            if let mapped = knownHomeHiddenByAppKey[key] {
                knownRelPaths.append(contentsOf: mapped)
            }
        }
        for rel in knownRelPaths where !control.isCancelled {
            let targetURL = home.appendingPathComponent(rel).standardizedFileURL
            if seenHiddenPaths.contains(targetURL.path) { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir) else { continue }
            seenHiddenPaths.insert(targetURL.path)
            let mod = (try? targetURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let bytes = measureSize(of: targetURL, isDirectory: isDir.boolValue, control: control)
            associated.append(AppAssociatedItem(
                url: targetURL,
                category: .homeHidden,
                bytes: bytes,
                modified: mod,
                isDirectory: isDir.boolValue
            ))
        }

        // 2. Automatic exact match against ~/.<token> (excluding OS-critical dotfiles like .ssh/.zshrc)
        for hidden in homeHiddenEntries where !control.isCancelled {
            let lower = hidden.name.lowercased()
            if osCriticalHomeHidden.contains(lower) { continue }
            if seenHiddenPaths.contains(hidden.url.path) { continue }
            let withoutDot = String(lower.dropFirst())
            if withoutDot.count >= 3 && (dotTokens.contains(withoutDot) || (lowerBundleID != nil && withoutDot == lowerBundleID)) {
                seenHiddenPaths.insert(hidden.url.path)
                let bytes = measureSize(of: hidden.url, isDirectory: hidden.isDirectory, control: control)
                associated.append(AppAssociatedItem(
                    url: hidden.url,
                    category: .homeHidden,
                    bytes: bytes,
                    modified: hidden.modified,
                    isDirectory: hidden.isDirectory
                ))
            }
        }

        // 3. Automatic match against ~/.config/<token>
        let xdgConfigDir = home.appendingPathComponent(".config", isDirectory: true)
        for token in dotTokens where token.count >= 3 && !control.isCancelled {
            let candidate = xdgConfigDir.appendingPathComponent(token).standardizedFileURL
            if seenHiddenPaths.contains(candidate.path) { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir) else { continue }
            seenHiddenPaths.insert(candidate.path)
            let mod = (try? candidate.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let bytes = measureSize(of: candidate, isDirectory: isDir.boolValue, control: control)
            associated.append(AppAssociatedItem(
                url: candidate,
                category: .homeHidden,
                bytes: bytes,
                modified: mod,
                isDirectory: isDir.boolValue
            ))
        }

        // Keep appBundle first, sort leftovers by size descending
        let bundleFirst = associated.first
        let rest = associated.dropFirst().sorted { $0.bytes > $1.bytes }
        let ordered = (bundleFirst.map { [$0] } ?? []) + rest

        return InstalledAppInfo(
            url: appURL,
            name: displayName,
            bundleID: meta.bundleID,
            version: meta.version,
            modified: appModified,
            appBytes: appBytes,
            associatedItems: ordered
        )
    }

    private static func matchesApp(entryLowerName: String, bundleID: String?, exactNames: Set<String>) -> Bool {
        // Strip common suffixes like .plist, .savedstate, .binarycookies
        var base = entryLowerName
        for ext in [".plist", ".savedstate", ".binarycookies", ".lssave"] {
            if base.hasSuffix(ext) {
                base = String(base.dropLast(ext.count))
            }
        }

        if let bid = bundleID, !bid.isEmpty {
            if base == bid || entryLowerName == bid { return true }
            if base.hasPrefix(bid + ".") || base.hasPrefix("group." + bid) { return true }
            // TeamID-prefixed Group Container (e.g. UBF8T346G9.com.microsoft.teams)
            if base.hasSuffix("." + bid) || base.contains("." + bid + ".") { return true }
        }

        for name in exactNames {
            if base == name { return true }
            if base.hasPrefix(name + ".") || base.hasPrefix(name + " ") { return true }
        }
        return false
    }

    private struct InstalledTokenIndex {
        var bundleIDs: Set<String> = []
        var names: Set<String> = []
        var productTokens: Set<String> = []
    }

    private static func collectAllInstalledAppTokens(home: URL, runningApps: [RunningAppSnapshot]) -> InstalledTokenIndex {
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/Caskroom", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/Caskroom", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]

        var index = InstalledTokenIndex()
        var appURLs: [URL] = []

        func registerAppTokens(name: String?, bundleID: String?) {
            if let raw = name?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                index.names.insert(raw)
                index.names.insert(raw.replacingOccurrences(of: " ", with: ""))
                for tok in raw.components(separatedBy: CharacterSet(charactersIn: " .-_/")) where tok.count >= 3 && !genericNames.contains(tok) {
                    index.productTokens.insert(tok)
                }
            }
            if let bid = bundleID?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !bid.isEmpty {
                index.bundleIDs.insert(bid)
                let parts = bid.split(separator: ".").map(String.init)
                for part in parts.dropFirst() where part.count >= 3 && !genericNames.contains(part) {
                    index.productTokens.insert(part)
                }
            }
        }

        // 1. Include all currently running applications (snapshotted on MainActor)
        for running in runningApps {
            registerAppTokens(name: running.localizedName, bundleID: running.bundleIdentifier)
            if let url = running.bundleURL {
                appURLs.append(url)
            }
        }

        // 2. Scan installed app directories (up to 2 levels deep) plus PreferencePanes / Input Methods / QuickLook / Screen Savers
        for root in roots {
            guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for child in children {
                if child.pathExtension.lowercased() == "app" {
                    appURLs.append(child)
                } else if (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let nested = try? fm.contentsOfDirectory(at: child, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for sub in nested where sub.pathExtension.lowercased() == "app" {
                        appURLs.append(sub)
                    }
                }
            }
        }
        let bundlePluginRoots = [
            URL(fileURLWithPath: "/Library/PreferencePanes", isDirectory: true),
            home.appendingPathComponent("Library/PreferencePanes", isDirectory: true),
            URL(fileURLWithPath: "/Library/Input Methods", isDirectory: true),
            home.appendingPathComponent("Library/Input Methods", isDirectory: true),
            URL(fileURLWithPath: "/Library/QuickLook", isDirectory: true),
            home.appendingPathComponent("Library/QuickLook", isDirectory: true),
            URL(fileURLWithPath: "/Library/Screen Savers", isDirectory: true),
            home.appendingPathComponent("Library/Screen Savers", isDirectory: true)
        ]
        let pluginExts: Set<String> = ["app", "prefpane", "qlgenerator", "saver"]
        for root in bundlePluginRoots {
            guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for child in children where pluginExts.contains(child.pathExtension.lowercased()) {
                appURLs.append(child)
            }
        }

        // 3. Extract metadata + executable name + embedded LoginItems helpers
        var seenAppPaths = Set<String>()
        for appURL in appURLs {
            let stdPath = appURL.standardizedFileURL.path
            guard seenAppPaths.insert(stdPath).inserted else { continue }
            let meta = readAppMetadata(at: appURL)
            let stem = appURL.deletingPathExtension().lastPathComponent
            registerAppTokens(name: stem, bundleID: meta.bundleID)
            registerAppTokens(name: meta.bundleName, bundleID: nil)
            registerAppTokens(name: meta.displayName, bundleID: nil)
            if let plistData = try? Data(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")),
               let dict = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
               let execName = dict["CFBundleExecutable"] as? String {
                registerAppTokens(name: execName, bundleID: nil)
            }
            // Also register embedded LoginItems helper bundle IDs
            let loginItemsDir = appURL.appendingPathComponent("Contents/Library/LoginItems", isDirectory: true)
            if let helpers = try? fm.contentsOfDirectory(at: loginItemsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for helper in helpers where helper.pathExtension.lowercased() == "app" {
                    let hMeta = readAppMetadata(at: helper)
                    registerAppTokens(name: helper.deletingPathExtension().lastPathComponent, bundleID: hMeta.bundleID)
                }
            }
        }
        return index
    }

    private static func isProtectedOrInstalledLibraryEntry(name: String, installedTokens: InstalledTokenIndex) -> Bool {
        if UUID(uuidString: name) != nil { return true }
        let lower = name.lowercased()
        if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.hasPrefix("apple.") {
            return true
        }
        var base = lower
        for ext in [".plist", ".savedstate", ".binarycookies", ".lssave", ".db", ".sqlite"] {
            if base.hasSuffix(ext) {
                base = String(base.dropLast(ext.count))
            }
        }
        if protectedLibraryNames.contains(base) || protectedLibraryNames.contains(lower) {
            return true
        }
        // Check exact or prefix/suffix match against installed bundle IDs
        for bid in installedTokens.bundleIDs {
            if base == bid || base.hasPrefix(bid + ".") || base.hasPrefix("group." + bid) || base.hasSuffix("." + bid) || base.contains("." + bid + ".") {
                return true
            }
        }
        // Check exact match against installed app names
        let compact = base.replacingOccurrences(of: " ", with: "")
        if installedTokens.names.contains(base) || installedTokens.names.contains(compact) {
            return true
        }
        // Split on `.`, `-`, `_`, and whitespace so entries like `tencent-meeting`, `WeChat_Data`,
        // `TEAMID.com.vendor.product`, or `Code Helper` match installed apps & vendors accurately.
        let tokens = base.components(separatedBy: CharacterSet(charactersIn: ".-_ ")).filter { !$0.isEmpty }
        for token in tokens where token.count >= 3 {
            if protectedLibraryNames.contains(token) || installedTokens.names.contains(token) || installedTokens.productTokens.contains(token) {
                return true
            }
        }
        return false
    }

    private static func isProtectedOrInstalledHomeHidden(name: String, installedTokens: InstalledTokenIndex) -> Bool {
        let lower = name.lowercased()
        if protectedHomeHiddenNames.contains(lower) { return true }
        if lower.hasPrefix(".zcompdump") || lower.hasPrefix(".zsh") || lower.hasPrefix(".bash") { return true }
        let stem = String(lower.dropFirst())
        if stem.count < 3 { return true }
        if installedTokens.names.contains(stem) || installedTokens.productTokens.contains(stem) {
            return true
        }
        for bid in installedTokens.bundleIDs where bid == stem || bid.hasSuffix("." + stem) {
            return true
        }
        return false
    }

    private static func measureSize(of url: URL, isDirectory: Bool, control: FileOperationCancellation) -> Int64 {
        if !isDirectory {
            var st = stat()
            if lstat(url.path, &st) == 0 {
                return Int64(st.st_blocks) * 512
            }
            return 0
        }
        return DirectorySpaceScanner.scan(url, control: control, entryLimit: 25_000, detailed: false).bytes
    }
}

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

    /// Conservative system & developer library entries excluded from Orphan Leftover detection.
    private static let protectedLibraryNames: Set<String> = [
        "apple", "addressbook", "animoji", "assistant", "audiocomponentregistrar",
        "callhistorydb", "callhistorytransactions", "clouddocs", "cloudkit", "contacts",
        "coredata", "coresimulator", "crashreporter", "developer", "diagnosticreports",
        "dock", "fileprovider", "geoservices", "icloud", "knowledge", "launchservices",
        "mail", "messages", "metadata", "mobile documents", "mobilesync", "passkit",
        "photos", "preferences", "quick look", "safari", "spotlight", "syncedpreferences",
        "tcc", "xcode", "homebrew", "pip", "cocoapods", "yarn", "go-build", "node-gyp",
        "typescript", "pnpm", "bun", "cargo", "rustup", "uv", "poetry", "pre-commit",
        "huggingface", "torch", "ollama", "google", "microsoft", "adobe", "jetbrains",
        "mozilla", "nvidia", "intel", "oracle", "python", "ruby", "perl", "java"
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
        progress: @escaping @MainActor (Int, Int) -> Void,
        completion: @escaping @MainActor ([InstalledAppInfo]) -> Void
    ) {
        queue.async {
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
            DispatchQueue.main.async { if !control.isCancelled { progress(0, total) } }

            var results = [InstalledAppInfo?](repeating: nil, count: total)
            let lock = NSLock()
            var completed = 0
            let nextIndex = LockedCounter()
            let workerCount = min(max(1, total), max(2, min(ProcessInfo.processInfo.activeProcessorCount / 2, 4)))

            let runWorker = {
                while !control.isCancelled {
                    let idx = nextIndex.next()
                    guard idx < total else { break }
                    let appURL = appURLs[idx]
                    let info = inspectApp(
                        at: appURL,
                        libraryCatalog: libraryCatalog,
                        homeHiddenEntries: homeHiddenEntries,
                        control: control
                    )
                    lock.lock()
                    results[idx] = info
                    completed += 1
                    let done = completed
                    lock.unlock()
                    if done == total || done.isMultiple(of: 4) {
                        DispatchQueue.main.async { if !control.isCancelled { progress(done, total) } }
                    }
                }
            }

            if workerCount <= 1 {
                runWorker()
            } else {
                DispatchQueue.concurrentPerform(iterations: workerCount) { _ in runWorker() }
            }

            let sorted = results.compactMap { $0 }.sorted { $0.totalBytes > $1.totalBytes }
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

    static func scanOrphanLeftovers(
        ignoredPaths: Set<String>,
        control: FileOperationCancellation,
        progress: @escaping @MainActor (Int) -> Void,
        completion: @escaping @MainActor ([OrphanLeftoverItem]) -> Void
    ) {
        queue.async {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser

            // 1. Build comprehensive set of ALL installed apps (user + system + CoreServices)
            let installedTokens = collectAllInstalledAppTokens(home: home)

            // 2. Gather candidate entries in ~/Library and ~/.xxx
            struct RawCandidate {
                let url: URL
                let name: String
                let group: OrphanLeftoverItem.Group
                let locationLabel: String
                let isDirectory: Bool
                let modified: Date?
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
                    let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey])
                    if values?.isSymbolicLink == true { continue }

                    let name = child.lastPathComponent
                    if isProtectedOrInstalledLibraryEntry(name: name, installedTokens: installedTokens) {
                        continue
                    }
                    candidates.append(RawCandidate(
                        url: child.standardizedFileURL,
                        name: name,
                        group: .library,
                        locationLabel: target.label,
                        isDirectory: values?.isDirectory ?? false,
                        modified: values?.contentModificationDate
                    ))
                }
            }

            // Group B: ~/ hidden dotfiles/dotdirs (strictly whitelisted!)
            let hiddenEntries = listHomeHiddenEntries(home: home)
            for entry in hiddenEntries where !control.isCancelled {
                let stdPath = entry.url.standardizedFileURL.path
                if ignoredPaths.contains(stdPath) { continue }
                if isProtectedOrInstalledHomeHidden(name: entry.name, installedTokens: installedTokens) {
                    continue
                }
                candidates.append(RawCandidate(
                    url: entry.url.standardizedFileURL,
                    name: entry.name,
                    group: .homeHidden,
                    locationLabel: L("主目录隐藏项", "Home Hidden"),
                    isDirectory: entry.isDirectory,
                    modified: entry.modified
                ))
            }

            // 3. Measure sizes concurrently across 2-4 workers on .utility QoS
            let total = candidates.count
            var measured = [OrphanLeftoverItem?](repeating: nil, count: total)
            let lock = NSLock()
            var done = 0
            let nextIndex = LockedCounter()
            let workerCount = min(max(1, total), max(2, min(ProcessInfo.processInfo.activeProcessorCount / 2, 4)))

            let runWorker = {
                while !control.isCancelled {
                    let idx = nextIndex.next()
                    guard idx < total else { break }
                    let c = candidates[idx]
                    let bytes = measureSize(of: c.url, isDirectory: c.isDirectory, control: control)
                    let item = OrphanLeftoverItem(
                        url: c.url,
                        name: c.name,
                        group: c.group,
                        locationLabel: c.locationLabel,
                        bytes: bytes,
                        modified: c.modified,
                        isDirectory: c.isDirectory
                    )
                    lock.lock()
                    measured[idx] = item
                    done += 1
                    let countNow = done
                    lock.unlock()
                    if countNow == total || countNow.isMultiple(of: 12) {
                        DispatchQueue.main.async { if !control.isCancelled { progress(countNow) } }
                    }
                }
            }

            if workerCount <= 1 {
                runWorker()
            } else {
                DispatchQueue.concurrentPerform(iterations: workerCount) { _ in runWorker() }
            }

            // Filter out 0-byte empty stubs? Keep > 0 bytes or directories so real leftovers surface cleanly.
            let finalItems = measured.compactMap { $0 }
                .filter { $0.bytes > 0 || $0.isDirectory }
                .sorted { $0.bytes > $1.bytes }

            DispatchQueue.main.async {
                if !control.isCancelled { completion(finalItems) }
            }
        }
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

    private final class LockedCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int {
            lock.lock()
            let cur = value
            value += 1
            lock.unlock()
            return cur
        }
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

        // Match ~/ hidden dotfiles/dotdirs (strict exact match on `.name`, skipping protected CLI tools)
        for hidden in homeHiddenEntries where !control.isCancelled {
            let lower = hidden.name.lowercased()
            if protectedHomeHiddenNames.contains(lower) { continue }
            let withoutDot = String(lower.dropFirst())
            if withoutDot.count >= 4 && (exactNames.contains(withoutDot) || (lowerBundleID != nil && withoutDot == lowerBundleID)) {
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

    private static func collectAllInstalledAppTokens(home: URL) -> InstalledTokenIndex {
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]

        var index = InstalledTokenIndex()
        var appURLs: [URL] = []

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

        for appURL in appURLs {
            let meta = readAppMetadata(at: appURL)
            let stem = appURL.deletingPathExtension().lastPathComponent.lowercased()
            index.names.insert(stem)
            index.names.insert(stem.replacingOccurrences(of: " ", with: ""))
            if let bName = meta.bundleName?.lowercased(), !bName.isEmpty {
                index.names.insert(bName)
                index.names.insert(bName.replacingOccurrences(of: " ", with: ""))
            }
            if let dName = meta.displayName?.lowercased(), !dName.isEmpty {
                index.names.insert(dName)
                index.names.insert(dName.replacingOccurrences(of: " ", with: ""))
            }
            if let bid = meta.bundleID?.lowercased(), !bid.isEmpty {
                index.bundleIDs.insert(bid)
                let parts = bid.split(separator: ".").map(String.init)
                if parts.count >= 2 {
                    let vendor = parts[1]
                    if vendor.count >= 3 { index.productTokens.insert(vendor) }
                }
                if let last = parts.last, last.count >= 3 {
                    index.productTokens.insert(last)
                }
            }
        }
        return index
    }

    private static func isProtectedOrInstalledLibraryEntry(name: String, installedTokens: InstalledTokenIndex) -> Bool {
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
        // Check exact or prefix match against installed bundle IDs
        for bid in installedTokens.bundleIDs {
            if base == bid || base.hasPrefix(bid + ".") || base.hasPrefix("group." + bid) || base.hasSuffix("." + bid) || base.contains("." + bid + ".") {
                return true
            }
        }
        // Check exact match against installed app names or vendor/product tokens
        let compact = base.replacingOccurrences(of: " ", with: "")
        if installedTokens.names.contains(base) || installedTokens.names.contains(compact) {
            return true
        }
        // Reverse-DNS entry like `com.vendor.product` or `TEAMID.com.vendor.product`
        let parts = base.split(separator: ".").map(String.init)
        for part in parts where part.count >= 4 {
            if installedTokens.names.contains(part) || installedTokens.productTokens.contains(part) {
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
        return DirectorySpaceScanner.scan(url, control: control, entryLimit: 50_000, detailed: false).bytes
    }
}

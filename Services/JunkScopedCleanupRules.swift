import AppKit
import Darwin
import Foundation

/// Narrow, independently auditable rules for non-standard cache leaves.
/// Never treat the containing messaging profile, installed runtime, or shared
/// group container as disposable. Allocation-only rows cannot be cleanup targets.
enum JunkScopedCleanupRules {
    struct Candidate {
        let path: String
        let name: String
        let detail: String
        let category: JunkCategory
        let owners: [String]
        let occupancyOnly: Bool
        var minimumBytes: Int64 = 64 * 1024
        var oldFiles: OldFileRule? = nil
    }

    struct OldFileRule {
        let days: Int
        let suffixes: Set<String>
        let maxDepth: Int
    }

    static func physical(_ path: String, inside base: String? = nil, directory: Bool = true) -> Bool {
        // Finder can expose links that appear to be ordinary directories.
        // Check the complete physical path (not just the leaf's lstat).
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
              !path.contains("\n"), !path.contains("\r") else { return false }
        let canonical = url.resolvingSymlinksInPath().path
        if let base {
            let lexicalBase = URL(fileURLWithPath: base).standardizedFileURL
            let canonicalBase = lexicalBase.resolvingSymlinksInPath().path
            guard url.path.hasPrefix(lexicalBase.path + "/"),
                  canonical == canonicalBase + String(url.path.dropFirst(lexicalBase.path.count)) else { return false }
        } else {
            guard canonical == url.path else { return false }
        }
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        let type = st.st_mode & S_IFMT
        guard directory ? type == S_IFDIR : type == S_IFREG || type == S_IFDIR else { return false }
        var fs = Darwin.statfs()
        guard statfs(url.path, &fs) == 0, (fs.f_flags & UInt32(MNT_LOCAL)) != 0 else { return false }
        return true
    }

    private static func childDirs(_ root: String, home: String) -> [String] {
        guard physical(root, inside: home),
              let names = try? FileManager.default.contentsOfDirectory(atPath: root), names.count <= 512 else { return [] }
        return names.sorted().filter { !$0.hasPrefix(".") && physical(root + "/" + $0, inside: home) }.map { root + "/" + $0 }
    }

    static let wechatOwners = ["com.tencent.xinwechat", "wechat", "wechatapp", "wechatappex"]
    static let wecomOwners = ["com.tencent.weworkmac", "wework", "wecom", "wxwork"]
    static let obsidianOwners = ["md.obsidian", "obsidian"]
    private static let webLeaves = ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage"]
    private static let electronLeaves = webLeaves + ["DawnWebGPUCache", "DawnGraphiteCache"]

    private static func cacheTitle(_ leaf: String) -> String {
        switch leaf {
        case "Cache": return L("网页缓存", "Web cache")
        case "Code Cache": return L("代码缓存", "Code cache")
        case "GPUCache": return L("GPU 缓存", "GPU cache")
        case "Service Worker/CacheStorage": return L("Service Worker 缓存", "Service Worker cache")
        case "DawnWebGPUCache": return "WebGPU " + L("缓存", "cache")
        case "DawnGraphiteCache": return "Graphite " + L("缓存", "cache")
        default: return leaf
        }
    }

    /// Detect only exact cache roots and immediate Chromium profile leaves.
    static func cacheLeaves(home: String, control: FileOperationCancellation) -> [Candidate] {
        guard !control.isCancelled else { return [] }
        var results: [Candidate] = []
        var seen = Set<String>()
        func add(_ path: String, _ name: String, _ owners: [String], occupancyOnly: Bool = false) {
            guard !control.isCancelled, physical(path, inside: home), seen.insert(path).inserted else { return }
            results.append(Candidate(path: path, name: name,
                detail: occupancyOnly
                    ? L("共享容器缓存 · 无法确定独占应用归属，仅展示占用", "Shared-container cache · owner not uniquely verified; allocation only")
                    : L("仅可重建的缓存叶目录；保留消息、登录态、数据库及用户文件", "Rebuildable cache leaf only; messages, sessions, databases and user files retained"),
                category: .appCaches, owners: owners, occupancyOnly: occupancyOnly))
        }
        let wechat = home + "/Library/Containers/com.tencent.xinWeChat/Data"
        let wecom = home + "/Library/Containers/com.tencent.WeWorkMac/Data"
        let miniProgram = wechat + "/.wxapplet/WMPF"
        // Never trash the whole runtime: only preloads and public libraries
        // are rebuildable. Other mini-program state (including music) stays.
        add(miniProgram + "/mpfastload", L("微信小程序预加载缓存", "WeChat mini-program preload cache"), wechatOwners)
        add(miniProgram + "/applet/publicLib", L("微信小程序公共资源缓存", "WeChat mini-program public resource cache"), wechatOwners)
        // Ordinals are stable within the sorted inventory. Show distinct
        // labels without exposing opaque account/profile identifiers; the
        // original path remains available to the user via Reveal/tooltip.
        for (index, profile) in childDirs(wechat + "/Documents/app_data/radium/web/profiles", home: home).enumerated() {
            for leaf in webLeaves {
                add(profile + "/" + leaf, L("微信", "WeChat") + " · " + cacheTitle(leaf) + " · " + L("配置 \(index + 1)", "Profile \(index + 1)"), wechatOwners)
            }
        }
        for (index, profile) in childDirs(wecom + "/Documents/cefcache", home: home).enumerated() {
            for leaf in webLeaves {
                add(profile + "/" + leaf, L("企业微信", "WeCom") + " · " + cacheTitle(leaf) + " · " + L("配置 \(index + 1)", "Profile \(index + 1)"), wecomOwners)
            }
        }
        let obsidian = home + "/Library/Application Support/obsidian"
        for leaf in electronLeaves { add(obsidian + "/" + leaf, "Obsidian · " + cacheTitle(leaf), obsidianOwners) }
        for (index, profile) in childDirs(obsidian + "/Partitions", home: home).enumerated() {
            for leaf in electronLeaves { add(profile + "/" + leaf, "Obsidian · " + cacheTitle(leaf) + " · " + L("配置 \(index + 1)", "Profile \(index + 1)"), obsidianOwners) }
        }
        // A group ID or team prefix is not proof of exclusive ownership;
        // all third-party group cache leaf rows are informational only.
        let groupRoot = home + "/Library/Group Containers"
        for group in childDirs(groupRoot, home: home) {
            let id = URL(fileURLWithPath: group).lastPathComponent
            let low = id.lowercased()
            guard !low.hasPrefix("group.com.apple."), !low.hasPrefix("com.apple."),
                  !low.hasPrefix("systemgroup.com.apple."), !low.contains(".apple.") else { continue }
            // The group entitlement can be shared by multiple applications
            // or extensions. Every generic group row is read-only.
            for leaf in ["Caches", "Library/Caches"] {
                add(group + "/" + leaf, id + " · " + leaf, [], occupancyOnly: true)
            }
        }
        return results
    }

    /// The exact syntactic rules are reapplied at cleanup time. No wildcard
    /// broadening, no parent cache/profile, no password, IndexedDB or storage.
    static func cleanableCacheLeaf(_ path: String, home: String) -> Bool {
        guard physical(path, inside: home) else { return false }
        let rel = String(path.dropFirst(home.count + 1))
        let miniProgram = "Library/Containers/com.tencent.xinWeChat/Data/.wxapplet/WMPF"
        if [miniProgram + "/mpfastload", miniProgram + "/applet/publicLib"].contains(rel) { return true }
        let prefixes = [
            "Library/Containers/com.tencent.xinWeChat/Data/Documents/app_data/radium/web/profiles/",
            "Library/Containers/com.tencent.WeWorkMac/Data/Documents/cefcache/"
        ]
        for prefix in prefixes where rel.hasPrefix(prefix) {
            let tail = String(rel.dropFirst(prefix.count))
            guard let slash = tail.firstIndex(of: "/"), slash != tail.startIndex,
                  !tail[..<slash].hasPrefix(".") else { return false }
            return webLeaves.contains(String(tail[tail.index(after: slash)...]))
        }
        let obsidian = "Library/Application Support/obsidian/"
        if rel.hasPrefix(obsidian) {
            let tail = String(rel.dropFirst(obsidian.count))
            if electronLeaves.contains(tail) { return true }
            if tail.hasPrefix("Partitions/") {
                let part = String(tail.dropFirst("Partitions/".count))
                if let slash = part.firstIndex(of: "/"), slash != part.startIndex, !part[..<slash].hasPrefix(".") {
                    return electronLeaves.contains(String(part[part.index(after: slash)...]))
                }
            }
        }
        // Entitlements can grant several apps or extensions access to one
        // Group Container. Even an exact installed bundle ID is not proof
        // of exclusive ownership, therefore no generic shared-group leaf may
        // ever reach this deletion validator.
        return false
    }

    /// Allows cleaning either an exact cleanable cache leaf directory or a
    /// physical file/subdirectory strictly inside one (for selective drill-down).
    static func cleanableScopedCacheTarget(_ path: String, home: String) -> Bool {
        guard physical(path, inside: home, directory: false) else { return false }
        if cleanableCacheLeaf(path, home: home) { return true }
        let homePrefix = URL(fileURLWithPath: home).standardizedFileURL.path + "/"
        var current = URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent().path
        while current.hasPrefix(homePrefix) {
            if cleanableCacheLeaf(current, home: home) { return true }
            let parent = URL(fileURLWithPath: current).deletingLastPathComponent().path
            if parent == current { break }
            current = parent
        }
        return false
    }

    static func ownerIsIdle(_ path: String, control: FileOperationCancellation = FileOperationCancellation(),
                            run: JunkCLICommandRunner.Run = JunkCLICommandRunner.run) -> Bool {
        // A warning, timeout, permission denial or interrupted enumeration is
        // not proof of an idle directory. Never kill another application's
        // processes. lsof only reads descriptor metadata.
        var st = stat()
        let isRegularFile = lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
        let args = isRegularFile ? ["-t", "--", path] : ["-t", "+D", path]
        let result = run("/usr/sbin/lsof", args, [:], 5, control)
        return !control.isCancelled && result.exitCode == 1 && result.output.isEmpty
    }

    static func allocatedBytes(_ path: String, control: FileOperationCancellation,
                               run: JunkCLICommandRunner.Run = JunkCLICommandRunner.run) -> Int64? {
        guard !control.isCancelled else { return nil }
        // Most shared-container cache roots are empty placeholders. Avoid
        // launching a separate du process for each one. Only a complete,
        // descriptor-bound empty-directory enumeration establishes this
        // fast path; inaccessible/nonempty/changed roots use bounded du.
        var before = stat()
        if lstat(path, &before) == 0, (before.st_mode & S_IFMT) == S_IFDIR {
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd >= 0 {
                if let directory = fdopendir(fd) {
                    var empty = true
                    var ended = false
                    while !control.isCancelled {
                        errno = 0
                        guard let entry = readdir(directory) else { ended = errno == 0; break }
                        let name = POSIXDirectoryHelpers.nameString(from: entry)
                        if name != "." && name != ".." { empty = false; break }
                    }
                    var after = stat(), current = stat()
                    let unchanged = fstat(fd, &after) == 0 && lstat(path, &current) == 0
                        && before.st_dev == after.st_dev && before.st_ino == after.st_ino
                        && after.st_dev == current.st_dev && after.st_ino == current.st_ino
                        && before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec
                        && before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec
                        && after.st_mtimespec.tv_sec == current.st_mtimespec.tv_sec
                        && after.st_mtimespec.tv_nsec == current.st_mtimespec.tv_nsec
                    closedir(directory)
                    if empty, ended, unchanged, !control.isCancelled, after.st_blocks >= 0,
                       Int64(after.st_blocks) <= Int64.max / 512 {
                        return Int64(after.st_blocks) * 512
                    }
                } else { close(fd) }
            }
        }
        guard !control.isCancelled else { return nil }
        let result = run("/usr/bin/du", ["-skx", path], [:], 4, control)
        guard result.succeeded, !control.isCancelled,
              let kb = result.output.split(whereSeparator: \.isWhitespace).first.flatMap({ Int64($0) }),
              kb >= 0, kb <= Int64.max / 1024 else { return nil }
        return kb * 1024
    }

    /// Only examine regular-file metadata, within one physical volume and
    /// a bounded depth/time budget. Unknown permissions/partial traversal
    /// returns nil, never a misleading partial free-space estimate.
    static func allocatedOldFiles(_ path: String, rule: OldFileRule,
                                  control: FileOperationCancellation,
                                  budget: TimeInterval = 2, now: Date = Date()) -> Int64? {
        var rootStat = stat()
        guard physical(path), lstat(path, &rootStat) == 0 else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var failed = false
        guard let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: path),
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles],
            errorHandler: { _,_ in failed = true; return false }) else { return nil }
        var total: Int64 = 0
        var seen = Set<String>()
        let cutoff = Int(now.timeIntervalSince1970) - rule.days * 86400
        for case let entry as URL in enumerator {
            guard !control.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var st = stat()
            guard lstat(entry.path, &st) == 0 else { return nil }
            let type = st.st_mode & S_IFMT
            if st.st_dev != rootStat.st_dev || type == S_IFLNK || enumerator.level >= rule.maxDepth {
                enumerator.skipDescendants()
            }
            guard st.st_dev == rootStat.st_dev, type == S_IFREG, st.st_mtimespec.tv_sec < cutoff,
                  rule.suffixes.contains(entry.pathExtension.lowercased()) else { continue }
            if st.st_nlink > 1, !seen.insert("\(st.st_dev):\(st.st_ino)").inserted { continue }
            let value = Int64(st.st_blocks) * 512
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = next
        }
        return failed || control.isCancelled ? nil : total
    }

    /// Occupancy only. The limit prevents user-wide enumeration or a deep
    /// privileged sweep. No account data or backup contents are opened.
    static func reviewRoots(home: String, control: FileOperationCancellation) -> [Candidate] {
        var result: [Candidate] = []
        func add(_ path: String, _ name: String, _ detail: String, _ category: JunkCategory = .largeCaches,
                 threshold: Int64 = 1024 * 1024, oldFiles: OldFileRule? = nil) {
            guard !control.isCancelled,
                  (path.hasPrefix(home + "/") ? physical(path, inside: home) : physical(path)) else { return }
            result.append(.init(path: path, name: name, detail: detail, category: category, owners: [],
                                occupancyOnly: true, minimumBytes: threshold, oldFiles: oldFiles))
        }
        let payload = L("只显示占用；使用所属应用管理，不能作为垃圾直接删除", "Allocation only; manage with owner application, never delete here")
        let review: [(String,String)] = [
            ("Library/Mail", L("邮件数据", "Mail data")),
            ("Library/Developer/CoreSimulator/Devices", L("iOS 模拟器设备数据", "iOS simulator device data")),
            ("Library/Caches/chrome-devtools-mcp", "Chrome DevTools MCP"),
            ("Library/Caches/ms-playwright-mcp", "Playwright MCP"),
            ("Library/Application Support/MobileSync/Backup", L("iOS/iPadOS 设备备份", "iOS/iPadOS device backups")),
            ("Library/Application Support/Codex/staging", "Codex · " + L("更新暂存", "Update staging")),
            ("Library/Application Support/Codex/marketplace-staging", "Codex · " + L("市场暂存", "Marketplace staging")),
            ("Library/Application Support/Codex/daemon-releases", "Codex · " + L("服务版本（保留活动版本）", "Daemon releases (active versions retained)")),
            (".lima", "Lima VM"), (".colima/_lima", "Colima VM"), ("OrbStack", "OrbStack"),
            ("Library/Containers/com.docker.docker/Data", "Docker Desktop VM"),
            ("Library/Android/sdk/system-images", "Android SDK system images"), (".android/avd", "Android AVD"),
            (".local/share/mise/installs", "mise installed runtimes"), ("fvm/versions", "FVM Flutter SDKs"),
            (".ivy2/cache", "Ivy cache"), (".nuget/packages", "NuGet packages"),
            ("Conductor/workspaces", "Conductor workspaces"), ("Conductor/archived-contexts", "Conductor archived contexts")
        ]
        for (path, name) in review {
            let category: JunkCategory = (path.contains("/Codex/") || path.contains("chrome-devtools-mcp") || path.contains("ms-playwright-mcp")) ? .aiToolCaches : .largeCaches
            let reason: String
            switch path {
            case "Library/Mail":
                reason = L("包含邮件、附件和账户索引；属于用户数据，不能作为垃圾清理",
                           "Contains mail, attachments and account indexes; user data, not junk")
            case "Library/Developer/CoreSimulator/Devices":
                reason = L("模拟器可能包含开发中的应用和数据；仅通过 Xcode 清理明确不可用的设备",
                           "Simulators can contain working apps and data; remove only explicitly unavailable devices through Xcode")
            case "Library/Application Support/MobileSync/Backup":
                reason = L("设备备份可能是唯一副本；请通过 Finder 管理备份",
                           "Device backups may be the only copy; manage backups in Finder")
            case "Library/Caches/chrome-devtools-mcp", "Library/Caches/ms-playwright-mcp":
                reason = L("工具缓存可能包含浏览器配置、会话与登录信息；不能批量删除",
                           "Tool cache may contain browser profiles, sessions and sign-in state; no bulk deletion")
            case let value where value.hasPrefix("Library/Application Support/Codex/"):
                reason = L("安装器更新暂存或服务版本；保留安装器管理状态，不能直接删除",
                           "Installer staging or runtime versions; retain installer-managed state, no direct deletion")
            case ".ivy2/cache", ".nuget/packages":
                reason = L("开发依赖仓库可能被现有项目或离线构建使用；由包管理器清理",
                           "Dependency store may be in use by projects or offline builds; use the package manager")
            case "Conductor/workspaces", "Conductor/archived-contexts":
                reason = L("包含工作区或历史上下文；可能是用户成果，不作为垃圾删除",
                           "Workspaces or archived context may contain user work; not junk")
            default:
                reason = L("有效虚拟机、模拟器或已安装开发环境可能仍被引用；由所属工具管理",
                           "VMs, simulators or installed development environments may still be referenced; owner-managed")
            }
            add(home + "/" + path, name, reason, category)
        }
        for (path, name) in [
            (".cache/opencode", "OpenCode"), (".cache/prisma", "Prisma"),
            (".expo/android-apk-cache", "Expo Android APK"),
            (".expo/ios-simulator-app-cache", "Expo iOS Simulator app"),
            (".expo/schema-cache", "Expo schema"), (".expo/versions-cache", "Expo versions")
        ] {
            add(home + "/" + path, name + " · " + L("缓存占用", "Cache allocation"), payload,
                name == "OpenCode" ? .aiToolCaches : .developerCaches, threshold: 128 * 1024)
        }
        // Pending uploads belong to the crash reporter's queue, not old logs.
        // Never remove the queue or its payloads as ordinary cache garbage.
        add(home + "/Library/Application Support/Codex/Crashpad/pending",
            "Codex · " + L("待处理崩溃转储", "Pending crash reports"),
            L("崩溃报告仍在待处理队列；不是已归档日志，保留等待应用处理",
              "Crash reports are still in the pending queue, not archived logs; retained for the app to process"), .aiToolCaches)

        // Real Codex daemon installer root. The active symlink and
        // auto-update marker must agree on known physical release names.
        // Only genuinely unreferenced version rows are shown; never delete
        // installed runtime or installer state, even when no owner is running.
        for retired in retiredCodexDaemonReleases(home: home) {
            add(retired, "Codex daemon · " + URL(fileURLWithPath: retired).lastPathComponent,
                L("当前与待更新版本之外的版本；原安装器管理，不能在这里删除", "Not current or pending-update release; owner-managed, no deletion"), .aiToolCaches)
        }
        // Sparkle / update payloads are not ordinary app caches.
        add(home + "/Library/Caches/com.openai.codex/org.sparkle-project.Sparkle/Installation",
            "Codex · Sparkle", payload, .aiToolCaches)

        for group in childDirs(home + "/Library/Group Containers", home: home)
            where group.lowercased().hasSuffix("dev.orbstack") {
            add(group + "/data", "OrbStack VM", payload)
        }
        for path in ["/Library/Developer/CoreSimulator/Images", "/Library/Developer/CoreSimulator/Volumes",
                     "/Library/Developer/CoreSimulator/Profiles/Runtimes"] {
            add(path, "CoreSimulator · " + URL(fileURLWithPath: path).lastPathComponent, payload)
        }
        // Exact system-side diagnostic/cache roots, bounded metadata-only
        // inventory. No sudo and no general /tmp or private/var/folders sweep.
        let oldNote = L("仅显示满足后缀和保留期的旧文件占用；不提升权限，不删除", "Allocation of old files matching suffix and retention only; no privilege elevation or deletion")
        add("/Library/Logs/DiagnosticReports", L("系统旧诊断报告 (>7天)", "Old system diagnostic reports (>7d)"),
            oldNote, .systemLogs, threshold: 128 * 1024,
            oldFiles: .init(days: 7, suffixes: ["ips", "crash", "diag", "spin", "hang"], maxDepth: 3))
        add("/private/var/log", L("系统旧日志 (>7天)", "Old system logs (>7d)"), oldNote,
            .systemLogs, threshold: 128 * 1024, oldFiles: .init(days: 7, suffixes: ["log", "gz"], maxDepth: 4))
        add("/Library/Caches", L("系统旧临时缓存 (>7天)", "Old system temporary caches (>7d)"), oldNote,
            .systemLogs, threshold: 128 * 1024, oldFiles: .init(days: 7, suffixes: ["cache","tmp","log"], maxDepth: 5))
        // Only current user's trash on physical mounted local volumes; no
        // backup trees, other accounts or network mounts.
        if let volumes = try? FileManager.default.contentsOfDirectory(atPath: "/Volumes") {
            for name in volumes.prefix(32) {
                let volume = "/Volumes/" + name
                guard physical(volume) else { continue }
                var fs = Darwin.statfs()
                guard statfs(volume, &fs) == 0, (fs.f_flags & UInt32(MNT_LOCAL)) != 0 else { continue }
                let mount = withUnsafeBytes(of: &fs.f_mntonname) { bytes in
                    String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
                }
                guard mount == volume else { continue }
                add(volume + "/.Trashes/" + String(getuid()), L("外置卷废纸篓 · ", "External-volume Trash · ") + name,
                    L("仅当前用户在本地挂载卷的废纸篓占用；不能在这里删除", "Current user's local-volume Trash allocation only; no deletion"),
                    .trashAndInstallers, threshold: 128 * 1024)
            }
        }
        // Older JetBrains preferences/plugins can hold authored settings and
        // are never classified as garbage; group by IDE and retain newest.
        let jetBrains = home + "/Library/Application Support/JetBrains"
        var versions: [String: [(version: String, path: String)]] = [:]
        for path in childDirs(jetBrains, home: home) {
            let name = URL(fileURLWithPath: path).lastPathComponent
            guard let version = name.range(of: #"[0-9]{4}\.[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression),
                  version.lowerBound != name.startIndex else { continue }
            let product = String(name[..<version.lowerBound])
            versions[product, default: []].append((String(name[version]), path))
        }
        for (_, values) in versions where values.count > 1 {
            let sorted = values.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
            for old in sorted.dropFirst() {
                add(old.path, "JetBrains · " + URL(fileURLWithPath: old.path).lastPathComponent, payload, .developerCaches)
            }
        }
        if let names = try? FileManager.default.contentsOfDirectory(atPath: "/Applications") {
            for name in names.sorted().filter({ $0.hasPrefix("Install macOS") && $0.hasSuffix(".app") }).prefix(16) {
                add("/Applications/" + name, name, payload, .trashAndInstallers)
            }
        }
        return result
    }

    static func retiredCodexDaemonReleases(home: String) -> [String] {
        let installer = home + "/.codex/packages/app-server-daemon"
        let root = installer + "/releases"
        let link = installer + "/current"
        let marker = installer + "/auto-update-version"
        guard physical(root, inside: home), !FileManager.default.fileExists(atPath: installer + "/install.lock.d") else { return [] }
        func snapshot() -> Set<String>? {
            var st = stat()
            guard lstat(link, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK else { return nil }
            let active = URL(fileURLWithPath: link).resolvingSymlinksInPath().path
            guard URL(fileURLWithPath: active).deletingLastPathComponent().path == root, physical(active, inside: home) else { return nil }
            var keep: Set<String> = [URL(fileURLWithPath: active).lastPathComponent]
            if lstat(marker, &st) == 0 {
                guard (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= 512,
                      physical(marker, inside: home, directory: false),
                      let content = try? String(contentsOfFile: marker, encoding: .utf8) else { return nil }
                let name = content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+[-A-Za-z0-9._]*$"#, options: .regularExpression) != nil,
                      physical(root + "/" + name, inside: home) else { return nil }
                keep.insert(name)
            } else if errno != ENOENT { return nil }
            return keep
        }
        guard let keep = snapshot() else { return [] }
        let releases = childDirs(root, home: home).filter {
            URL(fileURLWithPath: $0).lastPathComponent.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+[-A-Za-z0-9._]*$"#, options: .regularExpression) != nil
        }
        // Unknown installer state or a changed pointer is never an expiry
        // proof. Even verified retired records are read-only, no DELETE.
        guard snapshot() == keep else { return [] }
        return releases.filter { !keep.contains(URL(fileURLWithPath: $0).lastPathComponent) }
    }

    static func verifiedRetiredVersions(root: String, activeLink: String?, home: String) -> [String] {
        // Absence/dangling link is not evidence of expiry. A bundled CLI or
        // unknown installer may use its latest version through another path.
        guard let activeLink, physical(root, inside: home) else { return [] }
        var linkStat = stat()
        guard lstat(activeLink, &linkStat) == 0, (linkStat.st_mode & S_IFMT) == S_IFLNK else { return [] }
        let active = URL(fileURLWithPath: activeLink).resolvingSymlinksInPath().path
        guard active.hasPrefix(root + "/") else { return [] }
        let relative = String(active.dropFirst(root.count + 1))
        guard let activeName = relative.split(separator: "/").first.map(String.init) else { return [] }
        guard FileManager.default.fileExists(atPath: active) else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        let versions = names.filter {
            $0.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil
                && physical(root + "/" + $0, inside: home, directory: false)
        }
        guard versions.contains(activeName), versions.count >= 2,
              let newest = versions.max(by: { $0.compare($1, options: .numeric) == .orderedAscending }) else { return [] }
        return versions.filter { $0 != activeName && $0 != newest }.map { root + "/" + $0 }.sorted()
    }

    static func claudeVersionsRoot(home: String) -> String { home + "/.local/share/claude/versions" }

    /// Only native Claude's flat, user-owned executable layout is supported.
    /// Unknown or bundled installers remain allocation-only; no directory tree,
    /// symlink, shared inode, active version or newest version is removable.
    static func retiredClaudeBinaryCanTrash(_ path: String, home: String, control: FileOperationCancellation,
                                            run: JunkCLICommandRunner.Run = JunkCLICommandRunner.run) -> Bool {
        let root = claudeVersionsRoot(home: home)
        let bin = home + "/.local/bin"
        let link = bin + "/claude"
        func identity(_ path: String) -> JunkFileIdentity? {
            guard physical(path, inside: home, directory: false) else { return nil }
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
                  st.st_uid == getuid(), st.st_nlink == 1, (st.st_mode & S_IXUSR) != 0 else { return nil }
            return .init(dev: Int64(st.st_dev), ino: UInt64(st.st_ino), isDirectory: false)
        }
        func activeTarget() -> String? {
            guard physical(bin, inside: home) else { return nil }
            let target = URL(fileURLWithPath: link).resolvingSymlinksInPath().path
            guard URL(fileURLWithPath: target).deletingLastPathComponent().path == root,
                  identity(target) != nil else { return nil }
            return target
        }
        guard !control.isCancelled,
              URL(fileURLWithPath: path).deletingLastPathComponent().path == root,
              let before = identity(path), let active = activeTarget(),
              verifiedRetiredVersions(root: root, activeLink: link, home: home).contains(path) else { return false }

        // Inspect the exact executable, rather than blocking every old release
        // simply because another Claude version is running. Warnings, denied
        // access, timeout and cancellation all fail closed.
        let result = run("/usr/sbin/lsof", ["-t", "--", path], [:], 5, control)
        guard result.exitCode == 1, result.output.isEmpty, !control.isCancelled,
              identity(path) == before, activeTarget() == active,
              verifiedRetiredVersions(root: root, activeLink: link, home: home).contains(path) else { return false }
        return true
    }

    static func retiredClaudeBinaries(home: String, control: FileOperationCancellation,
                                      run: JunkCLICommandRunner.Run = JunkCLICommandRunner.run) -> [Candidate] {
        let root = claudeVersionsRoot(home: home)
        let link = home + "/.local/bin/claude"
        return verifiedRetiredVersions(root: root, activeLink: link, home: home).compactMap { path in
            guard !control.isCancelled else { return nil }
            let canTrash = retiredClaudeBinaryCanTrash(path, home: home, control: control, run: run)
            guard !control.isCancelled else { return nil }
            return Candidate(path: path,
                name: "Claude CLI " + L("旧版本", "Old Version") + " " + URL(fileURLWithPath: path).lastPathComponent,
                detail: canTrash
                    ? L("已核验闲置的旧版可执行文件，保留当前及最新版本；手动勾选后移入废纸篓",
                        "Verified idle retired executable; current and newest versions retained. Manually select to move to Trash")
                    : L("旧版本仍被占用或无法确认安全状态；只显示占用，退出相关进程后重新扫描",
                        "Retired release is in use or cannot be verified; allocation only. Quit related processes and rescan"),
                category: .aiToolCaches, owners: [], occupancyOnly: !canTrash, minimumBytes: 1024 * 1024)
        }
    }

    /// Parse simctl's authoritative availability rather than inferring it
    /// from device age or an absent path. Runtime records remain read-only.
    static func unavailableSimulators(json: String) -> Set<String>? {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let groups = object["devices"] as? [String: [[String: Any]]] else { return nil }
        var unavailable = Set<String>()
        for devices in groups.values {
            for device in devices {
                guard let udid = device["udid"] as? String, UUID(uuidString: udid) != nil,
                      let available = device["isAvailable"] as? Bool else { return nil }
                if !available && (device["state"] as? String) == "Shutdown" { unavailable.insert(udid.lowercased()) }
            }
        }
        return unavailable
    }
}

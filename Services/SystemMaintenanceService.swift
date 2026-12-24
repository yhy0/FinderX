import AppKit
import Darwin
import Foundation

// MARK: - System Maintenance & Admin Cleanup Tasks (Mole Optimize & System Parity)

enum MaintenanceTaskGroup: String, CaseIterable, Sendable {
    case userMaintenance
    case systemAdminCleanup
    case readOnlyAudit

    var title: String {
        switch self {
        case .userMaintenance: return L("用户态维护（无需密码）", "User Maintenance (No Password)")
        case .systemAdminCleanup: return L("系统级清理与维护（需管理员密码）", "System Cleanup & Maintenance (Admin)")
        case .readOnlyAudit: return L("只读诊断与审计", "Read-Only Diagnostics & Audits")
        }
    }
}

enum MaintenanceTaskKind: String, CaseIterable, Identifiable, Sendable {
    // User-space (zero sudo)
    case refreshQuickLookCache
    case cleanOldSavedStates
    case lintAndRepairCorruptPlists
    case cleanQuarantineDatabase
    case vacuumAppDatabases
    case disableNetworkDSStore
    case cleanHomeDSStore

    // Admin-privileged (osascript with administrator privileges)
    case flushDNSCache
    case refreshIconAndFontCache
    case rebuildSpotlightIndex
    case cleanSystemCachesAndLogs
    case cleanTimeMachineFailedBackups
    case cleanOldMacOSInstallers

    // Read-only audits (zero sudo, never delete)
    case auditLocalAPFSSnapshots
    case auditBrokenLaunchDaemons
    case auditOrphanDevServers
    case auditLaunchAgents

    var id: String { rawValue }

    var group: MaintenanceTaskGroup {
        switch self {
        case .refreshQuickLookCache, .cleanOldSavedStates,
             .cleanQuarantineDatabase, .vacuumAppDatabases, .disableNetworkDSStore,
             .cleanHomeDSStore:
            return .userMaintenance
        case .flushDNSCache, .refreshIconAndFontCache, .rebuildSpotlightIndex,
             .cleanSystemCachesAndLogs, .cleanTimeMachineFailedBackups,
             .cleanOldMacOSInstallers:
            return .systemAdminCleanup
        case .auditLocalAPFSSnapshots, .auditBrokenLaunchDaemons,
             .auditOrphanDevServers, .auditLaunchAgents, .lintAndRepairCorruptPlists:
            return .readOnlyAudit
        }
    }

    var requiresAdmin: Bool {
        group == .systemAdminCleanup
    }

    /// True for any mutating or destructive task that should ask for user confirmation before running.
    var requiresConfirmation: Bool {
        switch self {
        case .auditLocalAPFSSnapshots, .auditBrokenLaunchDaemons,
             .auditOrphanDevServers, .auditLaunchAgents,
             .lintAndRepairCorruptPlists:
            return false
        default:
            return true
        }
    }

    var symbolName: String {
        switch self {
        case .refreshQuickLookCache: return "eye"
        case .cleanOldSavedStates: return "macwindow.on.rectangle"
        case .lintAndRepairCorruptPlists: return "doc.badge.gearshape"
        case .cleanQuarantineDatabase: return "shield.lefthalf.filled"
        case .vacuumAppDatabases: return "cylinder.split.1x2"
        case .disableNetworkDSStore: return "network"
        case .cleanHomeDSStore: return "doc.text.magnifyingglass"
        case .flushDNSCache: return "globe"
        case .refreshIconAndFontCache: return "sparkles.rectangle.stack"
        case .rebuildSpotlightIndex: return "magnifyingglass"
        case .cleanSystemCachesAndLogs: return "internaldrive"
        case .cleanTimeMachineFailedBackups: return "externaldrive.badge.timemachine"
        case .cleanOldMacOSInstallers: return "arrow.down.app"
        case .auditLocalAPFSSnapshots: return "clock.arrow.circlepath"
        case .auditBrokenLaunchDaemons: return "gearshape.2"
        case .auditOrphanDevServers: return "terminal"
        case .auditLaunchAgents: return "checklist"
        }
    }

    var title: String {
        switch self {
        case .refreshQuickLookCache: return L("刷新 QuickLook 缩略图缓存", "Refresh QuickLook Cache")
        case .cleanOldSavedStates: return L("清理 30 天+ 窗口恢复状态", "Clean 30d+ Saved App States")
        case .lintAndRepairCorruptPlists: return L("检查用户偏好设置 (plist)", "Audit User Preference Plists")
        case .cleanQuarantineDatabase: return L("清理下载隔离历史记录", "Clean Quarantine Events DB")
        case .vacuumAppDatabases: return L("压缩优化 Safari / Mail / Messages 数据库", "VACUUM Safari / Mail / Messages DBs")
        case .disableNetworkDSStore: return L("禁止网络共享盘生成 .DS_Store", "Disable .DS_Store on Network Drives")
        case .cleanHomeDSStore: return L("清理主目录 .DS_Store 元数据", "Clean Home .DS_Store Files")
        case .flushDNSCache: return L("刷新系统 DNS 缓存", "Flush System DNS Cache")
        case .refreshIconAndFontCache: return L("刷新系统图标与字体缓存", "Refresh System Icon & Font Cache")
        case .rebuildSpotlightIndex: return L("重建聚焦搜索 (Spotlight) 索引", "Rebuild Spotlight Index")
        case .cleanSystemCachesAndLogs: return L("清理系统级缓存与 7 天前日志", "Clean System Caches & 7d+ Logs")
        case .cleanTimeMachineFailedBackups: return L("清理 48 小时前时间机器失败备份", "Clean Failed Time Machine Backups (>48h)")
        case .cleanOldMacOSInstallers: return L("清理 14 天前旧版 macOS 安装器", "Clean Old macOS Installers (>14d)")
        case .auditLocalAPFSSnapshots: return L("查看 APFS 本地时间机器快照", "Inspect APFS Local Snapshots")
        case .auditBrokenLaunchDaemons: return L("审计失效系统服务 (LaunchDaemons)", "Audit Broken LaunchDaemons")
        case .auditOrphanDevServers: return L("检测孤儿开发服务器进程", "Audit Orphan Dev Servers")
        case .auditLaunchAgents: return L("审计用户启动项 (LaunchAgents)", "Audit User LaunchAgents")
        }
    }

    var subtitle: String {
        switch self {
        case .refreshQuickLookCache:
            return L("重置访达快速预览缩略图与生成器缓存，修复预览空白或错乱", "Resets QuickLook thumbnail & generator caches")
        case .cleanOldSavedStates:
            return L("将 ~/Library/Saved Application State 中超过 30 天未更新的窗口状态移入废纸篓", "Trashes Saved Application State folders untouched for >30 days")
        case .lintAndRepairCorruptPlists:
            return L("只读校验；仅双重确认损坏的非系统配置可逐项选择、复检并移入废纸篓（可恢复）", "Read-only audit; separately select, revalidate, and Trash confirmed corrupt non-Apple plists")
        case .cleanQuarantineDatabase:
            return L("永久清空系统下载历史隔离库（QuarantineEventsV2），释放记录并保护隐私", "Permanently clears LSQuarantineEvent history rows via sqlite3")
        case .vacuumAppDatabases:
            return L("对未运行且 ≤100MB、含空闲页并通过完整性校验的 Safari/Mail/Messages 数据库执行 VACUUM", "Runs integrity check & SQLite VACUUM on closed Safari/Mail/Messages DBs (<=100MB)")
        case .disableNetworkDSStore:
            return L("写入系统默认设置，防止访达在 SMB/NFS 网络盘中产生 .DS_Store", "Sets DSDontWriteNetworkStores=true for Finder")
        case .cleanHomeDSStore:
            return L("将主目录下可安全重建的 .DS_Store 移入废纸篓（跳过 Library 与云同步目录）", "Trashes .DS_Store files under Home (skips Library & cloud sync roots)")
        case .flushDNSCache:
            return L("清空 macOS DNS 解析缓存并重启 mDNSResponder（检测到活跃 VPN 时自动跳过）", "Flushes DNS cache & HUPs mDNSResponder (auto-skips if VPN is active)")
        case .refreshIconAndFontCache:
            return L("清理系统图标服务与字体缓存，修复应用图标错乱或字体显示异常", "Clears system IconServices store & font cache")
        case .rebuildSpotlightIndex:
            return L("触发系统卷 Spotlight 重建索引，修复搜索无结果或索引损坏", "Triggers mdutil -E / to rebuild Spotlight index")
        case .cleanSystemCachesAndLogs:
            return L("清理 /Library/Caches 7 天前旧缓存、系统崩溃报告、/private/var/log 旧日志与旧 adobegc.log", "Cleans >7d /Library/Caches, DiagnosticReports, /private/var/log & adobegc.log")
        case .cleanTimeMachineFailedBackups:
            return L("仅在时间机器未运行且本地外置卷上的 .inProgress 超过 48 小时时清理，避免误删进行中备份", "Only removes local >48h .inProgress bundles when Time Machine is idle")
        case .cleanOldMacOSInstallers:
            return L("清理 /Applications 下超过 14 天、Apple 签名且非当前系统大版本的 Install macOS*.app", "Removes Apple-signed >14d Install macOS*.app not matching current macOS version")
        case .auditLocalAPFSSnapshots:
            return L("只读列出系统卷上的本地 Time Machine 快照（不删除恢复点，保护备份连续性）", "Read-only list of local Time Machine APFS snapshots (never deletes recovery points)")
        case .auditBrokenLaunchDaemons:
            return L("只读审计 /Library/LaunchDaemons 中可执行文件已丢失的第三方服务（跳过外置卷路径，不自动删除）", "Read-only audit of broken /Library/LaunchDaemons plists (skips /Volumes, never auto-deletes)")
        case .auditOrphanDevServers:
            return L("只读检测父进程已退出但仍在运行的 node/vite/next/python 开发服务", "Read-only check for orphaned dev server processes (PPID=1)")
        case .auditLaunchAgents:
            return L("只读统计 ~/Library/LaunchAgents 数量并标出失效的可执行路径", "Read-only audit of user LaunchAgents and broken binary paths")
        }
    }
}

struct MaintenanceProcessResult: Sendable {
    enum Completion: Sendable, Equatable { case exited, timedOut, launchFailed, signalled }
    let exitCode: Int32
    let output: String
    let completion: Completion
    var succeeded: Bool { completion == .exited && exitCode == 0 }
}

/// Includes content-change metadata, not merely the path/inode. A replaced or edited
/// preference must be audited again before it can become a repair candidate.
struct MaintenanceFileStamp: Equatable, Sendable {
    let device: Int64, inode: UInt64, size: Int64
    let birthSeconds: Int, birthNanoseconds: Int
    let modificationSeconds: Int, modificationNanoseconds: Int
    let changeSeconds: Int, changeNanoseconds: Int
    let owner: UInt32, mode: UInt16

    init(_ st: stat) {
        device = Int64(st.st_dev); inode = UInt64(st.st_ino); size = Int64(st.st_size)
        birthSeconds = st.st_birthtimespec.tv_sec; birthNanoseconds = st.st_birthtimespec.tv_nsec
        modificationSeconds = st.st_mtimespec.tv_sec; modificationNanoseconds = st.st_mtimespec.tv_nsec
        changeSeconds = st.st_ctimespec.tv_sec; changeNanoseconds = st.st_ctimespec.tv_nsec
        owner = st.st_uid; mode = st.st_mode
    }
    func sameIdentity(as other: Self) -> Bool {
        device == other.device && inode == other.inode && birthSeconds == other.birthSeconds && birthNanoseconds == other.birthNanoseconds && owner == other.owner
    }
    // Rename legitimately changes ctime. All identity, birth, content and mode fields
    // must still match after taking possession inside the private staging directory.
    func matchesAfterRename(_ other: Self) -> Bool {
        sameIdentity(as: other) && size == other.size && modificationSeconds == other.modificationSeconds
            && modificationNanoseconds == other.modificationNanoseconds && mode == other.mode
    }
    static func read(_ url: URL, kind: mode_t) -> Self? {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == kind else { return nil }
        return Self(st)
    }
}

struct PlistRepairCandidate: Identifiable, Sendable {
    let url: URL
    let root: URL
    let rootStamp: MaintenanceFileStamp
    let stamp: MaintenanceFileStamp
    let reason: String
    var id: String { url.path }
}

struct MaintenanceTaskResult: Sendable {
    enum Outcome: Sendable, Equatable { case completed, partial, failed, skipped, audit }
    let task: MaintenanceTaskKind
    let success: Bool
    let message: String
    let outcome: Outcome
    let plistCandidates: [PlistRepairCandidate]

    init(task: MaintenanceTaskKind, success: Bool, message: String, outcome: Outcome? = nil,
         plistCandidates: [PlistRepairCandidate] = []) {
        self.task = task; self.success = success; self.message = message
        self.outcome = outcome ?? (success ? .completed : .failed)
        self.plistCandidates = plistCandidates
    }
}

enum SystemMaintenanceService {
    private static let queue = DispatchQueue(label: "com.FinderX.system-maintenance", qos: .userInitiated)

    static func run(
        task: MaintenanceTaskKind,
        completion: @escaping @MainActor (MaintenanceTaskResult) -> Void
    ) {
        let runningApps = JunkCleanupScanner.RunningAppSnapshot.capture()
        queue.async {
            let result = executeSync(task: task, runningApps: runningApps)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private static func executeSync(
        task: MaintenanceTaskKind,
        runningApps: JunkCleanupScanner.RunningAppSnapshot
    ) -> MaintenanceTaskResult {
        switch task {
        case .refreshQuickLookCache:
            let r1 = runProcess("/usr/bin/qlmanage", arguments: ["-r", "cache"])
            let r2 = runProcess("/usr/bin/qlmanage", arguments: ["-r"])
            let ok = (r1.succeeded && r2.succeeded)
            return MaintenanceTaskResult(
                task: task,
                success: ok,
                message: ok
                    ? L("QuickLook 缩略图与生成器缓存已刷新", "QuickLook thumbnail & generator caches refreshed")
                    : L("刷新未全部完成：\(r1.output) \(r2.output)", "Refresh incomplete: \(r1.output) \(r2.output)"),
                outcome: ok ? .completed : (r1.succeeded || r2.succeeded) ? .partial : .failed
            )

        case .cleanOldSavedStates:
            return cleanOldSavedStatesSync(runningApps: runningApps)

        case .lintAndRepairCorruptPlists:
            return auditPlists(in: preferencesRoot(), runner: { runProcess("/usr/bin/plutil", arguments: ["-lint", $0.path], timeoutSec: 5) })

        case .cleanQuarantineDatabase:
            return cleanQuarantineDBSync()

        case .vacuumAppDatabases:
            return vacuumAppDatabasesSync(runningApps: runningApps)

        case .disableNetworkDSStore:
            let r = runProcess("/usr/bin/defaults", arguments: ["write", "com.apple.desktopservices", "DSDontWriteNetworkStores", "-bool", "true"])
            return MaintenanceTaskResult(
                task: task,
                success: r.succeeded,
                message: r.succeeded
                    ? L("已开启禁止网络盘生成 .DS_Store（重新连接网络盘或重启访达后生效）", "Disabled .DS_Store creation on network volumes")
                    : L("设置失败：\(r.output)", "Failed: \(r.output)")
            )

        case .cleanHomeDSStore:
            return cleanHomeDSStoreSync()

        case .flushDNSCache:
            guard let vpnActive = isVPNActive() else {
                return .init(task: task, success: false, message: L("无法确认 VPN 状态，未刷新 DNS 缓存", "Couldn't establish VPN status; DNS cache not flushed"), outcome: .skipped)
            }
            if vpnActive {
                return MaintenanceTaskResult(
                    task: task,
                    success: true,
                    message: L("检测到活跃 VPN 连接，出于网络稳定性已自动跳过 DNS 缓存刷新", "Active VPN detected; skipped DNS cache flush for stability"), outcome: .skipped
                )
            }
            let cmd = "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder"
            let r = runAdminShell(cmd)
            return MaintenanceTaskResult(
                task: task,
                success: r.success,
                message: r.success
                    ? L("系统 DNS 缓存已刷新", "System DNS cache flushed")
                    : r.message
            )

        case .refreshIconAndFontCache:
            let cmd = """
            rc=0
            /bin/rm -rf /Library/Caches/com.apple.iconservices.store || rc=1
            if [ -x /usr/bin/atsutil ]; then /usr/bin/atsutil databases -remove || rc=1; fi
            if /usr/bin/pgrep -x iconservicesagent >/dev/null; then /usr/bin/killall -HUP iconservicesagent || rc=1; fi
            exit $rc
            """
            let r = runAdminShell(cmd)
            return MaintenanceTaskResult(
                task: task,
                success: r.success,
                message: r.success
                    ? L("系统图标与字体缓存已清理（注销或重启后完全生效）", "System icon & font caches cleared")
                    : r.message
            )

        case .rebuildSpotlightIndex:
            let cmd = "/usr/bin/mdutil -E /"
            let r = runAdminShell(cmd)
            return MaintenanceTaskResult(
                task: task,
                success: r.success,
                message: r.success
                    ? L("已触发系统卷 Spotlight 重建索引，后台将自动重新建立", "Spotlight index rebuild triggered for /")
                    : r.message
            )

        case .cleanSystemCachesAndLogs:
            let cmd = """
            rc=0
            if [ -d /Library/Caches ]; then find /Library/Caches -maxdepth 2 -type f \\( -name '*.cache' -o -name '*.log' \\) -mtime +7 -delete || rc=1; fi
            if [ -d /Library/Logs/DiagnosticReports ]; then find /Library/Logs/DiagnosticReports -type f -mtime +7 -delete || rc=1; fi
            if [ -d /private/var/log ]; then find /private/var/log -maxdepth 2 -type f -name '*.log*' -mtime +7 -delete || rc=1; fi
            if [ -f /Library/Logs/adobegc.log ]; then find /Library/Logs -maxdepth 1 -type f -name 'adobegc.log' -mtime +7 -delete || rc=1; fi
            exit $rc
            """
            let r = runAdminShell(cmd)
            return MaintenanceTaskResult(
                task: task,
                success: r.success,
                message: r.success
                    ? L("系统级 7 天前旧缓存、诊断报告与系统日志已清理", "System >7d caches, diagnostic reports & logs cleaned")
                    : r.message
            )

        case .cleanTimeMachineFailedBackups:
            return cleanTimeMachineFailedBackupsSync()

        case .cleanOldMacOSInstallers:
            return cleanOldMacOSInstallersSync(runningApps: runningApps)

        case .auditLocalAPFSSnapshots:
            return auditLocalAPFSSnapshotsSync()

        case .auditBrokenLaunchDaemons:
            return auditBrokenLaunchDaemonsSync()

        case .auditOrphanDevServers:
            return auditOrphanDevServersSync()

        case .auditLaunchAgents:
            return auditLaunchAgentsSync()
        }
    }

    // MARK: - Safety Guards (VPN, Network Volumes, Time Machine State)

    private static func isVPNActive() -> Bool? {
        let nc = runProcess("/usr/sbin/scutil", arguments: ["--nc", "list"], timeoutSec: 5)
        if nc.succeeded && nc.output.contains("(Connected)") {
            return true
        }
        let nwi = runProcess("/usr/sbin/scutil", arguments: ["--nwi"], timeoutSec: 5)
        if nwi.succeeded {
            let lower = nwi.output.lowercased()
            if lower.contains("utun") && (lower.contains("dns") || lower.contains("scoped")) {
                return true
            }
        }
        return nc.succeeded && nwi.succeeded ? false : nil
    }

    private static func isLocalVolumePath(_ path: String) -> Bool {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return false }
        return (fs.f_flags & UInt32(MNT_LOCAL)) != 0
    }

    private static func isTimeMachineRunning() -> Bool? {
        let status = runProcess("/usr/bin/tmutil", arguments: ["status"], timeoutSec: 5)
        if status.succeeded && status.output.contains("Running = 1") {
            return true
        }
        let ps = runProcess("/bin/ps", arguments: ["-axo", "comm="], timeoutSec: 5)
        if ps.succeeded {
            for line in ps.output.components(separatedBy: .newlines) {
                let name = (line.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).lastPathComponent
                if name == "backupd" { return true }
            }
        }
        return status.succeeded && status.output.contains("Running = 0") && ps.succeeded ? false : nil
    }

    // MARK: - User-Space Implementations

    private static func cleanOldSavedStatesSync(runningApps: JunkCleanupScanner.RunningAppSnapshot) -> MaintenanceTaskResult {
        let fm = FileManager()
        let home = fm.homeDirectoryForCurrentUser.path
        let root = "\(home)/Library/Saved Application State"
        let cutoffSec = Int(Date().timeIntervalSince1970) - 30 * 86400
        guard let children = try? fm.contentsOfDirectory(atPath: root) else {
            return MaintenanceTaskResult(task: .cleanOldSavedStates, success: false, message: L("无法读取窗口状态目录，未进行清理", "Couldn't read saved-state directory; nothing changed"))
        }
        var cleaned = 0
        var skipped = 0
        var failed = 0
        for name in children where name.hasSuffix(".savedState") && !name.hasPrefix("com.apple.") {
            let fullPath = "\(root)/\(name)"
            var st = stat()
            guard lstat(fullPath, &st) == 0 else { failed += 1; continue }
            guard (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            guard st.st_mtimespec.tv_sec < cutoffSec else { continue }
            let token = name.replacingOccurrences(of: ".savedState", with: "")
            if runningApps.matchingRunningAppDisplayName(forTokens: [token]) != nil {
                skipped += 1
                continue
            }
            let url = URL(fileURLWithPath: fullPath)
            guard MaintenanceFileStamp.read(url, kind: S_IFDIR) == MaintenanceFileStamp(st) else { skipped += 1; continue }
            do { try fm.trashItem(at: url, resultingItemURL: nil); cleaned += 1 }
            catch { failed += 1 }
        }
        return MaintenanceTaskResult(task: .cleanOldSavedStates, success: failed == 0,
            message: L("窗口状态：已移入废纸篓 \(cleaned)，跳过 \(skipped)，失败 \(failed)", "Saved states: moved \(cleaned) to Trash, skipped \(skipped), failed \(failed)"),
            outcome: failed > 0 ? (cleaned > 0 ? .partial : .failed) : cleaned > 0 ? .completed : .skipped)
    }

    // MARK: - Preference audit (no mutation until separately selected and confirmed)

    typealias PlistLintRunner = (URL) -> MaintenanceProcessResult
    typealias ConfirmedPlistTrash = (URL, MaintenanceFileStamp, Data) throws -> Void
    private static let maxPreferenceBytes = 16 * 1024 * 1024

    private static func preferencesRoot() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences", isDirectory: true).standardizedFileURL
    }
    private static func eligiblePreference(_ url: URL, root: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return url.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
            && name.hasSuffix(".plist") && !name.hasPrefix("com.apple.") && !name.hasPrefix(".")
    }

    /// Nonzero alone is NEVER evidence. Accept only a normal parser exit with a known
    /// syntax/format diagnostic. Permission, timeout, launch failure and ambiguous output
    /// remain inconclusive even if their exit status happens to be 1.
    static func hasExplicitPlistParseError(_ result: MaintenanceProcessResult, path: String? = nil) -> Bool {
        guard result.completion == .exited, result.exitCode == 1 else { return false }
        // plutil prefixes diagnostics with the filename; a diagnostic-looking filename
        // is not itself parser evidence.
        let text = (path.map { result.output.replacingOccurrences(of: $0, with: "<file>") } ?? result.output).lowercased()
        let blockers = ["permission denied", "operation not permitted", "access denied", "not authorized", "could not open", "cannot open", "couldn't open",
                        "could not read", "cannot read", "couldn't read", "no such file", "not a regular file", "timed out", "timeout", "resource temporarily unavailable", "i/o error", "input/output error", "sandbox", "usage:", "unknown option", "invalid option", "file does not exist"]
        guard !blockers.contains(where: { text.contains($0) }) else { return false }
        let syntax = ["unexpected character", "unexpected end", "unexpected token", "unexpected eof", "encountered unknown tag", "unknown tag", "malformed xml", "malformed plist", "malformed property list", "invalid xml", "xml parser error", "xml parse error", "missing semicolon", "missing close tag", "missing closing", "mismatched tag", "invalid character", "invalid binary plist", "binary plist is corrupt", "invalid plist structure", "invalid property list format", "empty property list", "no xml content found"]
        return syntax.contains(where: { text.contains($0) })
    }

    /// Read through a no-follow descriptor, bound memory and verify metadata before and
    /// after the parser sees the bytes. IO failure or a raced edit is inconclusive.
    private static func readStablePreference(_ url: URL, stamp: MaintenanceFileStamp) -> Data? {
        guard stamp.size >= 0, stamp.size <= Int64(maxPreferenceBytes), stamp.owner == getuid() else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, MaintenanceFileStamp(st) == stamp else { return nil }
        var bytes = Data()
        do {
            while bytes.count <= maxPreferenceBytes {
                guard let part = try handle.read(upToCount: min(65536, maxPreferenceBytes+1-bytes.count)), !part.isEmpty else { break }
                bytes.append(part)
            }
        } catch { return nil }
        guard bytes.count <= maxPreferenceBytes, Int64(bytes.count) == stamp.size,
              fstat(fd, &st) == 0, MaintenanceFileStamp(st) == stamp,
              MaintenanceFileStamp.read(url, kind: S_IFREG) == stamp else { return nil }
        return bytes
    }

    private static func independentlyRejected(_ bytes: Data) -> Bool {
        do { _ = try PropertyListSerialization.propertyList(from: bytes, options: [], format: nil); return false }
        catch { return true }
    }

    /// Dependency-injected tool runner and root for deterministic tests. This API does
    /// not accept a mutation closure: a read-only audit cannot remove any preferences.
    static func auditPlists(in inputRoot: URL, runner: PlistLintRunner) -> MaintenanceTaskResult {
        let root = inputRoot.standardizedFileURL
        guard let rootStamp = MaintenanceFileStamp.read(root, kind: S_IFDIR),
              let paths = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return .init(task: .lintAndRepairCorruptPlists, success: false,
                         message: L("无法读取 Preferences 目录，未检查或修改任何文件", "Couldn't read Preferences; no files checked or changed"))
        }
        var valid = 0, unknown = 0
        var unknownNames: [String] = []
        var candidates: [PlistRepairCandidate] = []
        func inconclusive(_ url: URL) {
            unknown += 1
            if unknownNames.count < 12 { unknownNames.append(url.lastPathComponent) }
        }
        for url in paths.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where eligiblePreference(url, root: root) {
            guard let liveRoot = MaintenanceFileStamp.read(root, kind: S_IFDIR), rootStamp.sameIdentity(as: liveRoot),
                  let stamp = MaintenanceFileStamp.read(url, kind: S_IFREG),
                  let bytes = readStablePreference(url, stamp: stamp) else { inconclusive(url); continue }
            let lint = runner(url)
            guard MaintenanceFileStamp.read(url, kind: S_IFREG) == stamp,
                  let afterRoot = MaintenanceFileStamp.read(root, kind: S_IFDIR), rootStamp.sameIdentity(as: afterRoot) else { inconclusive(url); continue }
            let rejected = independentlyRejected(bytes)
            if lint.succeeded && !rejected { valid += 1 }
            else if hasExplicitPlistParseError(lint, path: url.path) && rejected {
                candidates.append(.init(url: url, root: root, rootStamp: rootStamp, stamp: stamp,
                                        reason: L("plutil 与系统 plist 解析器均拒绝该文件", "Both plutil and the system property-list parser rejected this file")))
            } else { inconclusive(url) }
        }
        let summary = L("只读检查：有效 \(valid)，明确损坏候选 \(candidates.count)，无法确认 \(unknown)。未修改任何文件。",
                        "Read-only audit: \(valid) valid, \(candidates.count) confirmed corrupt candidate(s), \(unknown) inconclusive. No files changed.")
        let extra = unknownNames.isEmpty ? "" : "\n" + L("无法确认（不会移除）：", "Inconclusive (never removed): ") + unknownNames.joined(separator: ", ")
        return .init(task: .lintAndRepairCorruptPlists, success: unknown == 0,
                     message: summary + extra, outcome: unknown == 0 ? .audit : .partial, plistCandidates: candidates)
    }

    /// A second, explicit intent is required. Callers must supply selected candidates
    /// from a prior audit, never a string path or an unverified nonzero process result.
    static func repairConfirmedPlists(
        _ approved: [PlistRepairCandidate], in inputRoot: URL, runner: PlistLintRunner,
        isRunningApp: (URL) -> Bool = { _ in false }, trash: ConfirmedPlistTrash,
        explicitlyConfirmed: Bool
    ) -> MaintenanceTaskResult {
        guard explicitlyConfirmed, !approved.isEmpty else {
            return .init(task: .lintAndRepairCorruptPlists, success: true, message: L("未确认任何项目，未修改文件", "No items confirmed; no files changed"), outcome: .skipped)
        }
        let root = inputRoot.standardizedFileURL
        var moved = 0
        var refused: [String] = [], failures: [String] = []
        var seen = Set<String>()
        for item in approved where seen.insert(item.id).inserted {
            guard item.root.path == root.path, eligiblePreference(item.url, root: root),
                  let liveRoot = MaintenanceFileStamp.read(root, kind: S_IFDIR), item.rootStamp.sameIdentity(as: liveRoot),
                  MaintenanceFileStamp.read(item.url, kind: S_IFREG) == item.stamp,
                  !isRunningApp(item.url), let bytes = readStablePreference(item.url, stamp: item.stamp), independentlyRejected(bytes),
                  hasExplicitPlistParseError(runner(item.url), path: item.url.path),
                  MaintenanceFileStamp.read(item.url, kind: S_IFREG) == item.stamp,
                  let afterRoot = MaintenanceFileStamp.read(root, kind: S_IFDIR), item.rootStamp.sameIdentity(as: afterRoot),
                  !isRunningApp(item.url) else { refused.append(item.url.lastPathComponent); continue }
            do { try trash(item.url, item.stamp, bytes); moved += 1 }
            catch { failures.append("\(item.url.lastPathComponent): \(error.localizedDescription)") }
        }
        let summary = L("已将 \(moved) 个选定且复检通过的偏好文件移入废纸篓（可恢复）。跳过 \(refused.count)，失败 \(failures.count)。",
                        "Moved \(moved) selected revalidated preference file(s) to Trash (recoverable). Skipped \(refused.count), failed \(failures.count).")
        let details = (refused.isEmpty ? "" : "\n" + L("文件变化、运行中或复检未通过：", "Changed, running or revalidation failed: ") + refused.prefix(12).joined(separator: ", "))
            + (failures.isEmpty ? "" : "\n" + L("无法移入废纸篓：", "Couldn't move to Trash: ") + failures.prefix(12).joined(separator: ", "))
        let complete = refused.isEmpty && failures.isEmpty
        return .init(task: .lintAndRepairCorruptPlists, success: complete, message: summary + details,
                     outcome: complete ? .completed : moved > 0 ? .partial : .failed)
    }

    /// Take possession with an exclusive same-volume rename into a private sibling. Verify
    /// the actual moved inode and content metadata before publication. If publication
    /// fails, restore exclusively; an unexpected replacement is never overwritten.
    /// The injected publisher can be tested using a temporary directory, never real Trash.
    static func stageConfirmedPreference(_ url: URL, stamp: MaintenanceFileStamp, expectedBytes: Data? = nil, publish: (URL) throws -> Void) throws {
        let parent = url.deletingLastPathComponent()
        let stage = parent.appendingPathComponent(".finderx-plist-review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { _ = rmdir(stage.path) } // Only remove an empty directory; never recursively delete recovery data.
        guard let stageStamp = MaintenanceFileStamp.read(stage, kind: S_IFDIR), stageStamp.device == stamp.device,
              stageStamp.owner == getuid(), (stageStamp.mode & 0o077) == 0 else {
            throw NSError(domain: "FinderX.PreferenceRepair", code: 1, userInfo: [NSLocalizedDescriptionKey: L("无法创建安全的同卷暂存区", "Couldn't create private same-volume staging area")])
        }
        let moving = stage.appendingPathComponent(url.lastPathComponent)
        try renameExclusive(url, to: moving)
        func restoreOrReport(_ error: Error) throws -> Never {
            do { try renameExclusive(moving, to: url) }
            catch {
                throw NSError(domain: "FinderX.PreferenceRepair", code: 2, userInfo: [NSLocalizedDescriptionKey:
                    L("未确认操作完成，无法原位恢复；请检查废纸篓或手动恢复暂存文件：\(moving.path)", "Operation unconfirmed and original path couldn't be restored; check Trash or recover staged file: \(moving.path)")])
            }
            throw error
        }
        guard let movedStamp = MaintenanceFileStamp.read(moving, kind: S_IFREG), stamp.matchesAfterRename(movedStamp) else {
            try restoreOrReport(NSError(domain: "FinderX.PreferenceRepair", code: 3, userInfo: [NSLocalizedDescriptionKey: L("文件在最终移动时发生变化，已恢复原位", "File changed during the final move; restored in place")]))
        }
        if let expectedBytes, readStablePreference(moving, stamp: movedStamp) != expectedBytes {
            try restoreOrReport(NSError(domain: "FinderX.PreferenceRepair", code: 6, userInfo: [NSLocalizedDescriptionKey: L("暂存文件内容与复检不一致，已恢复原位", "Staged bytes differ from revalidation; restored in place")]))
        }
        do { try publish(moving) }
        catch { try restoreOrReport(error) }
        // A publisher that leaves the source in place cannot be counted as success.
        var existing = stat()
        if lstat(moving.path, &existing) == 0 {
            try restoreOrReport(NSError(domain: "FinderX.PreferenceRepair", code: 4, userInfo: [NSLocalizedDescriptionKey: L("无法确认文件已移入废纸篓", "Couldn't verify the file left staging")]))
        }
        guard errno == ENOENT else {
            throw NSError(domain: "FinderX.PreferenceRepair", code: 5, userInfo: [NSLocalizedDescriptionKey: L("无法确认暂存文件状态，请检查废纸篓与暂存区", "Couldn't verify staging state; check Trash and staging area")])
        }
    }

    static func repairSelectedPreferences(
        _ confirmed: [PlistRepairCandidate], explicitlyConfirmed: Bool,
        completion: @escaping @MainActor (MaintenanceTaskResult) -> Void
    ) {
        queue.async {
            let result = repairConfirmedPlists(confirmed, in: preferencesRoot(), runner: { runProcess("/usr/bin/plutil", arguments: ["-lint", $0.path], timeoutSec: 5) },
                isRunningApp: { url in
                    let token = url.deletingPathExtension().lastPathComponent
                    return JunkCleanupScanner.RunningAppSnapshot.capture().matchingRunningAppDisplayName(forTokens: [token]) != nil
                }, trash: { url, stamp, bytes in
                    try stageConfirmedPreference(url, stamp: stamp, expectedBytes: bytes) { staged in
                        var resulting: NSURL?
                        try FileManager.default.trashItem(at: staged, resultingItemURL: &resulting)
                    }
                }, explicitlyConfirmed: explicitlyConfirmed)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func cleanQuarantineDBSync() -> MaintenanceTaskResult {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dbPath = "\(home)/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2"
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return MaintenanceTaskResult(task: .cleanQuarantineDatabase, success: true, message: L("未发现隔离记录数据库", "Quarantine database not found"))
        }
        let url = URL(fileURLWithPath: dbPath)
        guard MaintenanceFileStamp.read(url, kind: S_IFREG) != nil else {
            return .init(task: .cleanQuarantineDatabase, success: false, message: L("隔离库异常或不可读取，未修改", "Quarantine database invalid or unreadable; not changed"))
        }
        let deletion = runProcess("/usr/bin/sqlite3", arguments: ["-batch", "-bail", dbPath, "BEGIN IMMEDIATE; DELETE FROM LSQuarantineEvent; COMMIT;"])
        guard deletion.succeeded else {
            return .init(task: .cleanQuarantineDatabase, success: false, message: L("隔离历史清理未确认完成：\(deletion.output)", "Quarantine deletion not confirmed: \(deletion.output)"))
        }
        let vacuum = runProcess("/usr/bin/sqlite3", arguments: ["-batch", "-bail", dbPath, "VACUUM;"])
        return .init(task: .cleanQuarantineDatabase, success: vacuum.succeeded,
                     message: vacuum.succeeded ? L("下载隔离历史记录已清空并压缩", "Quarantine history cleared and vacuumed")
                         : L("历史记录已经清空，但压缩未完成：\(vacuum.output)", "History cleared, but VACUUM did not complete: \(vacuum.output)"),
                     outcome: vacuum.succeeded ? .completed : .partial)
    }

    private static func vacuumAppDatabasesSync(runningApps: JunkCleanupScanner.RunningAppSnapshot) -> MaintenanceTaskResult {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let maxDBBytes: Int64 = 100 * 1024 * 1024

        var targets: [(appLabel: String, guards: [String], dbPath: String)] = [
            ("Safari", ["com.apple.safari", "safari"], "\(home)/Library/Safari/History.db"),
            ("Messages", ["com.apple.mobilesms", "messages"], "\(home)/Library/Messages/chat.db")
        ]
        // Discover Mail Envelope Index under ~/Library/Mail/V*/MailData/Envelope Index
        let mailRoot = "\(home)/Library/Mail"
        if let mailVersions = try? fm.contentsOfDirectory(atPath: mailRoot) {
            for v in mailVersions.sorted().reversed() where v.hasPrefix("V") {
                let candidate = "\(mailRoot)/\(v)/MailData/Envelope Index"
                if fm.fileExists(atPath: candidate) {
                    targets.append(("Mail", ["com.apple.mail", "mail"], candidate))
                    break
                }
            }
        }

        var vacuumed: [String] = []
        var skipped: [String] = []
        var failed: [String] = []

        for t in targets {
            var st = stat()
            guard lstat(t.dbPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            if runningApps.matchingRunningAppDisplayName(forTokens: t.guards) != nil {
                skipped.append("\(t.appLabel)(\(L("运行中", "running")))")
                continue
            }
            if Int64(st.st_size) > maxDBBytes {
                skipped.append("\(t.appLabel)(\(L(">100MB 跳过", ">100MB")))")
                continue
            }
            // Check freelist_count first; skip if already compact
            let fl = runProcess("/usr/bin/sqlite3", arguments: ["-readonly", "-batch", "-bail", t.dbPath, "PRAGMA freelist_count;"], timeoutSec: 10)
            guard fl.succeeded else {
                failed.append("\(t.appLabel): \(fl.output)")
                continue
            }
            guard let freePages = Int(fl.output.trimmingCharacters(in: .whitespacesAndNewlines)), freePages >= 0 else {
                failed.append("\(t.appLabel): \(L("无法确认空闲页数", "unknown free page count"))")
                continue
            }
            if freePages == 0 {
                skipped.append("\(t.appLabel)(\(L("无需压缩", "already compact")))")
                continue
            }
            // Integrity quick_check before VACUUM
            let qc = runProcess("/usr/bin/sqlite3", arguments: ["-readonly", "-batch", "-bail", t.dbPath, "PRAGMA quick_check;"], timeoutSec: 15)
            guard qc.succeeded && qc.output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "ok" else {
                failed.append("\(t.appLabel): \(L("完整性校验未通过，已跳过", "integrity check failed"))")
                continue
            }
            guard MaintenanceFileStamp.read(URL(fileURLWithPath: t.dbPath), kind: S_IFREG) == MaintenanceFileStamp(st),
                  JunkCleanupScanner.RunningAppSnapshot.capture().matchingRunningAppDisplayName(forTokens: t.guards) == nil else {
                skipped.append("\(t.appLabel)(\(L("已变化或应用重新启动", "changed or app relaunched")))")
                continue
            }
            let r = runProcess("/usr/bin/sqlite3", arguments: ["-batch", "-bail", t.dbPath, "VACUUM;"], timeoutSec: 45)
            if r.succeeded {
                vacuumed.append(t.appLabel)
            } else {
                failed.append("\(t.appLabel): \(r.output)")
            }
        }

        var parts: [String] = []
        if !vacuumed.isEmpty {
            parts.append(L("已优化：\(vacuumed.joined(separator: "、"))", "Vacuumed: \(vacuumed.joined(separator: ", "))"))
        }
        if !skipped.isEmpty {
            parts.append(L("跳过：\(skipped.joined(separator: "、"))", "Skipped: \(skipped.joined(separator: ", "))"))
        }
        if !failed.isEmpty {
            parts.append(L("失败：\(failed.joined(separator: "; "))", "Failed: \(failed.joined(separator: "; "))"))
        }
        let msg = parts.isEmpty
            ? L("未发现可优化的本地数据库", "No eligible app databases found")
            : parts.joined(separator: " · ")
        return MaintenanceTaskResult(task: .vacuumAppDatabases, success: failed.isEmpty, message: msg,
                                     outcome: failed.isEmpty ? (vacuumed.isEmpty ? .skipped : .completed) : (vacuumed.isEmpty ? .failed : .partial))
    }

    private static func cleanHomeDSStoreSync() -> MaintenanceTaskResult {
        let fm = FileManager()
        let home = fm.homeDirectoryForCurrentUser.path
        var stack: [(path: String, depth: Int)] = [(home, 0)]
        var trashed = 0, failed = 0
        var rootStatus = stat()
        guard lstat(home, &rootStatus) == 0, (rootStatus.st_mode & S_IFMT) == S_IFDIR else {
            return .init(task: .cleanHomeDSStore, success: false, message: L("无法读取主目录，未清理", "Couldn't read Home; nothing changed"))
        }
        let maxDepth = 5
        while !stack.isEmpty {
            let (dir, depth) = stack.removeLast()
            var before = stat()
            guard lstat(dir, &before) == 0, (before.st_mode & S_IFMT) == S_IFDIR, before.st_dev == rootStatus.st_dev else { failed += 1; continue }
            guard let dirPtr = opendir(dir) else { failed += 1; continue }
            let fd = dirfd(dirPtr)
            var after = stat()
            guard fstat(fd, &after) == 0, MaintenanceFileStamp(before).sameIdentity(as: MaintenanceFileStamp(after)) else { closedir(dirPtr); failed += 1; continue }
            while let ent = readdir(dirPtr) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                let fullPath = "\(dir)/\(name)"
                var st = stat()
                guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { failed += 1; continue }
                guard st.st_dev == rootStatus.st_dev else { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }
                if name == ".DS_Store" && modeType == S_IFREG {
                    let url = URL(fileURLWithPath: fullPath)
                    guard MaintenanceFileStamp.read(url, kind: S_IFREG) == MaintenanceFileStamp(st) else { failed += 1; continue }
                    do { try fm.trashItem(at: url, resultingItemURL: nil); trashed += 1 }
                    catch { failed += 1 }
                } else if modeType == S_IFDIR && depth < maxDepth {
                    if name == "Library" || name == ".Trash" || name == ".git" || name.hasPrefix(".") { continue }
                    let lower = fullPath.lowercased()
                    if lower.contains("/dropbox") || lower.contains("/onedrive") || lower.contains("/icloud") || lower.contains("/google drive") { continue }
                    stack.append((fullPath, depth + 1))
                }
            }
            closedir(dirPtr)
        }
        return MaintenanceTaskResult(
            task: .cleanHomeDSStore,
            success: failed == 0,
            message: L(".DS_Store：已移入废纸篓 \(trashed)，无法读取或处理 \(failed)", ".DS_Store: moved \(trashed) to Trash; \(failed) unreadable or failed"),
            outcome: failed == 0 ? (trashed > 0 ? .completed : .skipped) : (trashed > 0 ? .partial : .failed)
        )
    }

    // MARK: - Admin-Privileged Implementations

    private static func cleanTimeMachineFailedBackupsSync() -> MaintenanceTaskResult {
        guard let timeMachineRunning = isTimeMachineRunning() else {
            return .init(task: .cleanTimeMachineFailedBackups, success: false, message: L("无法确认时间机器处于空闲状态，未清理备份", "Couldn't establish Time Machine is idle; backups not changed"), outcome: .skipped)
        }
        if timeMachineRunning {
            return MaintenanceTaskResult(
                task: .cleanTimeMachineFailedBackups,
                success: false,
                message: L("时间机器当前正在备份，为防止损坏进行中的备份已取消清理", "Time Machine is currently running; skipped for safety")
            )
        }
        let fm = FileManager.default
        guard let volumes = try? fm.contentsOfDirectory(atPath: "/Volumes") else {
            return MaintenanceTaskResult(task: .cleanTimeMachineFailedBackups, success: true, message: L("未挂载外置备份卷", "No external volumes mounted"))
        }
        // Mole MOLE_TM_BACKUP_SAFE_HOURS = 48
        let safeCutoffSec = Int(Date().timeIntervalSince1970) - 48 * 3600
        var failedPaths: [String] = []
        for vol in volumes {
            let volPath = "/Volumes/\(vol)"
            var volSt = stat()
            guard lstat(volPath, &volSt) == 0, (volSt.st_mode & S_IFMT) == S_IFDIR else { continue }
            guard isLocalVolumePath(volPath) else { continue }
            let backupRoot = "\(volPath)/Backups.backupdb"
            guard let hosts = try? fm.contentsOfDirectory(atPath: backupRoot) else { continue }
            for host in hosts {
                let hostDir = "\(backupRoot)/\(host)"
                guard let entries = try? fm.contentsOfDirectory(atPath: hostDir) else { continue }
                for entry in entries where entry.hasSuffix(".inProgress") || entry.hasSuffix(".inprogress") {
                    let fullPath = "\(hostDir)/\(entry)"
                    var st = stat()
                    guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else { continue }
                    guard st.st_mtimespec.tv_sec < safeCutoffSec else { continue }
                    failedPaths.append(fullPath)
                }
            }
        }
        guard !failedPaths.isEmpty else {
            return MaintenanceTaskResult(
                task: .cleanTimeMachineFailedBackups,
                success: true,
                message: L("未在本地外置卷中发现超过 48 小时的失败时间机器备份", "No >48h failed Time Machine backups found on local volumes")
            )
        }
        let escapedArgs = failedPaths.map { shellQuote($0) }.joined(separator: " ")
        let r = runAdminShell("rm -rf \(escapedArgs)")
        return MaintenanceTaskResult(
            task: .cleanTimeMachineFailedBackups,
            success: r.success,
            message: r.success
                ? L("已清理 \(failedPaths.count) 个超过 48 小时的失败时间机器备份", "Removed \(failedPaths.count) failed Time Machine backup(s) (>48h)")
                : r.message
        )
    }

    private static func cleanOldMacOSInstallersSync(runningApps: JunkCleanupScanner.RunningAppSnapshot) -> MaintenanceTaskResult {
        let fm = FileManager.default
        let appsDir = "/Applications"
        let cutoffSec = Int(Date().timeIntervalSince1970) - 14 * 86400
        let currentMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

        guard let apps = try? fm.contentsOfDirectory(atPath: appsDir) else {
            return MaintenanceTaskResult(task: .cleanOldMacOSInstallers, success: true, message: L("未发现旧版 macOS 安装器", "No old macOS installers found"))
        }

        var staleInstallers: [String] = []
        var skippedCurrent = 0
        for name in apps where name.hasPrefix("Install macOS") && name.hasSuffix(".app") {
            let fullPath = "\(appsDir)/\(name)"
            var st = stat()
            guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            guard st.st_mtimespec.tv_sec < cutoffSec else { continue }

            // Skip if currently running
            let stem = (name as NSString).deletingPathExtension
            if runningApps.matchingRunningAppDisplayName(forTokens: [stem, "installassistant"]) != nil {
                continue
            }

            // Verify Apple code signature
            let sig = runProcess("/usr/bin/codesign", arguments: ["--verify", "--strict", "-R=anchor apple", fullPath], timeoutSec: 30)
            guard sig.succeeded else {
                continue
            }

            // Exclude installers matching the currently running macOS major version (recovery safety)
            guard let installerMajor = readMacOSInstallerMajorVersion(at: fullPath) else { continue }
            if installerMajor == currentMajor {
                skippedCurrent += 1
                continue
            }
            staleInstallers.append(fullPath)
        }

        guard !staleInstallers.isEmpty else {
            let note = skippedCurrent > 0
                ? L("（已保留 \(skippedCurrent) 个与当前系统同版本的安装器以备恢复）", " (kept \(skippedCurrent) matching current macOS for recovery)")
                : ""
            return MaintenanceTaskResult(
                task: .cleanOldMacOSInstallers,
                success: true,
                message: L("未发现可清理的 14 天前旧版 macOS 安装器\(note)", "No removable >14d old macOS installers found\(note)")
            )
        }
        let escapedArgs = staleInstallers.map { shellQuote($0) }.joined(separator: " ")
        let r = runAdminShell("rm -rf \(escapedArgs)")
        return MaintenanceTaskResult(
            task: .cleanOldMacOSInstallers,
            success: r.success,
            message: r.success
                ? L("已清理 \(staleInstallers.count) 个旧版 macOS 安装器", "Removed \(staleInstallers.count) old macOS installer(s)")
                : r.message
        )
    }

    private static func readMacOSInstallerMajorVersion(at appPath: String) -> Int? {
        let infoPlist = "\(appPath)/Contents/Info.plist"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: infoPlist)),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        for key in ["DTPlatformVersion", "CFBundleShortVersionString"] {
            if let verStr = dict[key] as? String,
               let first = verStr.split(separator: ".").first,
               let major = Int(first), major >= 10 {
                return major
            }
        }
        return nil
    }

    // MARK: - Read-Only Audits

    private static func auditLocalAPFSSnapshotsSync() -> MaintenanceTaskResult {
        if JunkCleanupScanner.hasMountedNetworkVolume() {
            return MaintenanceTaskResult(
                task: .auditLocalAPFSSnapshots,
                success: true,
                message: L("检测到已挂载网络卷，已跳过 tmutil 查询以避免触发系统网络卷权限弹窗", "Network volume mounted; skipped tmutil to avoid TCC prompt")
            )
        }
        let res = runProcess("/usr/bin/tmutil", arguments: ["listlocalsnapshots", "/"], timeoutSec: 10)
        guard res.succeeded else {
            return MaintenanceTaskResult(task: .auditLocalAPFSSnapshots, success: false, message: L("无法查询本地快照：\(res.output)", "Couldn't list local snapshots: \(res.output)"))
        }
        let snapshots = res.output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("com.apple.TimeMachine.") }
        if snapshots.isEmpty {
            return MaintenanceTaskResult(
                task: .auditLocalAPFSSnapshots,
                success: true,
                message: L("当前系统卷没有本地 Time Machine 快照", "No local Time Machine APFS snapshots found on /")
            )
        }
        return MaintenanceTaskResult(
            task: .auditLocalAPFSSnapshots,
            success: true,
            message: L("共检测到 \(snapshots.count) 个本地 Time Machine 快照（仅展示，不自动删除以保护恢复点）：\n\(snapshots.prefix(8).joined(separator: "\n"))", "Found \(snapshots.count) local Time Machine snapshot(s) (read-only to preserve recovery points):\n\(snapshots.prefix(8).joined(separator: "\n"))")
        )
    }

    private static func auditBrokenLaunchDaemonsSync() -> MaintenanceTaskResult {
        let fm = FileManager.default
        let daemonsDir = "/Library/LaunchDaemons"
        guard let files = try? fm.contentsOfDirectory(atPath: daemonsDir) else {
            return MaintenanceTaskResult(task: .auditBrokenLaunchDaemons, success: true, message: L("无法读取 /Library/LaunchDaemons", "Couldn't read /Library/LaunchDaemons"))
        }
        var brokenPlists: [String] = []
        var totalThirdParty = 0
        for name in files where name.hasSuffix(".plist") && !name.hasPrefix("com.apple.") {
            let plistPath = "\(daemonsDir)/\(name)"
            var st = stat()
            guard lstat(plistPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            totalThirdParty += 1
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
                  let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            let binaryPath: String? = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.first
            guard let bin = binaryPath, bin.hasPrefix("/") else { continue }
            // Skip paths on external volumes (may simply be unmounted)
            if bin.hasPrefix("/Volumes/") { continue }
            if !fm.fileExists(atPath: bin) {
                brokenPlists.append("\(name) -> \(bin)")
            }
        }
        if brokenPlists.isEmpty {
            return MaintenanceTaskResult(
                task: .auditBrokenLaunchDaemons,
                success: true,
                message: L("共审计 \(totalThirdParty) 个第三方系统服务，全部可执行路径均存在", "Audited \(totalThirdParty) third-party LaunchDaemons — all binaries exist")
            )
        }
        return MaintenanceTaskResult(
            task: .auditBrokenLaunchDaemons,
            success: true,
            message: L("发现 \(brokenPlists.count) 个目标程序已丢失的 LaunchDaemons（只读报告，请核对后在“启动项”处理）：\n\(brokenPlists.prefix(8).joined(separator: "\n"))", "Found \(brokenPlists.count) broken LaunchDaemon(s) (read-only report):\n\(brokenPlists.prefix(8).joined(separator: "\n"))")
        )
    }

    private static func auditOrphanDevServersSync() -> MaintenanceTaskResult {
        let res = runProcess("/bin/ps", arguments: ["-axo", "pid=,ppid=,command="])
        guard res.succeeded else {
            return MaintenanceTaskResult(task: .auditOrphanDevServers, success: false, message: L("无法读取进程列表", "Couldn't inspect processes"))
        }
        let devKeywords = ["vite", "next-server", "webpack", "uvicorn", "gunicorn", "flask", "rails server", "ts-node", "nodemon"]
        var orphans: [String] = []
        for rawLine in res.output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = trimmed.split(maxSplits: 2, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 3, parts[1] == "1" else { continue }
            let pid = String(parts[0])
            let cmd = String(parts[2])
            let lower = cmd.lowercased()
            if devKeywords.contains(where: { lower.contains($0) }) {
                let shortCmd = cmd.count > 72 ? String(cmd.prefix(72)) + "…" : cmd
                orphans.append("PID \(pid): \(shortCmd)")
            }
        }
        if orphans.isEmpty {
            return MaintenanceTaskResult(
                task: .auditOrphanDevServers,
                success: true,
                message: L("未检测到孤儿开发服务器进程（系统很干净）", "No orphaned dev server processes detected")
            )
        }
        return MaintenanceTaskResult(
            task: .auditOrphanDevServers,
            success: true,
            message: L("检测到 \(orphans.count) 个疑似孤儿开发服务（只读报告）：\n\(orphans.prefix(6).joined(separator: "\n"))", "Detected \(orphans.count) orphan dev server(s):\n\(orphans.prefix(6).joined(separator: "\n"))")
        )
    }

    private static func auditLaunchAgentsSync() -> MaintenanceTaskResult {
        let fm = FileManager.default
        let dir = "\(fm.homeDirectoryForCurrentUser.path)/Library/LaunchAgents"
        guard let files = try? fm.contentsOfDirectory(atPath: dir) else {
            return MaintenanceTaskResult(task: .auditLaunchAgents, success: true, message: L("未发现用户级 LaunchAgents", "No user LaunchAgents found"))
        }
        let plists = files.filter { $0.hasSuffix(".plist") }
        var broken: [String] = []
        for name in plists {
            let fullPath = "\(dir)/\(name)"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: fullPath)),
                  let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            let bin = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.first
            if let bin, bin.hasPrefix("/"), !bin.hasPrefix("/Volumes/"), !fm.fileExists(atPath: bin) {
                broken.append(name)
            }
        }
        if broken.isEmpty {
            return MaintenanceTaskResult(
                task: .auditLaunchAgents,
                success: true,
                message: L("共检测到 \(plists.count) 个用户 LaunchAgents，全部可执行路径均正常", "Found \(plists.count) user LaunchAgents — all binaries exist")
            )
        }
        return MaintenanceTaskResult(
            task: .auditLaunchAgents,
            success: true,
            message: L("共 \(plists.count) 个用户 LaunchAgents，其中 \(broken.count) 个目标程序已丢失（可在“启动项”页签清理）：\n\(broken.prefix(6).joined(separator: "\n"))", "Found \(plists.count) LaunchAgents, \(broken.count) broken:\n\(broken.prefix(6).joined(separator: "\n"))")
        )
    }

    // MARK: - Process & AppleScript Helpers (Race-Free)

    private final class LockedDataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()
        func set(_ data: Data) {
            lock.lock()
            storage = data
            lock.unlock()
        }
        func get() -> Data {
            lock.lock()
            let copy = storage
            lock.unlock()
            return copy
        }
    }

    private static func runProcess(_ executable: String, arguments: [String], timeoutSec: Int? = 30) -> MaintenanceProcessResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            let box = LockedDataBox()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let d = pipe.fileHandleForReading.readDataToEndOfFile()
                box.set(d)
                proc.waitUntilExit()
                group.leave()
            }
            if let timeoutSec {
                if group.wait(timeout: .now() + .seconds(timeoutSec)) == .timedOut {
                    if proc.isRunning { proc.terminate() }
                    // Do not treat a timeout as a completed parser or successful mutation.
                    // Allow normal termination first; if a direct child ignores SIGTERM, stop it.
                    if group.wait(timeout: .now() + .seconds(1)) == .timedOut, proc.isRunning {
                        Darwin.kill(proc.processIdentifier, SIGKILL)
                    }
                    return .init(exitCode: -1, output: L("执行超时（可能存在已执行的部分步骤）", "Timed out; partial work may have occurred"), completion: .timedOut)
                }
            } else {
                group.wait()
            }
            let text = String(data: box.get(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .init(exitCode: proc.terminationStatus, output: text, completion: proc.terminationReason == .exit ? .exited : .signalled)
        } catch {
            return .init(exitCode: -1, output: error.localizedDescription, completion: .launchFailed)
        }
    }

    private static func runAdminShell(_ command: String) -> (success: Bool, message: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        // Do not impose an artificial kill timer while waiting for interactive password input.
        let r = runProcess("/usr/bin/osascript", arguments: ["-e", script], timeoutSec: nil)
        if r.succeeded {
            return (true, r.output)
        }
        if r.output.localizedCaseInsensitiveContains("User canceled") || r.output.contains("-128") {
            return (false, L("已取消管理员授权", "Administrator authorization cancelled"))
        }
        return (false, L("管理员命令未确认全部完成，部分步骤可能已执行。", "Admin command incomplete; some steps may already have run.") + (r.output.isEmpty ? "" : "\n" + r.output))
    }

    private static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

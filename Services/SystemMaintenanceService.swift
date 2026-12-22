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
        case .refreshQuickLookCache, .cleanOldSavedStates, .lintAndRepairCorruptPlists,
             .cleanQuarantineDatabase, .vacuumAppDatabases, .disableNetworkDSStore,
             .cleanHomeDSStore:
            return .userMaintenance
        case .flushDNSCache, .refreshIconAndFontCache, .rebuildSpotlightIndex,
             .cleanSystemCachesAndLogs, .cleanTimeMachineFailedBackups,
             .cleanOldMacOSInstallers:
            return .systemAdminCleanup
        case .auditLocalAPFSSnapshots, .auditBrokenLaunchDaemons,
             .auditOrphanDevServers, .auditLaunchAgents:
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
             .refreshQuickLookCache:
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
        case .lintAndRepairCorruptPlists: return L("检查并修复损坏的偏好设置 (plist)", "Check & Repair Corrupt Plists")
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
            return L("使用 plutil 校验 ~/Library/Preferences/*.plist，将损坏的非系统配置移入废纸篓", "Runs plutil -lint on user preferences and trashes corrupt non-Apple plists")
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

struct MaintenanceTaskResult: Sendable {
    let task: MaintenanceTaskKind
    let success: Bool
    let message: String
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
            let ok = (r1.exitCode == 0 && r2.exitCode == 0)
            return MaintenanceTaskResult(
                task: task,
                success: ok,
                message: ok
                    ? L("QuickLook 缩略图与生成器缓存已刷新", "QuickLook thumbnail & generator caches refreshed")
                    : L("刷新失败：\(r1.output) \(r2.output)", "Failed: \(r1.output) \(r2.output)")
            )

        case .cleanOldSavedStates:
            return cleanOldSavedStatesSync(runningApps: runningApps)

        case .lintAndRepairCorruptPlists:
            return lintAndRepairPlistsSync()

        case .cleanQuarantineDatabase:
            return cleanQuarantineDBSync()

        case .vacuumAppDatabases:
            return vacuumAppDatabasesSync(runningApps: runningApps)

        case .disableNetworkDSStore:
            let r = runProcess("/usr/bin/defaults", arguments: ["write", "com.apple.desktopservices", "DSDontWriteNetworkStores", "-bool", "true"])
            return MaintenanceTaskResult(
                task: task,
                success: r.exitCode == 0,
                message: r.exitCode == 0
                    ? L("已开启禁止网络盘生成 .DS_Store（重新连接网络盘或重启访达后生效）", "Disabled .DS_Store creation on network volumes")
                    : L("设置失败：\(r.output)", "Failed: \(r.output)")
            )

        case .cleanHomeDSStore:
            return cleanHomeDSStoreSync()

        case .flushDNSCache:
            if isVPNActive() {
                return MaintenanceTaskResult(
                    task: task,
                    success: true,
                    message: L("检测到活跃 VPN 连接，出于网络稳定性已自动跳过 DNS 缓存刷新", "Active VPN detected; skipped DNS cache flush for stability")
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
            rm -rf /Library/Caches/com.apple.iconservices.store
            [ -x /usr/bin/atsutil ] && /usr/bin/atsutil databases -remove || true
            /usr/bin/killall -HUP iconservicesagent 2>/dev/null || true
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
            [ -d /Library/Caches ] && find /Library/Caches -maxdepth 2 -type f \\( -name '*.cache' -o -name '*.log' \\) -mtime +7 -delete || rc=1
            [ -d /Library/Logs/DiagnosticReports ] && find /Library/Logs/DiagnosticReports -type f -mtime +7 -delete || rc=1
            [ -d /private/var/log ] && find /private/var/log -maxdepth 2 -type f -name '*.log*' -mtime +7 -delete || rc=1
            [ -f /Library/Logs/adobegc.log ] && find /Library/Logs -maxdepth 1 -type f -name 'adobegc.log' -mtime +7 -delete || true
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

    private static func isVPNActive() -> Bool {
        let nc = runProcess("/usr/sbin/scutil", arguments: ["--nc", "list"], timeoutSec: 5)
        if nc.exitCode == 0 && nc.output.contains("(Connected)") {
            return true
        }
        let nwi = runProcess("/usr/sbin/scutil", arguments: ["--nwi"], timeoutSec: 5)
        if nwi.exitCode == 0 {
            let lower = nwi.output.lowercased()
            if lower.contains("utun") && (lower.contains("dns") || lower.contains("scoped")) {
                return true
            }
        }
        return false
    }

    private static func isLocalVolumePath(_ path: String) -> Bool {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return false }
        return (fs.f_flags & UInt32(MNT_LOCAL)) != 0
    }

    private static func isTimeMachineRunning() -> Bool {
        let status = runProcess("/usr/bin/tmutil", arguments: ["status"], timeoutSec: 5)
        if status.exitCode == 0 && status.output.contains("Running = 1") {
            return true
        }
        let ps = runProcess("/bin/ps", arguments: ["-axo", "comm="], timeoutSec: 5)
        if ps.exitCode == 0 {
            for line in ps.output.components(separatedBy: .newlines) {
                let name = (line.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).lastPathComponent
                if name == "backupd" { return true }
            }
        }
        return false
    }

    // MARK: - User-Space Implementations

    private static func cleanOldSavedStatesSync(runningApps: JunkCleanupScanner.RunningAppSnapshot) -> MaintenanceTaskResult {
        let fm = FileManager()
        let home = fm.homeDirectoryForCurrentUser.path
        let root = "\(home)/Library/Saved Application State"
        let cutoffSec = Int(Date().timeIntervalSince1970) - 30 * 86400
        guard let children = try? fm.contentsOfDirectory(atPath: root) else {
            return MaintenanceTaskResult(task: .cleanOldSavedStates, success: true, message: L("未发现超过 30 天的窗口状态", "No 30d+ saved states found"))
        }
        var cleaned = 0
        var skipped = 0
        for name in children where name.hasSuffix(".savedState") && !name.hasPrefix("com.apple.") {
            let fullPath = "\(root)/\(name)"
            var st = stat()
            guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            guard st.st_mtimespec.tv_sec < cutoffSec else { continue }
            let token = name.replacingOccurrences(of: ".savedState", with: "")
            if runningApps.matchingRunningAppDisplayName(forTokens: [token]) != nil {
                skipped += 1
                continue
            }
            if (try? fm.trashItem(at: URL(fileURLWithPath: fullPath), resultingItemURL: nil)) != nil {
                cleaned += 1
            }
        }
        return MaintenanceTaskResult(
            task: .cleanOldSavedStates,
            success: true,
            message: cleaned == 0
                ? L("未发现需要清理的 30 天+ 窗口状态", "No 30d+ saved states needed cleanup")
                : L("已将 \(cleaned) 个超过 30 天的窗口状态移入废纸篓\(skipped > 0 ? "（跳过 \(skipped) 个运行中应用）" : "")", "Moved \(cleaned) stale saved state(s) to Trash")
        )
    }

    private static func lintAndRepairPlistsSync() -> MaintenanceTaskResult {
        let fm = FileManager()
        let home = fm.homeDirectoryForCurrentUser.path
        let prefsDir = "\(home)/Library/Preferences"
        guard let children = try? fm.contentsOfDirectory(atPath: prefsDir) else {
            return MaintenanceTaskResult(task: .lintAndRepairCorruptPlists, success: true, message: L("无法读取 Preferences 目录", "Couldn't read Preferences"))
        }
        var checked = 0
        var repaired = 0
        for name in children where name.hasSuffix(".plist") && !name.hasPrefix("com.apple.") && !name.hasPrefix(".") {
            let fullPath = "\(prefsDir)/\(name)"
            var st = stat()
            guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            checked += 1
            let res = runProcess("/usr/bin/plutil", arguments: ["-lint", fullPath], timeoutSec: 5)
            if res.exitCode != 0 {
                if (try? fm.trashItem(at: URL(fileURLWithPath: fullPath), resultingItemURL: nil)) != nil {
                    repaired += 1
                }
            }
        }
        return MaintenanceTaskResult(
            task: .lintAndRepairCorruptPlists,
            success: true,
            message: repaired == 0
                ? L("已检查 \(checked) 个用户偏好设置，全部完好无损", "Checked \(checked) user plists — all valid")
                : L("已检查 \(checked) 个偏好设置，将 \(repaired) 个损坏的 plist 移入废纸篓", "Checked \(checked) plists, moved \(repaired) corrupt file(s) to Trash")
        )
    }

    private static func cleanQuarantineDBSync() -> MaintenanceTaskResult {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dbPath = "\(home)/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2"
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return MaintenanceTaskResult(task: .cleanQuarantineDatabase, success: true, message: L("未发现隔离记录数据库", "Quarantine database not found"))
        }
        let r = runProcess("/usr/bin/sqlite3", arguments: [dbPath, "DELETE FROM LSQuarantineEvent; VACUUM;"])
        return MaintenanceTaskResult(
            task: .cleanQuarantineDatabase,
            success: r.exitCode == 0,
            message: r.exitCode == 0
                ? L("下载隔离历史记录已清空并压缩", "Quarantine history cleared and vacuumed")
                : L("清理失败：\(r.output)", "Failed: \(r.output)")
        )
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
            let fl = runProcess("/usr/bin/sqlite3", arguments: [t.dbPath, "PRAGMA freelist_count;"], timeoutSec: 10)
            guard fl.exitCode == 0 else {
                failed.append("\(t.appLabel): \(fl.output)")
                continue
            }
            if let freePages = Int(fl.output.trimmingCharacters(in: .whitespacesAndNewlines)), freePages == 0 {
                skipped.append("\(t.appLabel)(\(L("无需压缩", "already compact")))")
                continue
            }
            // Integrity quick_check before VACUUM
            let qc = runProcess("/usr/bin/sqlite3", arguments: [t.dbPath, "PRAGMA quick_check;"], timeoutSec: 15)
            guard qc.exitCode == 0 && qc.output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "ok" else {
                failed.append("\(t.appLabel): \(L("完整性校验未通过，已跳过", "integrity check failed"))")
                continue
            }
            let r = runProcess("/usr/bin/sqlite3", arguments: [t.dbPath, "VACUUM;"], timeoutSec: 45)
            if r.exitCode == 0 {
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
        return MaintenanceTaskResult(task: .vacuumAppDatabases, success: failed.isEmpty, message: msg)
    }

    private static func cleanHomeDSStoreSync() -> MaintenanceTaskResult {
        let fm = FileManager()
        let home = fm.homeDirectoryForCurrentUser.path
        var stack: [(path: String, depth: Int)] = [(home, 0)]
        var trashed = 0
        let maxDepth = 5
        while !stack.isEmpty {
            let (dir, depth) = stack.removeLast()
            guard let dirPtr = opendir(dir) else { continue }
            let fd = dirfd(dirPtr)
            while let ent = readdir(dirPtr) {
                let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                let fullPath = "\(dir)/\(name)"
                var st = stat()
                guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                let modeType = st.st_mode & S_IFMT
                if modeType == S_IFLNK { continue }
                if name == ".DS_Store" && modeType == S_IFREG {
                    if (try? fm.trashItem(at: URL(fileURLWithPath: fullPath), resultingItemURL: nil)) != nil {
                        trashed += 1
                    }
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
            success: true,
            message: trashed == 0
                ? L("未发现需要清理的 .DS_Store 文件", "No .DS_Store files found")
                : L("已将 \(trashed) 个 .DS_Store 元数据文件移入废纸篓", "Moved \(trashed) .DS_Store file(s) to Trash")
        )
    }

    // MARK: - Admin-Privileged Implementations

    private static func cleanTimeMachineFailedBackupsSync() -> MaintenanceTaskResult {
        if isTimeMachineRunning() {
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
            let sig = runProcess("/usr/bin/codesign", arguments: ["-dv", fullPath], timeoutSec: 10)
            guard sig.exitCode == 0 && sig.output.contains("Authority=Software Signing") && sig.output.contains("Apple") else {
                continue
            }

            // Exclude installers matching the currently running macOS major version (recovery safety)
            if let installerMajor = readMacOSInstallerMajorVersion(at: fullPath), installerMajor == currentMajor {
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
        guard res.exitCode == 0 else {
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
        guard res.exitCode == 0 else {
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

    private static func runProcess(_ executable: String, arguments: [String], timeoutSec: Int? = 30) -> (exitCode: Int32, output: String) {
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
                    proc.terminate()
                    return (-1, L("执行超时", "Timed out"))
                }
            } else {
                group.wait()
            }
            let text = String(data: box.get(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (proc.terminationStatus, text)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    private static func runAdminShell(_ command: String) -> (success: Bool, message: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        // Do not impose an artificial kill timer while waiting for interactive password input.
        let r = runProcess("/usr/bin/osascript", arguments: ["-e", script], timeoutSec: nil)
        if r.exitCode == 0 {
            return (true, r.output)
        }
        if r.output.localizedCaseInsensitiveContains("User canceled") || r.output.contains("-128") {
            return (false, L("已取消管理员授权", "Administrator authorization cancelled"))
        }
        return (false, r.output.isEmpty ? L("管理员命令执行失败", "Admin command failed") : r.output)
    }

    private static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

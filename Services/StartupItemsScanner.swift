import AppKit
import Darwin
import Foundation

// MARK: - 启动项数据模型

enum StartupItemScope: Int, CaseIterable, Sendable {
    case userAgent = 0
    case globalAgent = 1
    case systemDaemon = 2
    case appEmbedded = 3

    var title: String {
        switch self {
        case .userAgent: return L("用户代理", "User Agent")
        case .globalAgent: return L("全局代理", "Global Agent")
        case .systemDaemon: return L("系统守护", "System Daemon")
        case .appEmbedded: return L("应用内嵌", "App Embedded")
        }
    }

    var badgeColor: NSColor {
        switch self {
        case .userAgent: return .systemBlue
        case .globalAgent: return .systemTeal
        case .systemDaemon: return .systemPurple
        case .appEmbedded: return .systemIndigo
        }
    }
}

enum StartupItemState: Equatable, Sendable {
    case running(pid: Int32, memoryBytes: Int64?)
    case enabled(lastExitStatus: Int?)
    case disabled
    case broken

    var isEnabledOrRunning: Bool {
        switch self {
        case .running, .enabled: return true
        case .disabled, .broken: return false
        }
    }

    var isBroken: Bool {
        if case .broken = self { return true }
        return false
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var sortRank: Int {
        switch self {
        case .broken: return 0
        case .running: return 1
        case .enabled: return 2
        case .disabled: return 3
        }
    }

    var badgeText: String {
        switch self {
        case .running(let pid, let mem):
            if let mem, mem > 0 {
                return L("运行中 · \(FileItem.formattedSize(mem))", "Running · \(FileItem.formattedSize(mem))")
            }
            return "PID \(pid)"
        case .enabled(let code):
            if let code, code != 0 {
                return L("已启用 (退出 \(code))", "Enabled (Exit \(code))")
            }
            return L("已启用", "Enabled")
        case .disabled:
            return L("已停用", "Disabled")
        case .broken:
            return L("失效残留", "Broken")
        }
    }

    var badgeColor: NSColor {
        switch self {
        case .running: return .systemGreen
        case .enabled(let code):
            return (code != nil && code != 0) ? .systemOrange : .controlAccentColor
        case .disabled: return .secondaryLabelColor
        case .broken: return .systemRed
        }
    }
}

struct StartupItem: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let displayName: String
    let scope: StartupItemScope
    let itemURL: URL
    let hostAppURL: URL?
    let executablePath: String?
    let commandSummary: String
    let triggerSummary: String
    let modificationDate: Date?
    var state: StartupItemState

    var canDeleteFile: Bool {
        scope != .appEmbedded
    }

    var canToggleState: Bool {
        if state.isBroken { return false }
        return true
    }

    var requiresAdminForToggle: Bool {
        scope == .systemDaemon
    }

    var requiresAdminForTrash: Bool {
        !FileManager.default.isWritableFile(atPath: itemURL.deletingLastPathComponent().path)
    }
}

// MARK: - 启动项扫描与启停服务（纯按需执行，零后台常驻开销）

enum StartupItemsScanner {
    /// 并发扫描本机全部四类启动项并实时关联 launchctl 启用状态、运行 PID 及内存占用。
    static func scanAll() -> [StartupItem] {
        let uid = getuid()
        let userDisabled = queryDisabledMap(domain: "gui/\(uid)")
        let systemDisabled = queryDisabledMap(domain: "system")
        let userLaunchList = queryUserLaunchctlList()
        let liveProcesses = snapshotRunningProcesses()

        var results: [StartupItem] = []

        let home = FileManager.default.homeDirectoryForCurrentUser
        let appIndex = buildInstalledAppsIndex(home: home)

        // 1. 用户级 ~/Library/LaunchAgents
        let userAgentsDir = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        results.append(contentsOf: scanLaunchDirectory(
            userAgentsDir,
            scope: .userAgent,
            hostApp: nil,
            disabledMap: userDisabled,
            userLaunchList: userLaunchList,
            liveProcesses: liveProcesses,
            appIndex: appIndex
        ))

        // 2. 全局 /Library/LaunchAgents
        let globalAgentsDir = URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true)
        results.append(contentsOf: scanLaunchDirectory(
            globalAgentsDir,
            scope: .globalAgent,
            hostApp: nil,
            disabledMap: userDisabled,
            userLaunchList: userLaunchList,
            liveProcesses: liveProcesses,
            appIndex: appIndex
        ))

        // 3. 系统守护 /Library/LaunchDaemons
        let systemDaemonsDir = URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true)
        results.append(contentsOf: scanLaunchDirectory(
            systemDaemonsDir,
            scope: .systemDaemon,
            hostApp: nil,
            disabledMap: systemDisabled,
            userLaunchList: [:],
            liveProcesses: liveProcesses,
            appIndex: appIndex
        ))

        // 4. 应用内嵌现代启动服务与 LoginItems
        let appDirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
        ]
        for rootDir in appDirs {
            guard let appURLs = try? FileManager.default.contentsOfDirectory(
                at: rootDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for appURL in appURLs where appURL.pathExtension.lowercased() == "app" {
                let contentsLib = appURL.appendingPathComponent("Contents/Library", isDirectory: true)
                let embeddedAgents = contentsLib.appendingPathComponent("LaunchAgents", isDirectory: true)
                let embeddedDaemons = contentsLib.appendingPathComponent("LaunchDaemons", isDirectory: true)
                let embeddedLoginItems = contentsLib.appendingPathComponent("LoginItems", isDirectory: true)

                results.append(contentsOf: scanLaunchDirectory(
                    embeddedAgents,
                    scope: .appEmbedded,
                    hostApp: appURL,
                    disabledMap: userDisabled,
                    userLaunchList: userLaunchList,
                    liveProcesses: liveProcesses,
                    appIndex: appIndex
                ))
                results.append(contentsOf: scanLaunchDirectory(
                    embeddedDaemons,
                    scope: .appEmbedded,
                    hostApp: appURL,
                    disabledMap: systemDisabled,
                    userLaunchList: [:],
                    liveProcesses: liveProcesses,
                    appIndex: appIndex
                ))
                results.append(contentsOf: scanEmbeddedLoginItems(
                    embeddedLoginItems,
                    hostApp: appURL,
                    disabledMap: userDisabled,
                    userLaunchList: userLaunchList,
                    liveProcesses: liveProcesses
                ))
            }
        }

        // 默认排序：失效残留优先提示 -> 运行中 -> 已启用 -> 已停用，同状态按名称排序
        return results.sorted { a, b in
            if a.state.sortRank != b.state.sortRank {
                return a.state.sortRank < b.state.sortRank
            }
            let cmp = a.displayName.localizedStandardCompare(b.displayName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return a.label.localizedStandardCompare(b.label) == .orderedAscending
        }
    }

    // MARK: - 启用 / 停用控制

    static func setEnabled(_ item: StartupItem, enabled: Bool) throws {
        DebugLog.info("StartupItems", "Setting label=\(item.label) scope=\(item.scope) enabled=\(enabled)")
        let uid = getuid()
        if item.scope == .systemDaemon || (item.scope == .appEmbedded && item.itemURL.path.contains("/LaunchDaemons/")) {
            do {
                try toggleSystemDaemonWithAdmin(item: item, enabled: enabled)
            } catch {
                DebugLog.error("StartupItems", "Admin toggle failed label=\(item.label) err=\(error.localizedDescription)")
                throw error
            }
            return
        }

        let domain = "gui/\(uid)"
        let serviceTarget = "\(domain)/\(item.label)"

        if item.itemURL.pathExtension.lowercased() == "plist" && item.scope != .appEmbedded {
            if enabled {
                _ = runCommand("/bin/launchctl", arguments: ["enable", serviceTarget])
                let boot = runCommand("/bin/launchctl", arguments: ["bootstrap", domain, item.itemURL.path])
                // 若服务原本已加载（exit 37 / 5），尝试 kickstart 或视为成功
                if boot.exitCode != 0 && boot.exitCode != 37 {
                    _ = runCommand("/bin/launchctl", arguments: ["load", "-w", item.itemURL.path])
                }
            } else {
                _ = runCommand("/bin/launchctl", arguments: ["bootout", domain, item.itemURL.path])
                _ = runCommand("/bin/launchctl", arguments: ["bootout", serviceTarget])
                let dis = runCommand("/bin/launchctl", arguments: ["disable", serviceTarget])
                if dis.exitCode != 0 {
                    DebugLog.error("StartupItems", "launchctl disable failed label=\(item.label) code=\(dis.exitCode) stderr=\(dis.stderr)")
                    throw NSError(
                        domain: "FinderX.StartupItems",
                        code: Int(dis.exitCode),
                        userInfo: [NSLocalizedDescriptionKey: dis.stderr.isEmpty ? L("停用启动项失败", "Failed to disable startup item") : dis.stderr]
                    )
                }
            }
        } else {
            // 应用内嵌 SMAppService / LoginItem
            let action = enabled ? "enable" : "disable"
            let res = runCommand("/bin/launchctl", arguments: [action, serviceTarget])
            if !enabled {
                _ = runCommand("/bin/launchctl", arguments: ["kill", "SIGTERM", serviceTarget])
            }
            if res.exitCode != 0 {
                DebugLog.warn("StartupItems", "launchctl \(action) embedded item failed label=\(item.label) code=\(res.exitCode) stderr=\(res.stderr)")
                throw NSError(
                    domain: "FinderX.StartupItems",
                    code: Int(res.exitCode),
                    userInfo: [
                        NSLocalizedDescriptionKey: L(
                            "该项由现代系统服务托管，请在「系统设置 → 通用 → 登录项与扩展」中切换开关",
                            "Managed by macOS Login Items; toggle it in System Settings → General → Login Items"
                        ),
                    ]
                )
            }
        }
    }

    /// 安全移除启动项配置文件（先卸载运行中的服务，必要时请求管理员权限移入废纸篓）。
    static func moveItemsToTrash(_ items: [StartupItem]) throws -> Int {
        let deletable = items.filter(\.canDeleteFile)
        guard !deletable.isEmpty else { return 0 }

        let uid = getuid()
        var normalItems: [StartupItem] = []
        var adminItems: [StartupItem] = []

        for item in deletable {
            if item.requiresAdminForTrash {
                adminItems.append(item)
            } else {
                normalItems.append(item)
            }
        }

        var removedCount = 0

        for item in normalItems {
            _ = runCommand("/bin/launchctl", arguments: ["bootout", "gui/\(uid)", item.itemURL.path])
            try FileOperations.moveToTrash(urls: [item.itemURL])
            removedCount += 1
        }

        if !adminItems.isEmpty {
            try trashProtectedItemsWithAdmin(adminItems, uid: uid)
            removedCount += adminItems.count
        }

        DebugLog.info("StartupItems", "Moved \(removedCount) startup item(s) to Trash (normal=\(normalItems.count), admin=\(adminItems.count))")
        return removedCount
    }

    // MARK: - 内部扫描解析实现

    private struct LiveProcessSnapshot {
        let byPID: [Int32: Int64]
        let byExecutablePath: [String: (pid: Int32, memoryBytes: Int64)]
    }

    private struct InstalledAppEntry {
        let name: String
        let url: URL
        let bundleIDLower: String
    }

    private static func buildInstalledAppsIndex(home: URL) -> [InstalledAppEntry] {
        let dirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
        ]
        var entries: [InstalledAppEntry] = []
        for dir in dirs {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in urls where url.pathExtension.lowercased() == "app" {
                let infoURL = url.appendingPathComponent("Contents/Info.plist")
                let dict = (try? Data(contentsOf: infoURL))
                    .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
                let bid = (dict?["CFBundleIdentifier"] as? String)?.lowercased() ?? ""
                let name = (dict?["CFBundleDisplayName"] as? String)
                    ?? (dict?["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                entries.append(InstalledAppEntry(name: name, url: url, bundleIDLower: bid))
            }
        }
        return entries
    }

    private static func scanLaunchDirectory(
        _ directory: URL,
        scope: StartupItemScope,
        hostApp: URL?,
        disabledMap: [String: Bool],
        userLaunchList: [String: (pid: Int32?, exitStatus: Int?)],
        liveProcesses: LiveProcessSnapshot,
        appIndex: [InstalledAppEntry]
    ) -> [StartupItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [StartupItem] = []
        for url in urls where url.pathExtension.lowercased() == "plist" {
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
            else {
                // 若是断链符号链接（如卸载后源 plist 已不存在的软链），直接标记为失效残留！
                let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .contentModificationDateKey])
                if vals?.isSymbolicLink == true && !fm.fileExists(atPath: url.resolvingSymlinksInPath().path) {
                    let fallbackLabel = url.deletingPathExtension().lastPathComponent
                    items.append(StartupItem(
                        id: url.path,
                        label: fallbackLabel,
                        displayName: prettifyLabel(fallbackLabel),
                        scope: scope,
                        itemURL: url,
                        hostAppURL: hostApp,
                        executablePath: url.resolvingSymlinksInPath().path,
                        commandSummary: L("断链符号链接（目标配置文件已丢失）", "Broken symlink (target plist missing)"),
                        triggerSummary: L("失效链接", "Broken Symlink"),
                        modificationDate: vals?.contentModificationDate,
                        state: .broken
                    ))
                }
                continue
            }

            let label = (plist["Label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? url.deletingPathExtension().lastPathComponent
            let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate

            let (execPath, cmdSummary) = resolveProgram(from: plist, hostApp: hostApp)
            let resolvedHost = hostApp ?? inferHostApp(label: label, executablePath: execPath, appIndex: appIndex)
            let displayName = resolvedHost.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
                ?? prettifyLabel(label)
            let triggerSummary = summarizeTriggers(plist)

            // 判定是否失效残留：可执行文件路径明确但磁盘文件已不存在
            let isMissingBinary: Bool = {
                guard let execPath, !execPath.isEmpty, execPath.hasPrefix("/") else { return false }
                let shells: Set<String> = ["/bin/sh", "/bin/bash", "/bin/zsh", "/usr/bin/env", "/usr/bin/osascript"]
                if shells.contains(execPath) { return false }
                return !fm.fileExists(atPath: execPath)
            }()

            let plistDisabled = (plist["Disabled"] as? Bool) ?? false
            let overrideDisabled = disabledMap[label]
            let isEffectivelyDisabled = overrideDisabled ?? plistDisabled

            let state: StartupItemState
            if isMissingBinary {
                state = .broken
            } else if let listEntry = userLaunchList[label], let pid = listEntry.pid, pid > 0 {
                state = .running(pid: pid, memoryBytes: liveProcesses.byPID[pid])
            } else if let execPath, let matchedProc = liveProcesses.byExecutablePath[execPath] {
                state = .running(pid: matchedProc.pid, memoryBytes: matchedProc.memoryBytes)
            } else if isEffectivelyDisabled {
                state = .disabled
            } else {
                let exitStatus = userLaunchList[label]?.exitStatus
                state = .enabled(lastExitStatus: exitStatus)
            }

            items.append(StartupItem(
                id: url.path,
                label: label,
                displayName: displayName,
                scope: scope,
                itemURL: url,
                hostAppURL: resolvedHost,
                executablePath: execPath,
                commandSummary: cmdSummary,
                triggerSummary: triggerSummary,
                modificationDate: modDate,
                state: state
            ))
        }
        return items
    }

    private static func scanEmbeddedLoginItems(
        _ directory: URL,
        hostApp: URL,
        disabledMap: [String: Bool],
        userLaunchList: [String: (pid: Int32?, exitStatus: Int?)],
        liveProcesses: LiveProcessSnapshot
    ) -> [StartupItem] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let hostName = FileManager.default.displayName(atPath: hostApp.path).replacingOccurrences(of: ".app", with: "")
        var items: [StartupItem] = []

        for loginApp in urls where loginApp.pathExtension.lowercased() == "app" {
            let infoURL = loginApp.appendingPathComponent("Contents/Info.plist")
            let dict = (try? Data(contentsOf: infoURL))
                .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
            let bundleID = (dict?["CFBundleIdentifier"] as? String) ?? loginApp.deletingPathExtension().lastPathComponent
            let execName = (dict?["CFBundleExecutable"] as? String) ?? loginApp.deletingPathExtension().lastPathComponent
            let execURL = loginApp.appendingPathComponent("Contents/MacOS/\(execName)")
            let execPath = execURL.path
            let modDate = (try? loginApp.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate

            let state: StartupItemState
            if let entry = userLaunchList[bundleID], let pid = entry.pid, pid > 0 {
                state = .running(pid: pid, memoryBytes: liveProcesses.byPID[pid])
            } else if let matched = liveProcesses.byExecutablePath[execPath] {
                state = .running(pid: matched.pid, memoryBytes: matched.memoryBytes)
            } else if disabledMap[bundleID] == true {
                state = .disabled
            } else {
                state = .enabled(lastExitStatus: nil)
            }

            items.append(StartupItem(
                id: loginApp.path,
                label: bundleID,
                displayName: hostName,
                scope: .appEmbedded,
                itemURL: loginApp,
                hostAppURL: hostApp,
                executablePath: execPath,
                commandSummary: execPath,
                triggerSummary: L("登录助手 (LoginItem)", "Login Helper"),
                modificationDate: modDate,
                state: state
            ))
        }
        return items
    }

    private static func resolveProgram(from plist: [String: Any], hostApp: URL?) -> (executable: String?, summary: String) {
        if let bundleProg = plist["BundleProgram"] as? String, !bundleProg.isEmpty, let hostApp {
            let direct = hostApp.appendingPathComponent(bundleProg)
            let inContents = hostApp.appendingPathComponent("Contents").appendingPathComponent(bundleProg)
            let resolved = FileManager.default.fileExists(atPath: direct.path) ? direct.path : inContents.path
            let args = (plist["ProgramArguments"] as? [String])?.dropFirst().joined(separator: " ") ?? ""
            return (resolved, args.isEmpty ? resolved : "\(resolved) \(args)")
        }

        let args = plist["ProgramArguments"] as? [String] ?? []
        let explicitProgram = plist["Program"] as? String

        if let explicitProgram, !explicitProgram.isEmpty {
            let tail = args.dropFirst().joined(separator: " ")
            return (explicitProgram, tail.isEmpty ? explicitProgram : "\(explicitProgram) \(tail)")
        }

        if let first = args.first, !first.isEmpty {
            return (first, args.joined(separator: " "))
        }

        return (nil, "—")
    }

    private static func summarizeTriggers(_ plist: [String: Any]) -> String {
        var tags: [String] = []
        if (plist["RunAtLoad"] as? Bool) == true {
            tags.append(L("开机/登录自启", "RunAtLoad"))
        }
        if let keep = plist["KeepAlive"] {
            if let flag = keep as? Bool, flag {
                tags.append(L("常驻保活", "KeepAlive"))
            } else if let dict = keep as? [String: Any], !dict.isEmpty {
                tags.append(L("条件保活", "KeepAlive"))
            }
        }
        if plist["StartInterval"] != nil || plist["StartCalendarInterval"] != nil {
            tags.append(L("定时唤醒", "Scheduled"))
        }
        if plist["WatchPaths"] != nil || plist["QueueDirectories"] != nil {
            tags.append(L("路径触发", "WatchPaths"))
        }
        if tags.isEmpty {
            if plist["MachServices"] != nil || plist["Sockets"] != nil {
                tags.append(L("按需唤醒", "On-Demand"))
            } else {
                tags.append(L("后台服务", "Background"))
            }
        }
        return tags.joined(separator: " · ")
    }

    private static func inferHostApp(label: String, executablePath: String?, appIndex: [InstalledAppEntry]) -> URL? {
        if let executablePath, !executablePath.isEmpty {
            var url = URL(fileURLWithPath: executablePath)
            for _ in 0..<7 {
                if url.pathExtension.lowercased() == "app" && FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
                let parent = url.deletingLastPathComponent()
                if parent.path == url.path { break }
                url = parent
            }
        }
        let lowerLabel = label.lowercased()
        // 精确或前缀匹配已安装 App 的 Bundle ID
        if let matched = appIndex
            .filter({ !$0.bundleIDLower.isEmpty && (lowerLabel == $0.bundleIDLower || lowerLabel.hasPrefix($0.bundleIDLower + ".") || lowerLabel.hasPrefix($0.bundleIDLower + "-")) })
            .max(by: { $0.bundleIDLower.count < $1.bundleIDLower.count })
        {
            return matched.url
        }
        return nil
    }

    private static func prettifyLabel(_ label: String) -> String {
        let parts = label.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return label }
        let meaningful = parts.drop { ["com", "org", "io", "net", "dev", "cn", "me", "app", "homebrew", "mxcl"].contains($0.lowercased()) }
        if meaningful.isEmpty { return label }
        return meaningful.prefix(2).joined(separator: " · ")
    }

    // MARK: - launchctl 与原生进程批量状态查询

    private static func queryDisabledMap(domain: String) -> [String: Bool] {
        let out = runCommand("/bin/launchctl", arguments: ["print-disabled", domain]).stdout
        guard !out.isEmpty else { return [:] }
        var map: [String: Bool] = [:]
        for line in out.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\""), let arrowRange = trimmed.range(of: "\" => ") else { continue }
            let keyStart = trimmed.index(after: trimmed.startIndex)
            let key = String(trimmed[keyStart..<arrowRange.lowerBound])
            let val = trimmed[arrowRange.upperBound...].trimmingCharacters(in: .whitespaces)
            if val == "disabled" || val == "true" {
                map[key] = true
            } else if val == "enabled" || val == "false" {
                map[key] = false
            }
        }
        return map
    }

    private static func queryUserLaunchctlList() -> [String: (pid: Int32?, exitStatus: Int?)] {
        let out = runCommand("/bin/launchctl", arguments: ["list"]).stdout
        guard !out.isEmpty else { return [:] }
        var result: [String: (pid: Int32?, exitStatus: Int?)] = [:]
        for line in out.split(separator: "\n").dropFirst() {
            let cols = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == "\t" || $0 == " " })
            guard cols.count == 3 else { continue }
            let pid = Int32(cols[0])
            let exitCode = Int(cols[1])
            let label = String(cols[2])
            result[label] = (pid, exitCode)
        }
        return result
    }

    private static func snapshotRunningProcesses() -> LiveProcessSnapshot {
        let est = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard est > 0 else { return LiveProcessSnapshot(byPID: [:], byExecutablePath: [:]) }
        let cap = Int(est) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: cap)
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(cap * MemoryLayout<pid_t>.stride))
        let count = Int(max(0, bytes)) / MemoryLayout<pid_t>.stride

        var byPID: [Int32: Int64] = [:]
        var byPath: [String: (pid: Int32, memoryBytes: Int64)] = [:]
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let tiStride = Int32(MemoryLayout<proc_taskinfo>.stride)

        for i in 0..<count {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var mem: Int64 = 0
            var ti = proc_taskinfo()
            if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, tiStride) == tiStride {
                mem = Int64(ti.pti_resident_size)
                byPID[pid] = mem
            }
            if proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 {
                let path = String(cString: pathBuf)
                if !path.isEmpty {
                    byPath[path] = (pid, mem)
                }
            }
        }
        return LiveProcessSnapshot(byPID: byPID, byExecutablePath: byPath)
    }

    private static func runCommand(_ executable: String, arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        )
    }

    // MARK: - 管理员权限操作（针对 /Library/LaunchDaemons 等系统级服务）

    private static func shellQuoted(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptEscaped(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func toggleSystemDaemonWithAdmin(item: StartupItem, enabled: Bool) throws {
        let target = shellQuoted("system/\(item.label)")
        let plist = shellQuoted(item.itemURL.path)
        let shellScript: String
        if enabled {
            if item.scope == .systemDaemon {
                shellScript = "/bin/launchctl enable \(target); /bin/launchctl bootstrap system \(plist) >/dev/null 2>&1 || true"
            } else {
                shellScript = "/bin/launchctl enable \(target)"
            }
        } else {
            if item.scope == .systemDaemon {
                shellScript = "/bin/launchctl bootout system \(plist) >/dev/null 2>&1 || /bin/launchctl bootout \(target) >/dev/null 2>&1 || true; /bin/launchctl disable \(target)"
            } else {
                shellScript = "/bin/launchctl disable \(target); /bin/launchctl kill SIGTERM \(target) >/dev/null 2>&1 || true"
            }
        }
        try runAdminShellScript(shellScript)
    }

    private static func trashProtectedItemsWithAdmin(_ items: [StartupItem], uid: uid_t) throws {
        let userTrash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
        var commands: [String] = []
        let ts = Int(Date().timeIntervalSince1970)
        for (idx, item) in items.enumerated() {
            let plist = shellQuoted(item.itemURL.path)
            if item.scope == .systemDaemon {
                commands.append("/bin/launchctl bootout system \(plist) >/dev/null 2>&1 || true")
            } else {
                commands.append("/bin/launchctl bootout gui/\(uid) \(plist) >/dev/null 2>&1 || true")
            }
            let destName = "\(item.itemURL.deletingPathExtension().lastPathComponent)-\(ts)-\(idx).plist"
            let dest = shellQuoted("\(userTrash)/\(destName)")
            commands.append("/bin/mv -f \(plist) \(dest) && /usr/sbin/chown \(uid) \(dest)")
        }
        try runAdminShellScript(commands.joined(separator: "; "))
    }

    private static func runAdminShellScript(_ command: String) throws {
        let src = "do shell script \"\(appleScriptEscaped(command))\" with administrator privileges"
        var errDict: NSDictionary?
        let script = NSAppleScript(source: src)
        let res = script?.executeAndReturnError(&errDict)
        if res == nil || errDict != nil {
            let msg = (errDict?[NSAppleScript.errorMessage] as? String) ?? L("管理员授权已取消或执行失败", "Administrator authorization cancelled or failed")
            throw NSError(domain: "FinderX.StartupItems", code: -128, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }
}

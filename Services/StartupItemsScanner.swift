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
    case configured
    case unknown
    case disabled
    case broken

    var isEnabledOrRunning: Bool {
        switch self {
        case .running, .enabled, .configured: return true
        case .disabled, .broken, .unknown: return false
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
        case .enabled, .configured: return 2
        case .disabled, .unknown: return 3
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
            return L("已加载", "Loaded")
        case .configured: return L("已配置 · 加载未核实", "Configured · Load Unverified")
        case .unknown: return L("状态未核实", "Unverified")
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
        case .configured, .unknown, .disabled: return .secondaryLabelColor
        case .broken: return .systemRed
        }
    }
}

/// lstat identity snapshots the directory entry itself, including broken symlinks.
struct StartupFileIdentity: Equatable, Sendable {
    let device: Int64
    let inode: UInt64
    let birth: Int64
    let birthNanos: Int64
    let modified: Int64
    let modifiedNanos: Int64
    let size: Int64
    let mode: UInt32

    static func read(_ url: URL) -> Self? {
        guard let st = try? fileStatus(at: url) else { return nil }
        return Self(device: Int64(st.st_dev), inode: UInt64(st.st_ino), birth: Int64(st.st_birthtimespec.tv_sec), birthNanos: Int64(st.st_birthtimespec.tv_nsec), modified: Int64(st.st_mtimespec.tv_sec), modifiedNanos: Int64(st.st_mtimespec.tv_nsec), size: Int64(st.st_size), mode: UInt32(st.st_mode))
    }
    // Restricted privileged shell checks the same inode/birth plus coarse mtime/size
    // after the authorization dialog. The UI side checks nanoseconds as well.
    var shellStamp: String { "\(device):\(inode):\(birth):\(modified):\(size)" }
    var isSymbolicLink: Bool { mode & UInt32(S_IFMT) == UInt32(S_IFLNK) }
    var isRegular: Bool { mode & UInt32(S_IFMT) == UInt32(S_IFREG) }
}

struct StartupCommandResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    var timedOut = false
    var succeeded: Bool { exitCode == 0 && !timedOut }
    var cancelled: Bool { stderr.contains("(-128)") }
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
    var fileIdentity: StartupFileIdentity? = nil

    var canDeleteFile: Bool {
        scope != .appEmbedded && fileIdentity != nil
    }

    var canToggleState: Bool {
        guard !state.isBroken, state != .unknown, let fileIdentity, fileIdentity.isRegular else { return false }
        // Modern bundled LoginItems are owned by ServiceManagement, not launchctl.
        return itemURL.pathExtension.lowercased() == "plist"
    }

    var requiresAdminForToggle: Bool {
        scope == .systemDaemon || (scope == .appEmbedded && itemURL.deletingLastPathComponent().lastPathComponent == "LaunchDaemons")
    }

    var requiresAdminForTrash: Bool {
        scope == .systemDaemon || !FileManager.default.isWritableFile(atPath: itemURL.deletingLastPathComponent().path)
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

    typealias CommandRunner = (_ executable: String, _ arguments: [String], _ timeout: TimeInterval?) -> StartupCommandResult

    struct TrashReport {
        var removedIDs: Set<String> = []
        var failures: [String] = []
        var cancelled = false
    }

    enum ServiceLoadState: Equatable { case loaded, absent, unknown }

    struct ToggleReport {
        let configuredEnabled: Bool
        let loadState: ServiceLoadState
        let warning: String?
    }

    static func loadState(_ result: StartupCommandResult) -> ServiceLoadState {
        if result.succeeded { return .loaded }
        guard !result.timedOut else { return .unknown }
        let text = (result.stderr + " " + result.stdout).lowercased()
        if text.contains("could not find service") || text.contains("could not find specified service") || text.contains("no such process") {
            return .absent
        }
        return .unknown
    }

    private static func operationError(_ message: String, code: Int = 1) -> NSError {
        NSError(domain: "FinderX.StartupItems", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func checked(_ result: StartupCommandResult, _ operation: String) throws {
        guard result.succeeded else {
            let detail = result.stderr.isEmpty ? result.stdout : result.stderr
            throw operationError("\(operation): \(result.timedOut ? L("超时", "Timed out") : detail.isEmpty ? "exit \(result.exitCode)" : detail)", code: result.cancelled ? -128 : Int(result.exitCode))
        }
    }

    private static func domain(for item: StartupItem, uid: uid_t = getuid()) -> String {
        item.requiresAdminForToggle ? "system" : "gui/\(uid)"
    }

    // Strict allowlist: only direct .plist children of supported launch directories,
    // or a structurally verified embedded plist under an app scanned in Applications.
    static func isAllowedPath(_ url: URL, scope: StartupItemScope, home: URL) -> Bool {
        guard url.isFileURL, url.path == url.standardizedFileURL.path, url.pathExtension.lowercased() == "plist" else { return false }
        let parent = url.deletingLastPathComponent().standardizedFileURL
        guard parent.resolvingSymlinksInPath().path == parent.path else { return false }
        switch scope {
        case .userAgent: return parent.path == home.appendingPathComponent("Library/LaunchAgents").standardizedFileURL.path
        case .globalAgent: return parent.path == "/Library/LaunchAgents"
        case .systemDaemon: return parent.path == "/Library/LaunchDaemons"
        case .appEmbedded:
            guard ["LaunchAgents", "LaunchDaemons"].contains(parent.lastPathComponent) else { return false }
            let library = parent.deletingLastPathComponent(), contents = library.deletingLastPathComponent()
            let app = contents.deletingLastPathComponent()
            guard library.lastPathComponent == "Library", contents.lastPathComponent == "Contents", app.pathExtension.lowercased() == "app" else { return false }
            let root = app.deletingLastPathComponent().path
            return root == "/Applications" || root == home.appendingPathComponent("Applications").standardizedFileURL.path
        }
    }

    private static func validate(_ item: StartupItem, forToggle: Bool) throws -> StartupFileIdentity {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard isAllowedPath(item.itemURL, scope: item.scope, home: home), !item.label.isEmpty,
              !item.label.contains("/"), item.label.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              let identity = item.fileIdentity, StartupFileIdentity.read(item.itemURL) == identity else {
            throw operationError(L("启动项路径或身份已变化，请刷新后重试。", "Startup item path or identity changed; refresh and retry."))
        }
        if forToggle && !identity.isRegular { throw operationError(L("仅能切换真实 plist 文件。", "Only regular plist files may be toggled.")) }
        guard identity.isRegular || identity.isSymbolicLink else { throw operationError(L("不是可移除的配置文件。", "Not a removable configuration file.")) }
        if forToggle || !item.state.isBroken {
            guard let data = try? Data(contentsOf: item.itemURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = plist["Label"] as? String, label == item.label else {
                throw operationError(L("配置中的 Label 无法核实。", "The plist Label cannot be verified."))
            }
        }
        return identity
    }

    static func setEnabled(_ item: StartupItem, enabled: Bool) throws -> ToggleReport {
        let identity = try validate(item, forToggle: true)
        let domain = domain(for: item)
        let target = "\(domain)/\(item.label)"
        if item.requiresAdminForToggle {
            let before = loadState(runCommand("/bin/launchctl", arguments: ["print", target], timeout: 8))
            guard before != .unknown, !(enabled && before == .absent && item.scope == .appEmbedded) else {
                throw operationError(L("无法核实已注册服务，请使用系统登录项设置。", "Cannot verify registered service; use System Settings → Login Items."))
            }
            let guardScript = identityShellCheck(item.itemURL.path, identity: identity)
            let command = toggleShellScript(domain: domain, target: target, plist: item.scope == .appEmbedded ? nil : item.itemURL.path, enabled: enabled, identityCheck: guardScript)
            var warning: String?
            do {
                _ = try validate(item, forToggle: true)
                try runAdminShellScript("export LC_ALL=C; " + command)
            }
            catch {
                if (error as NSError).code == -128 { throw error }
                // A failed privileged batch may already have applied its first step.
                // Report that explicitly if the persistent policy can be verified.
                warning = error.localizedDescription
            }
            return try verifyToggle(domain: domain, target: target, label: item.label, enabled: enabled, priorWarning: warning, runner: runCommand)
        } else {
            return try performToggle(domain: domain, label: item.label, plist: item.scope == .appEmbedded ? nil : item.itemURL.path,
                                     enabled: enabled, validateBeforeMutation: { _ = try validate(item, forToggle: true) }, runner: runCommand)
        }
    }

    /// Deterministic command policy; only a confirmed already-loaded job may excuse a bootstrap failure.
    @discardableResult
    static func performToggle(domain: String, label: String, plist: String?, enabled: Bool, validateBeforeMutation: () throws -> Void = {}, runner: CommandRunner) throws -> ToggleReport {
        let target = "\(domain)/\(label)"
        let before = loadState(runner("/bin/launchctl", ["print", target], 8))
        guard before != .unknown else { throw operationError(L("无法确认服务加载状态。", "Unable to verify service load state.")) }
        if enabled && before == .absent && plist == nil {
            throw operationError(L("现代服务未注册，请在系统设置的登录项与扩展中启用。", "Service is not registered; enable it in System Settings → Login Items & Extensions."))
        }
        try validateBeforeMutation()
        var warning: String?
        let action = runner("/bin/launchctl", [enabled ? "enable" : "disable", target], 8)
        do { try checked(action, enabled ? "launchctl enable" : "launchctl disable") }
        catch { warning = error.localizedDescription }
        if action.succeeded {
            if enabled && before == .absent, let plist {
                do { try validateBeforeMutation() } catch {
                    return try verifyToggle(domain: domain, target: target, label: label, enabled: enabled, priorWarning: error.localizedDescription, runner: runner)
                }
                let boot = runner("/bin/launchctl", ["bootstrap", domain, plist], 12)
                if !boot.succeeded && loadState(runner("/bin/launchctl", ["print", target], 8)) != .loaded {
                    do { try checked(boot, "launchctl bootstrap") } catch { warning = error.localizedDescription }
                }
            } else if !enabled && before == .loaded {
                do { try validateBeforeMutation() } catch {
                    return try verifyToggle(domain: domain, target: target, label: label, enabled: enabled, priorWarning: error.localizedDescription, runner: runner)
                }
                let bootout = runner("/bin/launchctl", ["bootout", target], 12)
                if !bootout.succeeded && loadState(runner("/bin/launchctl", ["print", target], 8)) != .absent {
                    do { try checked(bootout, "launchctl bootout") } catch { warning = error.localizedDescription }
                }
            }
        }
        return try verifyToggle(domain: domain, target: target, label: label, enabled: enabled, priorWarning: warning, runner: runner)
    }

    private static func verifyToggle(domain: String, target: String, label: String, enabled: Bool, priorWarning: String?, runner: CommandRunner) throws -> ToggleReport {
        let override = runner("/bin/launchctl", ["print-disabled", domain], 8)
        try checked(override, "launchctl print-disabled")
        let state = loadState(runner("/bin/launchctl", ["print", target], 8))
        guard parseDisabledMap(override.stdout)[label] == !enabled else {
            throw operationError([L("无法核实持久启停配置。", "Could not verify the persistent enable/disable configuration."), priorWarning].compactMap { $0 }.joined(separator: "\n"))
        }
        // Loaded means registered with launchd, not currently executing; demand jobs
        // frequently have no live PID. Persistent configuration is independently real.
        var warnings = [priorWarning].compactMap { $0 }
        if state != (enabled ? .loaded : .absent) {
            warnings.append(enabled
                ? L("启用配置已核实；服务加载状态尚未核实。", "Enable configuration verified; service loading is not verified.")
                : L("停用配置已核实；服务卸载状态尚未核实。", "Disable configuration verified; service unloading is not verified."))
        }
        return ToggleReport(configuredEnabled: enabled, loadState: state, warning: warnings.isEmpty ? nil : warnings.joined(separator: "\n"))
    }

    /// Unload a known job before trashing its configuration. Broken symlinks do not
    /// authorize bootout of a guessed label. Continue independent items on failure.
    static func moveItemsToTrash(_ items: [StartupItem]) -> TrashReport {
        var report = TrashReport()
        var admin: [(StartupItem, StartupFileIdentity)] = []
        for item in items where item.canDeleteFile {
            do {
                let identity = try validate(item, forToggle: false)
                if item.requiresAdminForTrash { admin.append((item, identity)); continue }
                let target = "\(domain(for: item))/\(item.label)"
                let before = loadState(runCommand("/bin/launchctl", arguments: ["print", target], timeout: 8))
                if before == .loaded && !item.state.isBroken {
                    _ = try validate(item, forToggle: false)
                    let result = runCommand("/bin/launchctl", arguments: ["bootout", target], timeout: 12)
                    if !result.succeeded && loadState(runCommand("/bin/launchctl", arguments: ["print", target], timeout: 8)) != .absent { try checked(result, "launchctl bootout") }
                }
                guard loadState(runCommand("/bin/launchctl", arguments: ["print", target], timeout: 8)) == .absent,
                      StartupFileIdentity.read(item.itemURL) == identity else { throw operationError(L("服务未确认卸载或文件已变化。", "Service unload or configuration identity not verified.")) }
                _ = try validate(item, forToggle: false)
                var destination: NSURL?
                try FileManager.default.trashItem(at: item.itemURL, resultingItemURL: &destination)
                guard let dest = destination as URL?, StartupFileIdentity.read(dest) == identity, StartupFileIdentity.read(item.itemURL) == nil else {
                    throw operationError(L("无法核实废纸篓中的实际文件。", "Could not verify the actual trashed file."))
                }
                report.removedIDs.insert(item.id)
                FileOperations.notifyChange(in: item.itemURL.deletingLastPathComponent())
            } catch { report.failures.append("\(item.label): \(error.localizedDescription)") }
        }
        if !admin.isEmpty { trashProtectedItemsWithAdmin(admin, report: &report) }
        return report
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
        disabledMap: [String: Bool]?,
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
            let identity = StartupFileIdentity.read(url)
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
                        state: .broken,
                        fileIdentity: identity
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
            let overrideDisabled = disabledMap?[label]
            let isEffectivelyDisabled = overrideDisabled ?? plistDisabled

            let state: StartupItemState
            if isMissingBinary {
                state = .broken
            } else if let listEntry = userLaunchList[label], let pid = listEntry.pid, pid > 0 {
                state = .running(pid: pid, memoryBytes: liveProcesses.byPID[pid])
            } else if isEffectivelyDisabled, disabledMap != nil {
                state = .disabled
            } else if let entry = userLaunchList[label] {
                state = .enabled(lastExitStatus: entry.exitStatus)
            } else if disabledMap == nil {
                state = .unknown
            } else { state = .configured }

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
                state: state,
                fileIdentity: StartupFileIdentity.read(url) == identity ? identity : nil
            ))
        }
        return items
    }

    private static func scanEmbeddedLoginItems(
        _ directory: URL,
        hostApp: URL,
        disabledMap: [String: Bool]?,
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
            } else if disabledMap?[bundleID] == true {
                state = .disabled
            } else if let entry = userLaunchList[bundleID] {
                state = .enabled(lastExitStatus: entry.exitStatus)
            } else if disabledMap == nil {
                state = .unknown
            } else { state = .configured }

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
                state: state,
                fileIdentity: StartupFileIdentity.read(loginApp)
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

    private static func queryDisabledMap(domain: String) -> [String: Bool]? {
        let result = runCommand("/bin/launchctl", arguments: ["print-disabled", domain], timeout: 8)
        guard result.succeeded else { return nil }
        return parseDisabledMap(result.stdout)
    }

    static func parseDisabledMap(_ out: String) -> [String: Bool] {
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
        let commandResult = runCommand("/bin/launchctl", arguments: ["list"], timeout: 8)
        guard commandResult.succeeded else { return [:] }
        let out = commandResult.stdout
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

    /// These read drains run concurrently, so neither pipe can fill and deadlock the child.
    static func runCommand(_ executable: String, arguments: [String], timeout: TimeInterval? = 15) -> StartupCommandResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        proc.environment = env
        let outPipe = Pipe(), errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do { try proc.run() } catch { return StartupCommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription) }
        let buffer = StartupCommandBuffer()
        let drains = DispatchGroup()
        for (pipe, error) in [(outPipe, false), (errPipe, true)] {
            drains.enter()
            DispatchQueue.global(qos: .utility).async {
                buffer.store(pipe.fileHandleForReading.readDataToEndOfFile(), isError: error)
                drains.leave()
            }
        }
        let timer: DispatchSourceTimer? = timeout.map { timeout in
            let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            t.schedule(deadline: .now() + timeout)
            t.setEventHandler {
                guard proc.isRunning else { return }
                buffer.markTimedOut()
                proc.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                    if proc.isRunning { Darwin.kill(proc.processIdentifier, SIGKILL) }
                }
            }
            t.resume()
            return t
        }
        proc.waitUntilExit()
        timer?.cancel()
        if drains.wait(timeout: .now() + 2) == .timedOut { buffer.markTimedOut() }
        return buffer.result(exitCode: proc.terminationStatus)
    }

    static func shellQuoted(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func identityShellCheck(_ path: String, identity: StartupFileIdentity) -> String {
        "\"$(/usr/bin/stat -f '%d:%i:%B:%m:%z' \(shellQuoted(path)))\" = \(shellQuoted(identity.shellStamp))"
    }

    private static let absentShellFunction = """
    fx_absent() { output=$(/bin/launchctl print "$1" 2>&1); code=$?; if [ "$code" -eq 0 ]; then return 1; fi; case "$output" in *'Could not find service'*|*'Could not find specified service'*|*'No such process'*) return 0 ;; *) return 2 ;; esac; };
    """

    private static func toggleShellScript(domain: String, target: String, plist: String?, enabled: Bool, identityCheck: String) -> String {
        let target = shellQuoted(target)
        let guardCommand = "/bin/test \(identityCheck) || exit 73; "
        let prefix = absentShellFunction + " " + guardCommand + "/bin/launchctl \(enabled ? "enable" : "disable") \(target) || exit 74; "
        if enabled {
            if let plist {
                return prefix + "if ! /bin/launchctl print \(target) >/dev/null 2>&1; then fx_absent \(target) || exit 75; \(guardCommand)/bin/launchctl bootstrap \(shellQuoted(domain)) \(shellQuoted(plist)) || /bin/launchctl print \(target) >/dev/null 2>&1 || exit 76; fi; /bin/launchctl print \(target) >/dev/null 2>&1"
            }
            return prefix + "/bin/launchctl print \(target) >/dev/null 2>&1"
        }
        return prefix + "if /bin/launchctl print \(target) >/dev/null 2>&1; then \(guardCommand)/bin/launchctl bootout \(target) || fx_absent \(target) || exit 76; fi; fx_absent \(target)"
    }

    /// Unique no-clobber destination in the user's Trash. Never follow a category/file
    /// symlink, never copy/delete across filesystems, and verify each moved inode.
    private static func trashProtectedItemsWithAdmin(_ items: [(StartupItem, StartupFileIdentity)], report: inout TrashReport) {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        guard let trashIdentity = StartupFileIdentity.read(trash), !trashIdentity.isSymbolicLink,
              trashIdentity.mode & UInt32(S_IFMT) == UInt32(S_IFDIR) else {
            report.failures.append(contentsOf: items.map { "\($0.0.label): " + L("无法核实用户废纸篓。", "Unable to verify user Trash.") }); return
        }
        var plan: [(StartupItem, StartupFileIdentity, URL)] = []
        var commands: [String] = []
        for (item, identity) in items {
            guard identity.device == trashIdentity.device, StartupFileIdentity.read(item.itemURL) == identity else {
                report.failures.append("\(item.label): " + L("文件已变化或不在同一卷。", "File changed or is not on the same volume.")); continue
            }
            let destination = trash.appendingPathComponent("FinderX-\(UUID().uuidString)-\(item.itemURL.lastPathComponent)")
            let source = shellQuoted(item.itemURL.path), dest = shellQuoted(destination.path)
            let target = shellQuoted("\(domain(for: item))/\(item.label)")
            let unload = item.state.isBroken ? "fx_absent \(target)" : "( if /bin/launchctl print \(target) >/dev/null 2>&1; then /bin/launchctl bootout \(target) || fx_absent \(target) || exit 76; fi; fx_absent \(target) )"
            commands.append("if /bin/test \(identityShellCheck(item.itemURL.path, identity: identity)) && \(unload) && /bin/test \(identityShellCheck(item.itemURL.path, identity: identity)) && [ ! -e \(dest) ] && [ ! -L \(dest) ] && /bin/mv -n \(source) \(dest) && /bin/test \(identityShellCheck(destination.path, identity: identity)); then /bin/echo OK; else /bin/echo FAILED; fi")
            plan.append((item, identity, destination))
        }
        guard !plan.isEmpty else { return }
        var adminError: Error?
        do {
            // Trash identity check excludes directory mtime/size, which necessarily changes
            // during the batch: device/inode/birth remain fixed.
            let trashStamp = "\(trashIdentity.device):\(trashIdentity.inode):\(trashIdentity.birth)"
            let trashCheck = "[ ! -L \(shellQuoted(trash.path)) ] && [ \"$(/usr/bin/stat -f '%d:%i:%B' \(shellQuoted(trash.path)))\" = \(shellQuoted(trashStamp)) ] || exit 73; "
            try runAdminShellScript("export LC_ALL=C; " + trashCheck + absentShellFunction + commands.joined(separator: "; "))
        } catch { adminError = error; report.cancelled = (error as NSError).code == -128 }
        // Never infer successes from an overall AppleScript exit code. Confirm each file.
        for (item, identity, destination) in plan {
            if StartupFileIdentity.read(item.itemURL) == nil, StartupFileIdentity.read(destination) == identity {
                report.removedIDs.insert(item.id)
                FileOperations.notifyChange(in: item.itemURL.deletingLastPathComponent())
            } else if !report.cancelled {
                report.failures.append("\(item.label): \(adminError?.localizedDescription ?? L("未核实卸载和移入废纸篓。", "Unload and trash move not verified."))")
            }
        }
    }

    private static func runAdminShellScript(_ command: String) throws {
        // Pass the command as an argv value, not interpolated into AppleScript source.
        // Interactive OS authorization has no imposed timeout. Every command in the
        // script is assembled from an allowlisted item and shell-quoted constants.
        let source = "on run argv\n do shell script (item 1 of argv) with administrator privileges\nend run"
        let result = runCommand("/usr/bin/osascript", arguments: ["-e", source, "--", command], timeout: nil)
        try checked(result, L("管理员操作", "Administrator operation"))
    }
}

private final class StartupCommandBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data(), stderr = Data(), timedOut = false
    func store(_ data: Data, isError: Bool) { lock.lock(); defer { lock.unlock() }; if isError { stderr = data } else { stdout = data } }
    func markTimedOut() { lock.lock(); timedOut = true; lock.unlock() }
    func result(exitCode: Int32) -> StartupCommandResult {
        lock.lock(); defer { lock.unlock() }
        return StartupCommandResult(exitCode: exitCode, stdout: String(decoding: stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), stderr: String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), timedOut: timedOut)
    }
}

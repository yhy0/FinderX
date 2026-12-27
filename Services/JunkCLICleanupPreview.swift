import Foundation
import Darwin

/// Read-only inventory belonging to a single owner-tool operation. A store
/// allocation is deliberately distinct from a reclaim estimate: shared files,
/// active references and the tool's own policy determine actual reclamation.
struct JunkCLIPreview: Sendable {
    enum Kind: Sendable, Equatable {
        case estimate, guestEstimate, upperBound, unknown, empty, unavailable, readOnly
    }
    struct Entry: Sendable, Equatable {
        let label: String
        let bytes: Int64?
        init(_ label: String, bytes: Int64? = nil) { self.label = label; self.bytes = bytes }
    }
    let kind: Kind
    let size: Int64?
    let entries: [Entry]
    let explanation: String
    /// Canonical executable + verified backend / cache root identity;
    /// never use preview text as shell input.
    let scope: String
    let context: String?
    let command: [String]
    let fingerprint: [String]

    var canExecute: Bool { kind == .estimate || kind == .guestEstimate || kind == .upperBound || kind == .unknown }
    /// Host estimate is kept separate from VM layers and store occupancy.
    var estimatedBytes: Int64 { kind == .estimate ? (size ?? 0) : 0 }
    var guestEstimatedBytes: Int64 { kind == .guestEstimate ? (size ?? 0) : 0 }
    var hasUnknownReclaim: Bool { kind == .upperBound || kind == .unknown }
    var summaryText: String {
        switch kind {
        case .estimate: return size.map { "≈" + FileItem.formattedSize($0) } ?? "—"
        case .guestEstimate: return size.map { "VM ≈" + FileItem.formattedSize($0) } ?? "—"
        case .upperBound: return size.map { L("占用 ", "Size ") + FileItem.formattedSize($0) } ?? "—"
        case .unknown: return L("未知", "Unknown")
        case .empty: return "0 B"
        case .unavailable: return "—"
        case .readOnly: return L("仅预览", "Preview only")
        }
    }
    var statusText: String {
        switch kind {
        case .estimate: return L("可清理估算", "Reclaim estimate")
        case .guestEstimate: return L("虚拟机图层估算", "VM layer estimate")
        case .upperBound: return L("占用上限 · 实际回收未知", "Allocation bound · reclaim unknown")
        case .unknown: return L("可执行 · 回收量未知", "Runnable · reclaim unknown")
        case .empty: return L("无需清理", "Nothing to clean")
        case .unavailable: return L("当前不可执行", "Unavailable")
        case .readOnly: return L("只读清单 · 不能清理", "Read-only inventory · not cleanable")
        }
    }
    static func unavailable(_ reason: String) -> Self {
        .init(kind: .unavailable, size: nil, entries: [], explanation: reason, scope: "", context: nil, command: [], fingerprint: [])
    }
    func authorizes(_ fresh: Self) -> Bool {
        canExecute && fresh.canExecute && scope == fresh.scope && context == fresh.context
            && command == fresh.command && fingerprint == fresh.fingerprint
    }
}

enum JunkCLICommandRunner {
    struct Result: Sendable {
        let exitCode: Int32
        let output: String
        var succeeded: Bool { exitCode == 0 }
    }
    typealias Run = (String, [String], [String:String], Int, FileOperationCancellation) -> Result

    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var overflow = false
        func append(_ chunk: Data) {
            lock.lock(); defer { lock.unlock() }
            let limit = 2 * 1024 * 1024
            if chunk.count > limit - data.count { overflow = true }
            if data.count < limit { data.append(chunk.prefix(limit - data.count)) }
        }
        func result() -> (String, Bool) {
            lock.lock(); defer { lock.unlock() }
            return (String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), overflow)
        }
    }

    /// No shell, no interactive prompt, bounded output, timeout and actual
    /// cancellation of our own process. Never signal pre-existing tools.
    static func run(_ executable: String, _ arguments: [String], _ extraEnv: [String:String],
                    _ timeout: Int, _ control: FileOperationCancellation) -> Result {
        if control.isCancelled { return .init(exitCode: -2, output: L("已取消", "Cancelled")) }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["COREPACK_ENABLE_NETWORK"] = "0"
        env["COREPACK_ENABLE_DOWNLOAD_PROMPT"] = "0"
        env["CI"] = "1"
        env["NONINTERACTIVE"] = "1"
        env["LC_ALL"] = "C"
        // Owner cache discovery must never fetch a toolchain or dependency.
        env["GOTOOLCHAIN"] = "local"
        env["GOPROXY"] = "off"
        env["GOSUMDB"] = "off"
        for (key, value) in extraEnv { env[key] = value }
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        proc.standardInput = FileHandle.nullDevice
        let output = Output()
        let reader = DispatchGroup()
        let processDone = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in processDone.signal() }
        do {
            try proc.run()
        } catch {
            return .init(exitCode: -1, output: error.localizedDescription)
        }
        reader.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { reader.leave() }
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                output.append(chunk)
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + TimeInterval(timeout)
        while processDone.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            if control.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline {
                if proc.isRunning {
                    proc.terminate()
                    if processDone.wait(timeout: .now() + .seconds(1)) == .timedOut, proc.isRunning {
                        _ = kill(proc.processIdentifier, SIGKILL)
                    }
                }
                // A child tool might be operating asynchronously at its
                // daemon; do not claim rollback or actual capacity change.
                return .init(exitCode: control.isCancelled ? -2 : -1,
                             output: control.isCancelled ? L("已取消；请重新扫描实际状态", "Cancelled; rescan to verify state") : L("命令超时；请重新扫描实际状态", "Command timed out; rescan to verify state"))
            }
        }
        guard reader.wait(timeout: .now() + .seconds(2)) == .success else {
            return .init(exitCode: -1, output: L("命令输出未完成", "Incomplete command output"))
        }
        let (text, truncated) = output.result()
        guard !truncated else { return .init(exitCode: -1, output: L("命令输出过大，无法可靠确认", "Command output too large to verify")) }
        return .init(exitCode: proc.terminationStatus, output: text)
    }
}

enum JunkCLIPreviewService {
    typealias Run = JunkCLICommandRunner.Run
    typealias Result = JunkCLICommandRunner.Result

    static func bytes(_ input: String) -> Int64? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int64(value), n >= 0 { return n }
        let pattern = #"^([0-9]+(?:\.[0-9]+)?)\s*([KMGTPE]?i?B)$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let nr = Range(match.range(at: 1), in: value), let ur = Range(match.range(at: 2), in: value),
              let n = Double(value[nr]), n.isFinite, n >= 0 else { return nil }
        let units = String(value[ur]).uppercased()
        let prefix = units.first
        let exp = ["K":1,"M":2,"G":3,"T":4,"P":5,"E":6][prefix.map(String.init) ?? ""] ?? 0
        let total = n * pow(units.contains("I") ? 1024.0 : 1000.0, Double(exp))
        return total.isFinite && total < Double(Int64.max) ? Int64(total.rounded()) : nil
    }

    static func sumKnown(_ entries: [JunkCLIPreview.Entry]) -> Int64? {
        var sum: Int64 = 0
        for entry in entries {
            guard let n = entry.bytes, n >= 0 else { return nil }
            let (next, overflow) = sum.addingReportingOverflow(n)
            guard !overflow else { return nil }
            sum = next
        }
        return sum
    }

    static func parseBrewCleanup(_ output: String) -> (entries: [JunkCLIPreview.Entry], total: Int64?) {
        var entries: [JunkCLIPreview.Entry] = []
        var total: Int64?
        let regex = try! NSRegularExpression(pattern: #"\(([0-9.,]+\s*[KMGTPE]?i?B)\)$"#, options: .caseInsensitive)
        for line in output.components(separatedBy: .newlines) {
            if let range = line.range(of: "This operation would free approximately "),
               let end = line.range(of: " of disk space", range: range.upperBound..<line.endIndex) {
                total = bytes(String(line[range.upperBound..<end.lowerBound]))
            }
            guard line.hasPrefix("Would remove: ") || line.hasPrefix("Would remove (empty directory): ") || line.hasPrefix("Would remove (broken link): "),
                  let colon = line.firstIndex(of: ":") else { continue }
            let rest = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var label = rest
            var amount: Int64? = line.hasPrefix("Would remove (") ? 0 : nil
            if let lastOpen = rest.range(of: " (", options: .backwards), rest.hasSuffix(")") {
                let sizePart = String(rest[lastOpen.upperBound..<rest.index(before: rest.endIndex)]).components(separatedBy: ", ").last ?? ""
                if let parsed = bytes(sizePart) { label = String(rest[..<lastOpen.lowerBound]); amount = parsed }
            } else if let match = regex.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                      let range = Range(match.range(at: 1), in: rest) {
                amount = bytes(String(rest[range]))
            }
            entries.append(.init(label, bytes: amount))
        }
        return (entries, total ?? sumKnown(entries))
    }

    static func parseBrewAutoremove(_ output: String) -> [String]? {
        let lines = output.components(separatedBy: .newlines)
        if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        guard let header = lines.firstIndex(where: { $0.contains("Would autoremove") }),
              let countRange = lines[header].range(of: #"Would autoremove [0-9]+"#, options: .regularExpression),
              let count = Int(lines[header][countRange].split(separator: " ").last ?? "") else { return nil }
        let formulae = lines.dropFirst(header + 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.range(of: #"^[A-Za-z0-9][A-Za-z0-9@+._/-]*$"#, options: .regularExpression) != nil && !$0.contains("..") }
        return formulae.count == count ? Array(formulae) : nil
    }

    private static func jsonLines(_ text: String) -> [[String:Any]]? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        var rows: [[String:Any]] = []
        for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let d = line.data(using: .utf8), let row = (try? JSONSerialization.jsonObject(with: d)) as? [String:Any] else { return nil }
            rows.append(row)
        }
        return rows
    }

    private static func jsonSize(_ value: Any?) -> Int64? {
        if let text = value as? String { return bytes(text) }
        if let n = value as? NSNumber, n.doubleValue >= 0, n.doubleValue < Double(Int64.max) { return n.int64Value }
        return nil
    }

    /// A size from a shared-layer list is an upper bound, not reclaimable
    /// bytes. Only untagged IDs, and only reclaimable BuildKit records.
    static func dockerEntries(_ output: String, build: Bool) -> [JunkCLIPreview.Entry]? {
        guard let rows = jsonLines(output) else { return nil }
        var seen = Set<String>()
        var entries: [JunkCLIPreview.Entry] = []
        for row in rows {
            guard let id = row["ID"] as? String, !id.isEmpty else { return nil }
            if build {
                guard let reclaimable = row["Reclaimable"] as? Bool else { return nil }
                guard reclaimable else { continue }
                if let type = row["Type"] as? String, ["internal","frontend"].contains(type) { continue }
            } else {
                guard let repository = row["Repository"] as? String, let tag = row["Tag"] as? String else { return nil }
                guard repository == "<none>", tag == "<none>" else { continue }
            }
            guard seen.insert(id).inserted else { continue }
            let label: String
            if build, let description = row["Description"] as? String, !description.isEmpty {
                label = String(id.prefix(18)) + " · " + String(description.prefix(240))
            } else { label = id }
            entries.append(.init(label, bytes: jsonSize(row["Size"])))
        }
        return entries
    }

    static func jsonArray(_ text: String) -> [[String:Any]]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String:Any]]
    }

    static func podmanDanglingEntries(images: String, diskUsage: String) -> [JunkCLIPreview.Entry]? {
        guard let rows = jsonArray(images) else { return nil }
        // The daemon's verbose df provides unique rather than repeated
        // virtual image sizes. Match only untagged image ID prefixes.
        var uniqueByPrefix: [String:Int64] = [:]
        for line in diskUsage.components(separatedBy: .newlines) {
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 8, fields[0] == "<none>", fields[1] == "<none>",
                  fields.last == "0", let unique = bytes(fields[fields.count - 2]) else { continue }
            uniqueByPrefix[fields[2]] = unique
        }
        var seen = Set<String>()
        var entries: [JunkCLIPreview.Entry] = []
        for row in rows {
            guard let id = row["Id"] as? String,
                  id.range(of: #"^(?:sha256:)?[0-9a-f]{12,64}$"#, options: .regularExpression) != nil,
                  let dangling = row["Dangling"] as? Bool,
                  let containers = row["Containers"] as? Int else { return nil }
            guard dangling, containers == 0, seen.insert(id).inserted else { continue }
            let hex = id.hasPrefix("sha256:") ? String(id.dropFirst(7)) : id
            let matches = uniqueByPrefix.filter { hex.hasPrefix($0.key) }
            let size = matches.count == 1 ? matches.first?.value : nil
            entries.append(.init(id, bytes: size))
        }
        return entries
    }

    private static func safeName(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    static func safeStorePath(_ output: String, home: String) -> String? {
        let raw = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("/"), !raw.contains("\n"), !raw.contains("\r"),
              !raw.split(separator: "/").contains("..") else { return nil }
        let path = URL(fileURLWithPath: raw).standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalHome = URL(fileURLWithPath: home).standardizedFileURL.resolvingSymlinksInPath().path
        // Never accept a project root, arbitrary system directory or a
        // symlink escape. Only an actual pnpm store root/version below home.
        let prefixes = ["Library/pnpm/store", ".local/share/pnpm/store", ".pnpm-store"].map { canonicalHome + "/" + $0 }
        guard prefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return nil }
        return path
    }

    /// A tool's configured cache location is not authorization to clean an
    /// arbitrary directory. Bind the canonical physical path to a known cache
    /// namespace, fail closed on symlink redirects or a project/home root.
    static func safeOwnerCachePath(_ output: String, tool: JunkCLICleanupTool,
                                   home: String, environment: [String:String] = ProcessInfo.processInfo.environment) -> String? {
        let raw = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("/"), !raw.contains("\n"), !raw.contains("\r"),
              !raw.split(separator: "/").contains("..") else { return nil }
        let root = URL(fileURLWithPath: raw).standardizedFileURL.path
        let xdg = environment["XDG_CACHE_HOME"].map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            .flatMap { root -> String? in
                let leaf = URL(fileURLWithPath: root).lastPathComponent.lowercased()
                return (leaf == ".cache" || leaf == "cache" || leaf == "caches")
                    && JunkScopedCleanupRules.physical(root, inside: home) ? root : nil
            }
        let bases = [home + "/.cache", home + "/Library/Caches"] + (xdg.map { [$0] } ?? [])
        let allowed: [String]
        switch tool {
        case .uvCachePrune: allowed = bases.map { $0 + "/uv" }
        case .bunCacheRemove: allowed = [home + "/.bun/install/cache"] + bases.map { $0 + "/bun" }
        case .goBuildCacheClean: allowed = bases.map { $0 + "/go-build" }
        case .corepackCacheClean: allowed = bases.map { $0 + "/node/corepack" }
        default: return nil
        }
        guard allowed.contains(root), JunkScopedCleanupRules.physical(root, inside: home),
              !JunkCleanupScanner.isProtectedPath(root) else { return nil }
        return root
    }

    private static func cacheBinding(tool: JunkCLICleanupTool, path: String) -> [String:String] {
        switch tool {
        case .uvCachePrune: return ["UV_CACHE_DIR":path, "UV_OFFLINE":"1", "UV_LOCK_TIMEOUT":"3"]
        case .bunCacheRemove: return ["BUN_INSTALL_CACHE_DIR":path]
        case .goBuildCacheClean: return ["GOCACHE":path, "GOWORK":"off", "GOTOOLCHAIN":"local", "GOPROXY":"off", "GOSUMDB":"off", "GOFLAGS":""]
        case .corepackCacheClean: return ["COREPACK_HOME":path, "COREPACK_ENABLE_NETWORK":"0"]
        default: return [:]
        }
    }

    private static func fingerprint(_ entries: [JunkCLIPreview.Entry]) -> [String] {
        entries.map { "\($0.label)\u{1f}\($0.bytes.map(String.init) ?? "?")" }.sorted()
    }

    static func inspect(_ tool: JunkCLICleanupTool, binary: String, control: FileOperationCancellation,
                        measureStore: Bool = true,
                        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
                        run: Run = JunkCLICommandRunner.run) -> JunkCLIPreview {
        let resolved = URL(fileURLWithPath: binary).resolvingSymlinksInPath().path
        guard !control.isCancelled else { return .unavailable(L("扫描已取消", "Scan cancelled")) }
        var st = stat()
        let identity = stat(resolved, &st) == 0
            ? "|\(st.st_dev):\(st.st_ino):\(st.st_size):\(st.st_mtimespec.tv_sec):\(st.st_mtimespec.tv_nsec)" : ""
        let executableScope = binary + "|" + resolved + identity
        func exec(_ args: [String], timeout: Int = 12, env: [String:String] = [:], executable: String? = nil) -> Result {
            run(executable ?? binary, args, env, timeout, control)
        }
        func make(_ kind: JunkCLIPreview.Kind, _ size: Int64?, _ entries: [JunkCLIPreview.Entry],
                  _ message: String, _ command: [String], scope: String? = nil,
                  context: String? = nil, keys: [String]? = nil) -> JunkCLIPreview {
            .init(kind: kind, size: size, entries: entries, explanation: message, scope: scope ?? executableScope,
                  context: context, command: command, fingerprint: keys ?? fingerprint(entries))
        }
        func failed(_ result: Result, _ message: String) -> JunkCLIPreview {
            .unavailable(message + (result.output.isEmpty ? "" : "\n" + String(result.output.prefix(800))))
        }
        switch tool {
        case .homebrewCleanup:
            let args = ["cleanup","--prune=30"]
            let r = exec(args + ["--dry-run"], timeout: 60)
            guard r.succeeded else { return failed(r, L("Homebrew 预览失败", "Homebrew preview failed")) }
            let (entries,total) = parseBrewCleanup(r.output)
            if entries.isEmpty {
                // Warnings/unrecognized output cannot prove nothing to clean.
                return r.output.isEmpty ? make(.empty, 0, [], L("没有旧版本或缓存", "No old versions or caches"), args)
                    : failed(r, L("无法可靠解析 Homebrew 预览", "Could not verify Homebrew preview"))
            }
            return make(total == nil ? .unknown : .estimate, total, entries,
                        L("官方 dry-run；旧版本和缓存按整项执行，孤立依赖可单独选择。", "Owner dry-run; old versions and caches run as one operation; orphan dependencies are a separate selection."), args)
        case .homebrewAutoremove:
            let args = ["autoremove"]
            let r = exec(args + ["--dry-run"], timeout: 40)
            guard r.succeeded, let formulae = parseBrewAutoremove(r.output) else { return failed(r, L("无法确认待移除依赖", "Could not verify unused dependencies")) }
            if formulae.isEmpty { return make(.empty, 0, [], L("没有孤立依赖", "No unneeded dependencies"), args) }
            let cellar = exec(["--cellar"])
            let root = cellar.output
            var entries: [JunkCLIPreview.Entry] = []
            for name in formulae {
                let leaf = name.split(separator: "/").last.map(String.init) ?? ""
                let candidate = URL(fileURLWithPath: root).appendingPathComponent(leaf).standardizedFileURL
                var value: Int64?
                if measureStore && cellar.succeeded && root.hasPrefix("/") && !root.contains("\n"),
                   URL(fileURLWithPath: root).lastPathComponent == "Cellar",
                   candidate.deletingLastPathComponent().path == URL(fileURLWithPath: root).standardizedFileURL.path,
                   !leaf.isEmpty, formulae.count <= 24 {
                    let d = exec(["-sk", candidate.path], timeout: 5, executable: "/usr/bin/du")
                    if d.succeeded, let kb = d.output.split(whereSeparator: \.isWhitespace).first.flatMap({ Int64($0) }), kb >= 0, kb <= Int64.max/1024 { value = kb * 1024 }
                }
                entries.append(.init(name, bytes: value))
            }
            let total = sumKnown(entries)
            return make(total == nil ? .unknown : .estimate, total, entries,
                        L("Homebrew 将自行验证并移除不再需要的依赖；明细为官方预览。", "Homebrew verifies and removes only unneeded dependencies; list from owner dry-run."), args,
                        keys: formulae.sorted())
        case .dockerBuilderPrune, .dockerImagePrune:
            if URL(fileURLWithPath: resolved).lastPathComponent.lowercased().contains("podman") {
                return .unavailable(L("当前 docker 是 Podman 兼容链接；Podman 的 builder prune 并不是同等的 Docker 构建缓存操作，已禁用以防误删镜像。", "docker resolves to Podman; its builder prune is not equivalent to Docker build-cache cleanup. Disabled to protect images."))
            }
            let hostOverride = ProcessInfo.processInfo.environment["DOCKER_HOST"] ?? ""
            guard hostOverride.isEmpty else {
                return .unavailable(L("检测到 DOCKER_HOST 覆盖，无法保证使用预览的本地 context", "DOCKER_HOST override is set; cannot guarantee the previewed local context"))
            }
            let c = exec(["context","show"])
            guard c.succeeded, safeName(c.output) else { return failed(c, L("无法确认 Docker context", "Could not verify Docker context")) }
            let context = c.output
            let h = exec(["context","inspect", context, "--format", "{{.Endpoints.docker.Host}}"])
            guard h.succeeded, h.output.hasPrefix("unix:///"), !h.output.contains("\n") else {
                return .unavailable(L("Docker context 不明确或指向远端；仅允许本地 Unix socket", "Docker context is unknown or remote; only a local Unix socket is allowed"))
            }
            let scope = executableScope + "|" + context + "|" + h.output
            let env = ["DOCKER_CONTEXT":context, "BUILDX_BUILDER":context]
            let prefix = ["--context",context]
            let info = exec(prefix + ["info","--format","{{.ServerVersion}}"], timeout: 8, env: env)
            guard info.succeeded, !info.output.isEmpty else { return failed(info, L("本地 Docker 引擎未就绪", "Local Docker engine unavailable")) }
            let build = tool == .dockerBuilderPrune
            let query: [String]
            let command: [String]
            if build {
                // Built-in context-owned docker driver only; never bootstrap
                // an external builder or silently act on the selected cloud builder.
                let config = ProcessInfo.processInfo.environment["DOCKER_CONFIG"] ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".docker").path
                let instance = URL(fileURLWithPath: config).appendingPathComponent("buildx/instances").appendingPathComponent(context)
                guard !FileManager.default.fileExists(atPath: instance.path) else {
                    return .unavailable(L("检测到自定义 Buildx builder，无法保证本地构建缓存作用域。", "Custom Buildx builder found; local build cache scope cannot be guaranteed."))
                }
                let inspect = exec(prefix + ["buildx","inspect",context], env: env)
                let driver = inspect.output.components(separatedBy: .newlines).first(where: { $0.hasPrefix("Driver:") })?.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
                guard inspect.succeeded, driver == "docker" else { return .unavailable(L("不能确认 context 自带本地 Docker builder；不会清理远端 builder。", "Could not verify the context-owned local Docker builder; no remote builder will be pruned.")) }
                let endpoints = inspect.output.components(separatedBy: .newlines).compactMap { line -> String? in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard trimmed.hasPrefix("Endpoint:") else { return nil }
                    return String(trimmed.dropFirst("Endpoint:".count)).trimmingCharacters(in: .whitespaces)
                }
                guard !endpoints.isEmpty, endpoints.allSatisfy({ $0 == context || $0 == h.output }) else {
                    return .unavailable(L("Buildx endpoint 与本地 context 不一致", "Buildx endpoint does not match the local context"))
                }
                query = prefix + ["buildx","du","--builder",context,"--filter","until=168h","--format","{{json .}}"]
                command = prefix + ["buildx","prune","--builder",context,"--filter","until=168h","-f"]
            } else {
                query = prefix + ["image","ls","--filter","dangling=true","--no-trunc","--format","{{json .}}"]
                command = prefix + ["image","prune","-f"]
            }
            let r = exec(query, timeout: 20, env: env)
            guard r.succeeded, let entries = dockerEntries(r.output, build: build) else { return failed(r, L("Docker 清理内容无法可靠预览", "Could not reliably preview Docker cleanup")) }
            if entries.isEmpty { return make(.empty, 0, [], L("没有符合条件的记录", "No eligible records"), command, scope: scope, context: context) }
            let total = sumKnown(entries)
            return make(total == nil ? .unknown : .upperBound, total, entries,
                        L("预览符合筛选的记录；镜像层/缓存块可能共享，实际释放不一定等于占用。按整项执行，不删除容器、卷或其他镜像。", "Preview of matching records; shared layers can reduce actual reclamation. Atomic operation; does not delete containers, volumes or other images."), command, scope: scope, context: context)
        case .podmanImagePrune:
            guard URL(fileURLWithPath: resolved).lastPathComponent.lowercased().contains("podman"),
                  (ProcessInfo.processInfo.environment["CONTAINER_HOST"] ?? "").isEmpty,
                  (ProcessInfo.processInfo.environment["CONTAINER_CONNECTION"] ?? "").isEmpty else {
                return .unavailable(L("Podman 后端或连接覆盖不明确，已禁用", "Podman backend or connection override is ambiguous"))
            }
            let connections = exec(["system","connection","list","--format","json"])
            guard connections.succeeded, let list = jsonArray(connections.output),
                  let selected = list.first(where: { $0["Default"] as? Bool == true && $0["IsMachine"] as? Bool == true }),
                  let name = selected["Name"] as? String, safeName(name),
                  let uri = selected["URI"] as? String, let url = URL(string: uri),
                  url.scheme == "ssh", ["127.0.0.1","localhost","::1"].contains(url.host ?? ""),
                  let port = url.port, let identity = selected["Identity"] as? String else {
                return .unavailable(L("无法确认本机 Podman machine；不连接远端", "Local Podman machine not verified; no remote connection"))
            }
            let machineName = name.hasSuffix("-root") ? String(name.dropLast(5)) : name
            let machine = exec(["machine","inspect",machineName])
            guard machine.succeeded, let obj = jsonArray(machine.output)?.first,
                  (obj["Name"] as? String) == machineName,
                  (obj["State"] as? String)?.lowercased() == "running",
                  let ssh = obj["SSHConfig"] as? [String:Any], (ssh["Port"] as? Int) == port,
                  let expectedKey = ssh["IdentityPath"] as? String,
                  URL(fileURLWithPath: expectedKey).standardizedFileURL.path == URL(fileURLWithPath: identity).standardizedFileURL.path else {
                return .unavailable(L("默认连接不对应已运行的本机 Podman 虚拟机", "Default connection is not the verified running local Podman machine"))
            }
            let prefix = ["--connection", name]
            let images = exec(prefix + ["images","--filter","dangling=true","--format","json"], timeout: 15)
            guard images.succeeded else { return failed(images, L("Podman 镜像预览失败", "Podman image preview failed")) }
            let df = exec(prefix + ["system","df","-v"], timeout: 20)
            guard let entries = podmanDanglingEntries(images: images.output, diskUsage: df.succeeded ? df.output : "") else {
                return .unavailable(L("无法可靠解析无引用 Podman 镜像", "Could not verify unused Podman images"))
            }
            let scope = executableScope + "|" + name + "|" + uri + "|" + identity
            let args = prefix + ["image","prune","-f"]
            if entries.isEmpty { return make(.empty, 0, [], L("没有未引用的悬空镜像", "No unreferenced dangling images"), args, scope: scope, context: name) }
            let unique = sumKnown(entries)
            return make(unique == nil ? .unknown : .guestEstimate, unique, entries,
                        L("本机 Podman 默认虚拟机；仅预览无容器引用的悬空镜像。大小为虚拟机内独占层估算，不重复累计共享层；宿主 macOS 可用空间不保证增加。不清理容器、卷、已标记镜像或构建缓存。", "Local Podman machine only; unreferenced dangling images, estimated unique layers inside the VM without double-counting. macOS host free space may not increase. No containers, volumes, tagged images or build cache."), args, scope: scope, context: name,
                        keys: entries.map(\.label).sorted())
        case .pnpmStorePrune:
            let r = exec(["store","path"], timeout: 10)
            guard r.succeeded, let path = safeStorePath(r.output, home: FileManager.default.homeDirectoryForCurrentUser.path),
                  let identity = JunkCleanupScanner.captureFileIdentity(at: path), identity.isDirectory else {
                return failed(r, L("无法确认本地 pnpm store 路径（不下载组件）", "Could not verify local pnpm store path (no downloads)"))
            }
            let scope = executableScope + "|" + path + "|\(identity.dev):\(identity.ino)"
            var size: Int64?
            if measureStore {
                let du = exec(["-sk", path], timeout: 90, executable: "/usr/bin/du")
                if du.succeeded, let kb = du.output.split(whereSeparator: \.isWhitespace).first.flatMap({ Int64($0) }), kb >= 0, kb <= Int64.max/1024 { size = kb*1024 }
            }
            let entries = [JunkCLIPreview.Entry(path, bytes: size)]
            return make(size == nil ? .unknown : .upperBound, size, entries,
                        L("pnpm 没有精确 prune dry-run；这里是 store 实际占用，不是可回收量。只调用 pnpm 自身清理，保留被使用的包，不直接删除目录。", "pnpm has no exact prune dry-run; this is store allocation, not reclaimable space. Owner prune only; in-use packages are retained."), ["store","prune"], scope: scope, keys: [path])
        case .uvCachePrune, .bunCacheRemove, .goBuildCacheClean, .corepackCacheClean:
            let home = homeDirectory
            let environment = ProcessInfo.processInfo.environment
            let discovered: Result
            let operation: [String]
            switch tool {
            case .uvCachePrune:
                discovered = exec(["cache", "dir"], timeout: 8, env: ["UV_OFFLINE":"1"])
                operation = ["cache", "prune"]
            case .bunCacheRemove:
                discovered = exec(["pm", "cache"], timeout: 8)
                operation = ["pm", "cache", "rm"]
            case .goBuildCacheClean:
                discovered = exec(["env", "GOCACHE"], timeout: 8,
                    env: ["GOTOOLCHAIN":"local", "GOWORK":"off", "GOPROXY":"off", "GOSUMDB":"off", "GOFLAGS":""])
                operation = ["clean", "-cache"]
            case .corepackCacheClean:
                // Corepack has no cache-path command. Use its documented
                // COREPACK_HOME / XDG cache convention and pin it on execution.
                let r = exec(["--version"], timeout: 8)
                guard r.succeeded else { return failed(r, L("Corepack 不可用", "Corepack unavailable")) }
                let configured = environment["COREPACK_HOME"] ?? ((environment["XDG_CACHE_HOME"] ?? home + "/.cache") + "/node/corepack")
                discovered = .init(exitCode: 0, output: configured)
                operation = ["cache", "clean"]
            default: return .unavailable(L("未知缓存工具", "Unknown cache owner"))
            }
            guard discovered.succeeded,
                  let path = safeOwnerCachePath(discovered.output, tool: tool, home: home, environment: environment),
                  let identity = JunkCleanupScanner.captureFileIdentity(at: path), identity.isDirectory else {
                return .unavailable(L("无法确认已支持的物理缓存根；不会扫描或删除任意自定义路径", "No verified supported physical cache root; arbitrary custom paths are not scanned or deleted"))
            }
            let binding = cacheBinding(tool: tool, path: path)
            // Verify env pinning for owner engines that might ignore
            // their configuration (e.g. a shim or a wrapper).
            let bound: Result?
            switch tool {
            case .uvCachePrune: bound = exec(["cache","dir"], timeout: 8, env: binding)
            case .bunCacheRemove: bound = exec(["pm","cache"], timeout: 8, env: binding)
            case .goBuildCacheClean: bound = exec(["env","GOCACHE"], timeout: 8, env: binding)
            default: bound = nil
            }
            if let bound, !bound.succeeded || safeOwnerCachePath(bound.output, tool: tool, home: home, environment: environment) != path {
                return .unavailable(L("工具未遵守已验证缓存根，拒绝执行", "Owner tool did not honor the verified cache root; execution refused"))
            }
            let scope = executableScope + "|" + path + "|\(identity.dev):\(identity.ino)"
            let size = measureStore ? JunkScopedCleanupRules.allocatedBytes(path, control: control, run: run) : nil
            if size == 0 { return make(.empty, 0, [], L("缓存为空", "Cache empty"), operation, scope: scope, context: path, keys: [path]) }
            return make(size == nil ? .unknown : .upperBound, size, [.init(path, bytes: size)],
                L("工具没有精确 dry-run：这里仅展示缓存占用上限。按原生命令清理已验证的缓存根；实际回收量未知，执行前重新验证路径、工具和 inode。",
                  "Owner tool has no exact dry-run: allocation upper bound only. Runs its native command in the verified cache root; actual reclamation is unknown. Tool, path and inode revalidated before execution."),
                operation, scope: scope, context: path, keys: [path])
        case .simulatorDeleteUnavailable, .simulatorRuntimeInventory:
            // Bind xcrun to the normal local device set. No boot, shutdown,
            // download, installation or privilege escalation is attempted.
            let path = homeDirectory + "/Library/Developer/CoreSimulator/Devices"
            guard JunkScopedCleanupRules.physical(path, inside: homeDirectory),
                  let identity = JunkCleanupScanner.captureFileIdentity(at: path),
                  identity.isDirectory, resolved == "/usr/bin/xcrun" else {
                return .unavailable(L("无法确认本机模拟器设备集", "Could not verify local simulator device set"))
            }
            let selection = exec(["-p"], timeout: 5, executable: "/usr/bin/xcode-select")
            let developer = selection.output
            let suffix = "/Contents/Developer"
            guard selection.succeeded, developer.hasPrefix("/Applications/"), developer.hasSuffix(suffix),
                  !developer.contains("\n"), !developer.contains("\r"), !developer.contains("|"),
                  String(developer.dropLast(suffix.count)).hasSuffix(".app"),
                  JunkScopedCleanupRules.physical(developer),
                  (ProcessInfo.processInfo.environment["DEVELOPER_DIR"].map {
                      URL(fileURLWithPath: $0).standardizedFileURL.path == developer
                  } ?? true) else {
                return .unavailable(L("无法确认完整且固定的 Xcode 安装", "No verified fixed Xcode installation"))
            }
            let simctl = developer + "/usr/bin/simctl"
            var executableStat = stat()
            guard JunkScopedCleanupRules.physical(simctl, inside: developer, directory: false),
                  FileManager.default.isExecutableFile(atPath: simctl),
                  lstat(simctl, &executableStat) == 0, (executableStat.st_mode & S_IFMT) == S_IFREG else {
                return .unavailable(L("Xcode 的 simctl 实际工具不可用", "Xcode's actual simctl executable unavailable"))
            }
            let simctlIdentity = "\(executableStat.st_dev):\(executableStat.st_ino):\(executableStat.st_size):\(executableStat.st_mtimespec.tv_sec):\(executableStat.st_mtimespec.tv_nsec)"
            let prefix = ["--set",path]
            let scope = executableScope + "|" + path + "|\(identity.dev):\(identity.ino)|" + simctl + "|" + simctlIdentity
            func sim(_ args: [String], timeout: Int = 12) -> Result {
                exec(prefix + args, timeout: timeout, env: ["DEVELOPER_DIR":developer], executable: simctl)
            }
            if tool == .simulatorRuntimeInventory {
                let r = sim(["list","runtimes","--json"])
                guard r.succeeded, let data = r.output.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
                      let runtimes = obj["runtimes"] as? [[String:Any]] else {
                    return .unavailable(L("Xcode 未提供完整 Runtime 清单；没有执行任何操作", "Xcode did not provide a complete runtime list; no action taken"))
                }
                var entries: [JunkCLIPreview.Entry] = []
                for runtime in runtimes {
                    guard let identifier = runtime["identifier"] as? String, let available = runtime["isAvailable"] as? Bool else {
                        return .unavailable(L("Runtime 状态未知", "Runtime availability unknown"))
                    }
                    let name = runtime["name"] as? String ?? identifier
                    entries.append(.init(name + " · " + (available ? L("可用", "Available") : L("不可用", "Unavailable")) + " · " + identifier))
                }
                let devices = sim(["list","devices","--json"])
                if devices.succeeded, let data = devices.output.data(using: .utf8),
                   let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
                   let groups = obj["devices"] as? [String:[[String:Any]]] {
                    for runtime in groups.keys.sorted() {
                        for row in groups[runtime] ?? [] {
                            guard let name = row["name"] as? String,
                                  let id = row["udid"] as? String, let uuid = UUID(uuidString: id),
                                  let available = row["isAvailable"] as? Bool else { continue }
                            let state = row["state"] as? String ?? L("状态未知", "Unknown state")
                            let actual = path + "/" + uuid.uuidString
                            let amount = measureStore && entries.count < 12 && JunkScopedCleanupRules.physical(actual, inside: path)
                                ? JunkScopedCleanupRules.allocatedBytes(actual, control: control, run: run) : nil
                            entries.append(.init(name + " · " + (available ? L("可用", "Available") : L("不可用", "Unavailable")) + " · " + state + " · " + runtime, bytes: amount))
                        }
                    }
                } else {
                    entries.append(.init(L("设备清单未返回（状态未知），请在 Xcode 查看", "Device list unavailable (unknown state); review in Xcode")))
                }
                return make(.readOnly, nil, entries, L("仅显示 Xcode 识别的 Runtime/设备状态。镜像、运行时及有效设备均由 Xcode 管理，不可直接删除。", "Shows Xcode's runtime/device availability. Images, runtimes and valid devices are owner-managed, never directly deleted."), [],
                            scope: scope, context: simctl)
            }
            let r = sim(["list","devices","--json"])
            guard r.succeeded, let ids = JunkScopedCleanupRules.unavailableSimulators(json: r.output) else {
                return .unavailable(L("Xcode 设备状态无法确认；不执行清理", "Xcode device availability unknown; no cleanup"))
            }
            if ids.isEmpty { return make(.empty, 0, [], L("没有已关机的不可用设备", "No shutdown unavailable devices"), [], scope: scope, context: simctl) }
            guard ids.count <= 128 else { return .unavailable(L("不可用设备数量过多，需在 Xcode 内管理", "Too many unavailable devices; manage in Xcode")) }
            var entries: [JunkCLIPreview.Entry] = []
            var identities: [String] = []
            var commandIDs: [String] = []
            for id in ids.sorted() {
                // CoreSimulator folders use the system UUID spelling.
                guard let uuid = UUID(uuidString: id) else { continue }
                let actual = [uuid.uuidString, id].map { path + "/" + $0 }.first(where: {
                    JunkScopedCleanupRules.physical($0, inside: path)
                })
                guard let actual, let device = JunkCleanupScanner.captureFileIdentity(at: actual), device.isDirectory else {
                    continue
                }
                commandIDs.append(uuid.uuidString)
                identities.append(uuid.uuidString + "|\(device.dev):\(device.ino)")
                let size = measureStore && entries.count < 12 ? JunkScopedCleanupRules.allocatedBytes(actual, control: control, run: run) : nil
                entries.append(.init(uuid.uuidString, bytes: size))
            }
            guard !entries.isEmpty else { return .unavailable(L("不可用设备目录身份无法确认", "Unavailable-device directory identities not verified")) }
            let total = sumKnown(entries)
            return make(total == nil ? .unknown : .upperBound, total, entries,
                L("仅处理 Xcode 明确标记不可用且已关机的设备 UUID，不删除任何可用设备或 Runtime。清理为设备管理命令，不能从废纸篓恢复；路径、状态、身份执行前重新确认。",
                  "Only device UUIDs marked unavailable and shutdown by Xcode; never usable devices or runtimes. Owner-managed device removal is irreversible; path, status and identity revalidated before executing."),
                prefix + ["delete"] + commandIDs, scope: scope, context: simctl, keys: identities.sorted())
        case .condaClean, .micromambaClean:
            let args = tool == .condaClean ? ["clean","--yes","--index-cache","--tarballs","--logfiles"] : ["clean","--yes","--index-cache","--tarballs"]
            let r = exec(args + ["--dry-run","--json"], timeout: 45)
            guard r.succeeded, let data = r.output.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any] else {
                return failed(r, L("无法确认工具 dry-run 内容", "Could not verify tool dry-run inventory"))
            }
            // Conda reports separate cache classes; never sum nested sizes
            // twice. Micromamba versions may only return action lists.
            var entries: [JunkCLIPreview.Entry] = []
            for key in ["tarballs","index_cache","logfiles"] {
                guard let result = obj[key] else { continue }
                if let dict = result as? [String:Any] {
                    if let total = jsonSize(dict["total_size"]) {
                        entries.append(.init(key, bytes: total))
                    } else if !dict.isEmpty {
                        entries.append(.init(key))
                    }
                } else if let list = result as? [Any], !list.isEmpty { entries.append(.init(key)) }
            }
            guard !entries.isEmpty else {
                return .unavailable(L("工具未提供可确认的清理清单，已禁用执行", "Tool did not provide a verifiable cleanup inventory; execution disabled"))
            }
            let total = sumKnown(entries)
            let normalized = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? r.output
            if total == 0 { return make(.empty, 0, entries, L("没有可清理缓存", "No cache to clean"), args, keys: [normalized]) }
            return make(total == nil ? .unknown : .estimate, total, entries,
                        L("官方 dry-run；仅对应缓存类别，不删除环境。", "Owner dry-run; only the specified cache classes, not environments."), args,
                        keys: [normalized])
        }
    }

    static func reclaimedBytes(_ output: String) -> Int64? {
        for line in output.components(separatedBy: .newlines).reversed() {
            if let range = line.range(of: "Total reclaimed space:") {
                return bytes(String(line[range.upperBound...]))
            }
            if line.hasPrefix("Total:") {
                return bytes(String(line.dropFirst("Total:".count)))
            }
            if let range = line.range(of: "This operation has freed approximately "),
               let end = line.range(of: " of disk space", range: range.upperBound..<line.endIndex) {
                return bytes(String(line[range.upperBound..<end.lowerBound]))
            }
        }
        return nil
    }

    static func execute(_ tool: JunkCLICleanupTool, binary: String, expected: JunkCLIPreview,
                        control: FileOperationCancellation,
                        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
                        currentProcessCommands: () -> [String] = JunkCleanupScanner.captureActiveProcessCommands,
                        run: Run = JunkCLICommandRunner.run) -> (success: Bool, summary: String, reportedBytes: Int64?, cancelled: Bool) {
        let fresh = inspect(tool, binary: binary, control: control, measureStore: false, homeDirectory: homeDirectory, run: run)
        guard !control.isCancelled, expected.authorizes(fresh) else {
            return (false, L("清理预览已失效或工具状态变化，请重新扫描确认。", "Preview expired or tool state changed; rescan and confirm.") + "\n" + fresh.explanation, nil, control.isCancelled)
        }
        let env: [String:String]
        var executionBinary = binary
        if tool == .podmanImagePrune { env = fresh.context.map { ["CONTAINER_CONNECTION":$0] } ?? [:] }
        else if [.uvCachePrune, .bunCacheRemove, .goBuildCacheClean, .corepackCacheClean].contains(tool),
                let path = fresh.context {
            let tokens: [String]
            switch tool {
            case .uvCachePrune: tokens = ["uv", "uvx"]
            case .bunCacheRemove: tokens = ["bun", "bunx"]
            case .goBuildCacheClean: tokens = ["go", "gopls"]
            case .corepackCacheClean: tokens = ["corepack", "pnpm", "pnpx", "yarn", "yarnpkg"]
            default: tokens = []
            }
            guard JunkScopedCleanupRules.ownerIsIdle(path, control: control, run: run),
                  let identity = JunkCleanupScanner.captureFileIdentity(at: path),
                  fresh.scope.hasSuffix("|" + path + "|\(identity.dev):\(identity.ino)"),
                  safeOwnerCachePath(path, tool: tool, home: homeDirectory) == path else {
                return (false, L("缓存仍被占用或状态未知，拒绝执行", "Cache in use or idle state unknown; execution refused"), nil, control.isCancelled)
            }
            let commands = currentProcessCommands()
            guard !control.isCancelled, !commands.isEmpty,
                  JunkCleanupScanner.RunningAppSnapshot(bundleIDs: [], lowerNames: [], displayNameByToken: [:])
                    .matchingRunningAppDisplayName(forTokens: tokens, activeProcessCommands: commands) == nil else {
                return (false, L("缓存工具正在运行或状态未知，拒绝执行", "Cache owner running or state unknown; execution refused"), nil, control.isCancelled)
            }
            env = cacheBinding(tool: tool, path: path)
        }
        else if tool == .simulatorDeleteUnavailable {
            guard let simctl = fresh.context, simctl.hasSuffix("/Contents/Developer/usr/bin/simctl") else {
                return (false, L("Xcode 工具身份未知", "Unknown Xcode executable identity"), nil, control.isCancelled)
            }
            let developer = String(simctl.dropLast("/usr/bin/simctl".count))
            var simctlStat = stat()
            guard JunkScopedCleanupRules.physical(simctl, inside: developer, directory: false),
                  lstat(simctl, &simctlStat) == 0, (simctlStat.st_mode & S_IFMT) == S_IFREG,
                  fresh.scope.hasSuffix("|" + simctl + "|\(simctlStat.st_dev):\(simctlStat.st_ino):\(simctlStat.st_size):\(simctlStat.st_mtimespec.tv_sec):\(simctlStat.st_mtimespec.tv_nsec)") else {
                return (false, L("Xcode 工具已变更", "Xcode executable changed"), nil, control.isCancelled)
            }
            let commands = currentProcessCommands()
            guard !commands.isEmpty, !control.isCancelled,
                JunkCleanupScanner.RunningAppSnapshot.capture().matchingRunningAppDisplayName(
                    forTokens: ["xcode", "xcodebuild", "simulator", "swift-frontend"],
                    activeProcessCommands: commands) == nil else {
                return (false, L("Xcode 或模拟器正在运行，拒绝执行", "Xcode or Simulator is active; execution refused"), nil, control.isCancelled)
            }
            executionBinary = simctl
            env = ["DEVELOPER_DIR":developer]
        } else { env = fresh.context.map { ["DOCKER_CONTEXT":$0,"BUILDX_BUILDER":$0] } ?? [:] }
        let r = run(executionBinary, fresh.command, env, 120, control)
        return (r.succeeded, r.output.isEmpty ? (r.succeeded ? "OK" : L("命令失败", "Command failed")) : r.output,
                r.succeeded && tool != .podmanImagePrune ? reclaimedBytes(r.output) : nil, r.exitCode == -2 || control.isCancelled)
    }
}

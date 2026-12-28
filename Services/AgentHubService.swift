import AppKit
import Foundation

// MARK: - Agent Hub Models

enum AgentProduct: String, CaseIterable, Sendable {
    case sharedHub
    case claude
    case codex
    case cursor
    case gemini
    case antigravity

    var displayName: String {
        switch self {
        case .sharedHub:   return L("统一中心 (~/.agents)", "Hub (~/.agents)")
        case .claude:      return "Claude Code"
        case .codex:       return "OpenAI Codex"
        case .cursor:      return "Cursor"
        case .gemini:      return "Gemini CLI"
        case .antigravity: return "Antigravity"
        }
    }

    var shortBadge: String {
        switch self {
        case .sharedHub:   return "~/.agents"
        case .claude:      return "Claude"
        case .codex:       return "Codex"
        case .cursor:      return "Cursor"
        case .gemini:      return "Gemini"
        case .antigravity: return "Antigravity"
        }
    }

    var tintColor: NSColor {
        switch self {
        case .sharedHub:   return .controlAccentColor
        case .claude:      return NSColor(calibratedRed: 0.85, green: 0.45, blue: 0.25, alpha: 1)
        case .codex:       return NSColor(calibratedRed: 0.12, green: 0.68, blue: 0.50, alpha: 1)
        case .cursor:      return NSColor(calibratedRed: 0.24, green: 0.52, blue: 0.96, alpha: 1)
        case .gemini:      return NSColor(calibratedRed: 0.56, green: 0.36, blue: 0.94, alpha: 1)
        case .antigravity: return NSColor(calibratedRed: 0.14, green: 0.62, blue: 0.96, alpha: 1)
        }
    }
}

struct AgentPromptEntry: Identifiable, Sendable {
    let id: String
    let product: AgentProduct
    let timestamp: Date
    let projectName: String
    let promptText: String
    let sourceFileURL: URL
}

struct AgentSkillItem: Identifiable, Sendable {
    let id: String
    let name: String
    let product: AgentProduct
    let description: String
    let directoryURL: URL
    let skillFileURL: URL?
    let isSymlink: Bool
    let symlinkDestination: String?
    let isLinkedToHub: Bool
}

struct AgentRuleFileItem: Identifiable, Sendable {
    let id: String
    let product: AgentProduct
    let fileName: String
    let fileURL: URL
    let exists: Bool
    let isSymlink: Bool
    let symlinkDestination: String?
    let isLinkedToHub: Bool
    let byteCount: Int64
    let modifiedAt: Date?
}

struct AgentMCPServerItem: Identifiable, Sendable {
    let id: String
    let name: String
    let product: AgentProduct
    let commandOrURL: String
    let argsSummary: String
    let configFileURL: URL
    let isConfigSymlinkedToHub: Bool
    let rawJSONPreview: String
}

struct AgentArtifactItem: Identifiable, Sendable {
    let id: String
    let product: AgentProduct
    let title: String
    let relativeContext: String
    let fileURL: URL
    let fileExtension: String
    let byteCount: Int64
    let modifiedAt: Date
    let isImage: Bool
}

struct AgentHubBrokenSymlink: Identifiable, Sendable {
    let id: String
    let product: AgentProduct
    let category: String
    let path: URL
    let destination: String
}

struct AgentProductHealth: Identifiable, Sendable {
    var id: String { product.rawValue }
    let product: AgentProduct
    let skillsLinked: Int
    let skillsTotal: Int
    let rulesLinked: Int
    let rulesTotal: Int
    let mcpLinked: Int
    let mcpTotal: Int
    let brokenSymlinks: [AgentHubBrokenSymlink]

    var totalTracked: Int { skillsTotal + rulesTotal + mcpTotal }
    var totalLinked: Int { skillsLinked + rulesLinked + mcpLinked }
    var ununifiedCount: Int { max(0, totalTracked - totalLinked) }
    var issueCount: Int { brokenSymlinks.count }
    var coverageFraction: Double {
        guard totalTracked > 0 else { return 1.0 }
        return Double(totalLinked) / Double(totalTracked)
    }
}

struct AgentHubHealthReport: Sendable {
    let products: [AgentProductHealth]
    let brokenSymlinks: [AgentHubBrokenSymlink]
    let scannedAt: Date

    var totalTracked: Int { products.reduce(0) { $0 + $1.totalTracked } }
    var totalLinked: Int { products.reduce(0) { $0 + $1.totalLinked } }
    var totalUnunified: Int { products.reduce(0) { $0 + $1.ununifiedCount } }
    var totalIssues: Int { brokenSymlinks.count }
    var overallCoverage: Double {
        guard totalTracked > 0 else { return 1.0 }
        return Double(totalLinked) / Double(totalTracked)
    }
}

// MARK: - On-Demand Local AI Agent Hub Service

/// Pure on-demand local inspector & `~/.agents` symlink unifier for Claude Code,
/// OpenAI Codex, Cursor, Gemini CLI, and Antigravity.
/// Zero background timers and streaming 64 KB reads keep idle memory at 0 MB.
enum AgentHubService {
    static var homeURL: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var hubRootURL: URL { homeURL.appendingPathComponent(".agents", isDirectory: true) }
    static var hubSkillsURL: URL { hubRootURL.appendingPathComponent("skills", isDirectory: true) }
    static var hubMCPFileURL: URL { hubRootURL.appendingPathComponent("mcp.json") }
    static var hubAgentsRuleURL: URL { hubRootURL.appendingPathComponent("AGENTS.md") }
    static var hubArtifactsURL: URL { hubRootURL.appendingPathComponent("artifacts", isDirectory: true) }

    // MARK: - 1. On-Demand User Prompt & Conversation Log Extraction

    private struct CachedPromptFile: Sendable {
        let modTime: TimeInterval
        let fileSize: Int64
        let entries: [AgentPromptEntry]
        let cost: Int
    }

    private static let promptCacheByteBudget = 8 * 1024 * 1024
    private static let promptCacheLock = NSLock()
    private nonisolated(unsafe) static var promptFileCache: [String: CachedPromptFile] = [:]

    static func clearPromptCache() {
        promptCacheLock.lock()
        promptFileCache.removeAll()
        promptCacheLock.unlock()
    }

    private static func cachedPromptEntries(path: String, modTime: TimeInterval, fileSize: Int64) -> [AgentPromptEntry]? {
        promptCacheLock.lock()
        defer { promptCacheLock.unlock() }
        guard let cached = promptFileCache[path],
              cached.modTime == modTime,
              cached.fileSize == fileSize else {
            return nil
        }
        return cached.entries
    }

    private static func storeCachedPromptEntries(path: String, modTime: TimeInterval, fileSize: Int64, entries: [AgentPromptEntry]) {
        let cost = entries.reduce(0) { $0 + $1.promptText.utf8.count + 256 }
        guard cost <= promptCacheByteBudget, !Task.isCancelled else { return }
        promptCacheLock.lock()
        let existingCost = promptFileCache[path]?.cost ?? 0
        if promptFileCache.values.reduce(0, { $0 + $1.cost }) - existingCost + cost > promptCacheByteBudget {
            promptFileCache.removeAll(keepingCapacity: false)
        }
        promptFileCache[path] = CachedPromptFile(modTime: modTime, fileSize: fileSize, entries: entries, cost: cost)
        promptCacheLock.unlock()
    }

    private static func prunePromptCache(keeping activePaths: Set<String>) {
        promptCacheLock.lock()
        promptFileCache = promptFileCache.filter { activePaths.contains($0.key) }
        promptCacheLock.unlock()
    }

    static func scanUserPrompts(maxPerProduct: Int = 250) async -> [AgentPromptEntry] {
        await withTaskGroup(of: (entries: [AgentPromptEntry], activePaths: Set<String>).self) { group in
            group.addTask(priority: .userInitiated) { scanClaudeUserPrompts(limit: maxPerProduct) }
            group.addTask(priority: .userInitiated) { scanCodexUserPrompts(limit: maxPerProduct) }
            group.addTask(priority: .userInitiated) { scanGeminiUserPrompts(limit: maxPerProduct) }
            group.addTask(priority: .userInitiated) { scanAntigravityTaskSummaries(limit: maxPerProduct) }
            var all: [AgentPromptEntry] = []
            var activePaths: Set<String> = []
            for await part in group {
                if Task.isCancelled { group.cancelAll(); continue }
                all.append(contentsOf: part.entries)
                activePaths.formUnion(part.activePaths)
            }
            if !Task.isCancelled { prunePromptCache(keeping: activePaths) }
            return all.sorted { $0.timestamp > $1.timestamp }
        }
    }

    private static func scanClaudeUserPrompts(limit: Int) -> (entries: [AgentPromptEntry], activePaths: Set<String>) {
        let projectsDir = homeURL.appendingPathComponent(".claude/projects", isDirectory: true)
        let files = recentFiles(in: projectsDir, extensions: ["jsonl"], maxCount: 60)
        guard !files.isEmpty else { return ([], []) }

        let activePaths = Set(files.map { $0.url.path })
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        let typeUserCompact = Data("\"type\":\"user\"".utf8)
        let typeUserSpaced = Data("\"type\": \"user\"".utf8)
        let roleUserCompact = Data("\"role\":\"user\"".utf8)
        let roleUserSpaced = Data("\"role\": \"user\"".utf8)
        let isMetaCompact = Data("\"isMeta\":true".utf8)
        let isMetaSpaced = Data("\"isMeta\": true".utf8)
        let toolResultNeedle = Data("\"tool_result\"".utf8)
        let typeTextCompact = Data("\"type\":\"text\"".utf8)
        let typeTextSpaced = Data("\"type\": \"text\"".utf8)

        var results: [AgentPromptEntry] = []

        for file in files {
            if Task.isCancelled || results.count >= limit { break }
            let fileURL = file.url
            let path = fileURL.path
            let modTime = file.modDate.timeIntervalSinceReferenceDate

            if let cached = cachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize) {
                let remaining = limit - results.count
                results.append(contentsOf: cached.prefix(remaining))
                continue
            }

            let project = prettifyClaudeProjectName(fileURL.deletingLastPathComponent().lastPathComponent)
            var fileEntries: [AgentPromptEntry] = []

            streamLines(url: fileURL, maxBytesToScan: 1_536 * 1024) { lineData in
                let hasUser = lineData.range(of: typeUserCompact) != nil
                    || lineData.range(of: typeUserSpaced) != nil
                    || lineData.range(of: roleUserCompact) != nil
                    || lineData.range(of: roleUserSpaced) != nil
                guard hasUser else { return true }
                if lineData.range(of: isMetaCompact) != nil || lineData.range(of: isMetaSpaced) != nil {
                    return true
                }
                if lineData.range(of: toolResultNeedle) != nil
                    && lineData.range(of: typeTextCompact) == nil
                    && lineData.range(of: typeTextSpaced) == nil {
                    return true
                }
                guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    return true
                }
                let typeStr = obj["type"] as? String
                let msg = obj["message"] as? [String: Any]
                let role = msg?["role"] as? String
                guard typeStr == "user" || role == "user" else { return true }
                if (obj["isMeta"] as? Bool) == true { return true }

                guard let text = extractClaudeUserText(from: msg?["content"] ?? obj["content"]),
                      !text.isEmpty,
                      !isSystemNoisePrompt(text) else {
                    return true
                }
                let ts = (obj["timestamp"] as? String).flatMap { isoFrac.date(from: $0) ?? isoPlain.date(from: $0) } ?? file.modDate
                let id = "claude_\(fileURL.lastPathComponent)_\(fileEntries.count)"
                fileEntries.append(AgentPromptEntry(
                    id: id,
                    product: .claude,
                    timestamp: ts,
                    projectName: project,
                    promptText: text,
                    sourceFileURL: fileURL
                ))
                return true
            }
            storeCachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize, entries: fileEntries)
            let remaining = limit - results.count
            results.append(contentsOf: fileEntries.prefix(remaining))
        }
        return (results, activePaths)
    }

    private static func extractClaudeUserText(from raw: Any?) -> String? {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let blocks = raw as? [[String: Any]] {
            var texts: [String] = []
            for block in blocks {
                let kind = (block["type"] as? String) ?? ""
                if kind == "tool_result" { continue }
                if let t = block["text"] as? String {
                    let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { texts.append(trimmed) }
                }
            }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func scanCodexUserPrompts(limit: Int) -> (entries: [AgentPromptEntry], activePaths: Set<String>) {
        let sessionsDir = homeURL.appendingPathComponent(".codex/sessions", isDirectory: true)
        let files = recentFiles(in: sessionsDir, extensions: ["jsonl"], maxCount: 60)
        guard !files.isEmpty else { return ([], []) }

        let activePaths = Set(files.map { $0.url.path })
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        let userMsgNeedle = Data("user_message".utf8)
        let roleUserCompact = Data("\"role\":\"user\"".utf8)
        let roleUserSpaced = Data("\"role\": \"user\"".utf8)
        var results: [AgentPromptEntry] = []

        for file in files {
            if Task.isCancelled || results.count >= limit { break }
            let fileURL = file.url
            let path = fileURL.path
            let modTime = file.modDate.timeIntervalSinceReferenceDate

            if let cached = cachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize) {
                let remaining = limit - results.count
                results.append(contentsOf: cached.prefix(remaining))
                continue
            }

            let sessionTitle = fileURL.deletingPathExtension().lastPathComponent
            var fileEntries: [AgentPromptEntry] = []

            streamLines(url: fileURL, maxBytesToScan: 1_536 * 1024) { lineData in
                let hasUser = lineData.range(of: userMsgNeedle) != nil
                    || lineData.range(of: roleUserCompact) != nil
                    || lineData.range(of: roleUserSpaced) != nil
                guard hasUser,
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    return true
                }
                let payload = (obj["payload"] as? [String: Any]) ?? obj
                var extracted: String?
                if (payload["type"] as? String) == "user_message",
                   let msg = payload["message"] as? String {
                    extracted = msg
                } else if (payload["role"] as? String) == "user" {
                    if let content = payload["content"] as? [[String: Any]] {
                        let parts = content.compactMap { ($0["text"] as? String) ?? ($0["input_text"] as? String) }
                        extracted = parts.joined(separator: "\n")
                    } else if let s = payload["content"] as? String {
                        extracted = s
                    }
                }
                guard let text = extracted?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty,
                      !isSystemNoisePrompt(text) else {
                    return true
                }
                let ts = (obj["timestamp"] as? String).flatMap { isoFrac.date(from: $0) ?? isoPlain.date(from: $0) } ?? file.modDate
                fileEntries.append(AgentPromptEntry(
                    id: "codex_\(fileURL.lastPathComponent)_\(fileEntries.count)",
                    product: .codex,
                    timestamp: ts,
                    projectName: sessionTitle,
                    promptText: text,
                    sourceFileURL: fileURL
                ))
                return true
            }
            storeCachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize, entries: fileEntries)
            let remaining = limit - results.count
            results.append(contentsOf: fileEntries.prefix(remaining))
        }
        return (results, activePaths)
    }

    private static func scanGeminiUserPrompts(limit: Int) -> (entries: [AgentPromptEntry], activePaths: Set<String>) {
        let tmpDir = homeURL.appendingPathComponent(".gemini/tmp", isDirectory: true)
        let files = recentFiles(in: tmpDir, extensions: ["json", "jsonl"], maxCount: 40)
        guard !files.isEmpty else { return ([], []) }

        let activePaths = Set(files.map { $0.url.path })
        var results: [AgentPromptEntry] = []
        for file in files {
            if Task.isCancelled || results.count >= limit { break }
            let fileURL = file.url
            let path = fileURL.path
            let modTime = file.modDate.timeIntervalSinceReferenceDate

            if let cached = cachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize) {
                let remaining = limit - results.count
                results.append(contentsOf: cached.prefix(remaining))
                continue
            }

            guard file.fileSize <= 2 * 1024 * 1024,
                  let data = try? Data(contentsOf: fileURL),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                storeCachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize, entries: [])
                continue
            }
            var fileEntries: [AgentPromptEntry] = []
            if let messages = obj["messages"] as? [[String: Any]] {
                for m in messages where (m["type"] as? String) == "user" || (m["role"] as? String) == "user" {
                    if let text = (m["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty, !isSystemNoisePrompt(text) {
                        fileEntries.append(AgentPromptEntry(
                            id: "gemini_\(fileURL.lastPathComponent)_\(fileEntries.count)",
                            product: .gemini,
                            timestamp: file.modDate,
                            projectName: fileURL.deletingLastPathComponent().lastPathComponent,
                            promptText: text,
                            sourceFileURL: fileURL
                        ))
                    }
                }
            }
            storeCachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize, entries: fileEntries)
            let remaining = limit - results.count
            results.append(contentsOf: fileEntries.prefix(remaining))
        }
        return (results, activePaths)
    }

    private static func scanAntigravityTaskSummaries(limit: Int) -> (entries: [AgentPromptEntry], activePaths: Set<String>) {
        let brainDir = homeURL.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        let files = recentFiles(in: brainDir, extensions: ["md"], maxCount: 40)
            .filter { $0.url.lastPathComponent.lowercased().contains("task") || $0.url.lastPathComponent.lowercased().contains("plan") }
        let activePaths = Set(files.map { $0.url.path })
        var results: [AgentPromptEntry] = []
        for file in files.prefix(limit) {
            if Task.isCancelled { break }
            let fileURL = file.url
            let path = fileURL.path
            let modTime = file.modDate.timeIntervalSinceReferenceDate

            if let cached = cachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize) {
                results.append(contentsOf: cached)
                continue
            }

            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                storeCachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize, entries: [])
                continue
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                storeCachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize, entries: [])
                continue
            }
            let preview = String(trimmed.prefix(1200))
            let entry = AgentPromptEntry(
                id: "ag_\(fileURL.deletingLastPathComponent().lastPathComponent)_\(fileURL.lastPathComponent)",
                product: .antigravity,
                timestamp: file.modDate,
                projectName: fileURL.deletingLastPathComponent().lastPathComponent,
                promptText: preview,
                sourceFileURL: fileURL
            )
            storeCachedPromptEntries(path: path, modTime: modTime, fileSize: file.fileSize, entries: [entry])
            results.append(entry)
        }
        return (results, activePaths)
    }

    static func exportPromptsMarkdown(_ entries: [AgentPromptEntry], to url: URL) throws {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines: [String] = [
            "# AI Agent User Prompts Export",
            "",
            "- Exported: \(df.string(from: Date()))",
            "- Count: \(entries.count)",
            ""
        ]
        for item in entries {
            lines.append("## [\(item.product.displayName)] \(item.projectName) · \(df.string(from: item.timestamp))")
            lines.append("")
            lines.append(item.promptText)
            lines.append("")
            lines.append("Source: `\(item.sourceFileURL.path)`")
            lines.append("")
        }
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - 2. Skills Discovery & ~/.agents/skills Symlink Unification

    static func skillDirectories() -> [(product: AgentProduct, url: URL)] {
        [
            (.sharedHub, hubSkillsURL),
            (.claude, homeURL.appendingPathComponent(".claude/skills", isDirectory: true)),
            (.codex, homeURL.appendingPathComponent(".codex/skills", isDirectory: true)),
            (.cursor, homeURL.appendingPathComponent(".cursor/skills", isDirectory: true)),
            (.gemini, homeURL.appendingPathComponent(".gemini/skills", isDirectory: true)),
            (.antigravity, homeURL.appendingPathComponent(".gemini/antigravity/skills", isDirectory: true))
        ]
    }

    private static func cancellableScan<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        let task = Task.detached(priority: .utility, operation: work)
        return await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
    }

    static func scanSkills() async -> [AgentSkillItem] {
        await cancellableScan {
            let fm = FileManager.default
            let hubPrefix = hubSkillsURL.standardizedFileURL.path
            var items: [AgentSkillItem] = []

            for (product, rootURL) in skillDirectories() {
                if Task.isCancelled { break }
                guard let children = try? fm.contentsOfDirectory(
                    at: rootURL,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                    if Task.isCancelled { break }
                    let symlinkDest = try? fm.destinationOfSymbolicLink(atPath: child.path)
                    let isSymlink = symlinkDest != nil
                    let resolvedURL = child.resolvingSymlinksInPath()
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDir), isDir.boolValue else { continue }

                    let skillMD = resolvedURL.appendingPathComponent("SKILL.md")
                    let hasSkillMD = fm.fileExists(atPath: skillMD.path)
                    let desc = hasSkillMD ? parseSkillDescription(from: skillMD) : L("目录型技能（未含 SKILL.md）", "Folder skill (no SKILL.md)")
                    let linkedToHub = isSymlink && resolvedURL.standardizedFileURL.path.hasPrefix(hubPrefix)

                    items.append(AgentSkillItem(
                        id: "\(product.rawValue)_\(child.lastPathComponent)",
                        name: child.lastPathComponent,
                        product: product,
                        description: desc,
                        directoryURL: child,
                        skillFileURL: hasSkillMD ? skillMD : nil,
                        isSymlink: isSymlink,
                        symlinkDestination: symlinkDest,
                        isLinkedToHub: linkedToHub
                    ))
                }
            }
            return items
        }
    }

    private struct PlannedHubLink {
        let url: URL
        let expected: AgentHubEntryStamp?
    }

    private static func validatedSkillName(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw AgentHubMutationError(message: L("无效技能名称", "Invalid skill name"))
        }
    }

    private static func backupSummary(_ tx: AgentHubMutation) -> String {
        guard !tx.backups.isEmpty else { return "" }
        let paths = tx.backups.map(\.path).joined(separator: " · ")
        return L("。原对象保留在唯一备份：\(paths)", ". Originals preserved in unique backups: \(paths)")
    }

    private static func conflict(_ existing: URL, reference: URL) -> AgentHubMutationError {
        AgentHubMutationError(message: L("同名内容冲突，未修改任何文件：\(existing.path) 与 \(reference.path)。请先手动合并或重命名。",
                                          "Conflicting same-named content; no files changed: \(existing.path) and \(reference.path). Merge or rename first."))
    }

    private static func preflightLink(at url: URL, hub: URL, compareWith reference: URL?, directory: Bool, root: URL) throws -> PlannedHubLink? {
        // Parent directories may themselves be symlinks into the hub.
        if AgentHubMutation.canonicalEntryPath(url) == AgentHubMutation.canonicalEntryPath(hub) { return nil }
        if AgentHubMutation.sameLink(url, target: hub) { return nil }
        // Existing hub symlinks must not resolve into the object being replaced.
        if try AgentHubMutation.stamp(hub) != nil {
            let resolvedHub = try AgentHubMutation.resolveExisting(hub, directory: directory).standardizedFileURL.path
            let canonicalDestination = AgentHubMutation.canonicalEntryPath(url)
            guard resolvedHub != canonicalDestination, !resolvedHub.hasPrefix(canonicalDestination + "/") else {
                throw AgentHubMutationError(message: L("统一中心实际指向将被替换的来源，不能建立循环软链：\(url.path)", "Hub resolves to the source being replaced; refusing a circular symlink: \(url.path)"))
            }
        }
        try AgentHubMutation.assertDestination(url, under: root)
        let expected = try AgentHubMutation.stamp(url)
        if expected != nil, let reference {
            let existing = try AgentHubMutation.resolveExisting(url, directory: directory)
            try AgentHubMutation.assertDestination(existing, under: root)
            guard try AgentHubMutation.equivalent(existing, reference) else { throw conflict(url, reference: hub) }
        }
        return PlannedHubLink(url: url, expected: expected)
    }

    /// The combined sync action preflights the selected source and every detected
    /// installation before copying or replacing anything. A conflict in another
    /// agent therefore cannot leave the selected skill half-unified.
    static func unifySkillToHub(_ skill: AgentSkillItem) throws -> String {
        try synchronizeSkill(skillName: skill.name, selectedSource: skill.product == .sharedHub ? nil : skill.directoryURL, allAgents: false, home: homeURL)
    }

    static func unifyAndLinkSkillToInstalledAgents(_ skill: AgentSkillItem) throws -> String {
        try synchronizeSkill(skillName: skill.name, selectedSource: skill.product == .sharedHub ? nil : skill.directoryURL, allAgents: true, home: homeURL)
    }

    static func linkHubSkillToInstalledAgents(skillName: String) throws -> String {
        try synchronizeSkill(skillName: skillName, selectedSource: nil, allAgents: true, home: homeURL)
    }

    static func synchronizeSkill(skillName: String, selectedSource: URL?, allAgents: Bool, home: URL) throws -> String {
        try validatedSkillName(skillName)
        let hub = home.appendingPathComponent(".agents/skills", isDirectory: true).appendingPathComponent(skillName, isDirectory: true)
        try AgentHubMutation.assertDestination(hub, under: home)
        let hubExists = try AgentHubMutation.stamp(hub) != nil
        let source = try selectedSource.map { try AgentHubMutation.resolveExisting($0, directory: true) }
        if let source { try AgentHubMutation.assertDestination(source, under: home) }
        let reference: URL
        if hubExists {
            reference = try AgentHubMutation.resolveExisting(hub, directory: true)
            try AgentHubMutation.assertDestination(reference, under: home)
            if let source, !(try AgentHubMutation.equivalent(source, reference)) {
                throw conflict(selectedSource ?? source, reference: hub)
            }
        } else {
            guard let source else { throw AgentHubMutationError(message: L("统一中心中未找到该技能", "Skill not found in hub")) }
            reference = source
        }
        var destinations: [URL] = []
        if let selectedSource { destinations.append(selectedSource) }
        if allAgents {
            let roots = [".claude", ".codex", ".cursor", ".gemini", ".gemini/antigravity"]
            for path in roots {
                let root = home.appendingPathComponent(path, isDirectory: true)
                guard try AgentHubMutation.stamp(root) != nil else { continue }
                _ = try AgentHubMutation.resolveExisting(root, directory: true)
                destinations.append(root.appendingPathComponent("skills", isDirectory: true).appendingPathComponent(skillName))
            }
        }
        var seen: Set<String> = []
        let links = try destinations.compactMap { url -> PlannedHubLink? in
            guard seen.insert(AgentHubMutation.canonicalEntryPath(url)).inserted else { return nil }
            return try preflightLink(at: url, hub: hub, compareWith: reference, directory: true, root: home)
        }
        return try AgentHubMutation.transaction(root: home) { tx in
            if !hubExists { try tx.installCopy(from: reference, at: hub) }
            for link in links { try tx.installLink(at: link.url, target: hub, expected: link.expected) }
            return L("「\(skillName)」统一中心已就绪，新增 \(links.count) 个软链", "Hub skill ‘\(skillName)’ ready; \(links.count) symlinks installed") + backupSummary(tx)
        }
    }

    private static func parseSkillDescription(from skillMD: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: skillMD),
              let data = try? handle.read(upToCount: 4096),
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("description:") {
                return line.dropFirst("description:".count)
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
            }
        }
        let nonEmpty = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty && $0 != "---" && !$0.hasPrefix("name:") })
        return nonEmpty ?? ""
    }

    // MARK: - 3. Instruction / Rule Files (CLAUDE.md / GEMINI.md / AGENTS.md)

    static func scanRuleFiles() async -> [AgentRuleFileItem] {
        await cancellableScan {
            let fm = FileManager.default
            let hubRulePath = hubAgentsRuleURL.standardizedFileURL.path

            let specs: [(AgentProduct, String, URL)] = [
                (.sharedHub, "AGENTS.md (统一全局指令)", hubAgentsRuleURL),
                (.claude, "CLAUDE.md", homeURL.appendingPathComponent(".claude/CLAUDE.md")),
                (.codex, "AGENTS.md", homeURL.appendingPathComponent(".codex/AGENTS.md")),
                (.gemini, "GEMINI.md", homeURL.appendingPathComponent(".gemini/GEMINI.md")),
                (.cursor, ".cursorrules", homeURL.appendingPathComponent(".cursorrules"))
            ]

            return specs.map { product, name, url in
                let symlinkDest = try? fm.destinationOfSymbolicLink(atPath: url.path)
                let isSymlink = symlinkDest != nil
                let resolved = url.resolvingSymlinksInPath()
                let exists = fm.fileExists(atPath: resolved.path)
                let attrs = exists ? (try? fm.attributesOfItem(atPath: resolved.path)) : nil
                let size = (attrs?[.size] as? Int64) ?? 0
                let mod = attrs?[.modificationDate] as? Date
                let linkedToHub = isSymlink && resolved.standardizedFileURL.path == hubRulePath

                return AgentRuleFileItem(
                    id: "\(product.rawValue)_\(url.lastPathComponent)",
                    product: product,
                    fileName: name,
                    fileURL: url,
                    exists: exists,
                    isSymlink: isSymlink,
                    symlinkDestination: symlinkDest,
                    isLinkedToHub: linkedToHub,
                    byteCount: size,
                    modifiedAt: mod
                )
            }
        }
    }

    static func symlinkRuleToHub(_ rule: AgentRuleFileItem) throws -> String {
        guard rule.product != .sharedHub else { return L("该文件已位于统一中心。", "Rule already resides in the hub.") }
        let hub = hubAgentsRuleURL
        try AgentHubMutation.assertDestination(hub, under: homeURL)
        let hubExists = try AgentHubMutation.stamp(hub) != nil
        let sourceExists = try AgentHubMutation.stamp(rule.fileURL) != nil
        let source = sourceExists ? try AgentHubMutation.resolveExisting(rule.fileURL, directory: false) : nil
        if let source { try AgentHubMutation.assertDestination(source, under: homeURL) }
        let reference = hubExists ? try AgentHubMutation.resolveExisting(hub, directory: false) : source
        if let reference { try AgentHubMutation.assertDestination(reference, under: homeURL) }
        if let source, let reference, !(try AgentHubMutation.equivalent(source, reference)) {
            throw conflict(rule.fileURL, reference: hub)
        }
        let link = try preflightLink(at: rule.fileURL, hub: hub, compareWith: reference, directory: false, root: homeURL)
        return try AgentHubMutation.transaction(root: homeURL) { tx in
            if !hubExists {
                if let source { try tx.installCopy(from: source, at: hub) }
                else { try tx.installData(Data("# Global AI Agent Instructions\n\n".utf8), at: hub, expected: nil) }
            }
            if let link { try tx.installLink(at: link.url, target: hub, expected: link.expected) }
            return L("已统一 \(rule.fileName) 至 ~/.agents/AGENTS.md", "Unified \(rule.fileName) with ~/.agents/AGENTS.md") + backupSummary(tx)
        }
    }

    // MARK: - 4. MCP Unified Management & ~/.agents/mcp.json Symlink

    static func scanMCPServers() async -> [AgentMCPServerItem] {
        await cancellableScan {
            let fm = FileManager.default
            let hubPath = hubMCPFileURL.standardizedFileURL.path
            var results: [AgentMCPServerItem] = []

            let jsonSources: [(AgentProduct, URL)] = [
                (.sharedHub, hubMCPFileURL),
                (.claude, homeURL.appendingPathComponent(".claude.json")),
                (.claude, homeURL.appendingPathComponent(".claude/settings.json")),
                (.cursor, homeURL.appendingPathComponent(".cursor/mcp.json")),
                (.gemini, homeURL.appendingPathComponent(".gemini/settings.json")),
                (.antigravity, homeURL.appendingPathComponent(".gemini/antigravity/mcp_config.json"))
            ]

            for (product, url) in jsonSources {
                if Task.isCancelled { break }
                let isLink = (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
                let resolved = url.resolvingSymlinksInPath()
                let linkedToHub = isLink && resolved.standardizedFileURL.path == hubPath
                guard let data = try? Data(contentsOf: resolved),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let servers = root["mcpServers"] as? [String: Any] else {
                    continue
                }
                for (name, val) in servers.sorted(by: { $0.key < $1.key }) {
                    let dict = val as? [String: Any] ?? [:]
                    let cmd = (dict["command"] as? String) ?? (dict["url"] as? String) ?? (dict["serverUrl"] as? String) ?? "—"
                    let args = (dict["args"] as? [String])?.joined(separator: " ") ?? ""
                    let pretty = prettyJSONString([name: val])
                    results.append(AgentMCPServerItem(
                        id: "\(product.rawValue)_\(url.lastPathComponent)_\(name)",
                        name: name,
                        product: product,
                        commandOrURL: cmd,
                        argsSummary: args,
                        configFileURL: url,
                        isConfigSymlinkedToHub: linkedToHub,
                        rawJSONPreview: pretty
                    ))
                }
            }

            // Codex TOML [mcp_servers.<name>]
            let codexToml = homeURL.appendingPathComponent(".codex/config.toml")
            if let text = try? String(contentsOf: codexToml, encoding: .utf8) {
                results.append(contentsOf: parseCodexTomlMCP(text: text, configURL: codexToml))
            }

            return results
        }
    }

    private static func parseCodexTomlMCP(text: String, configURL: URL) -> [AgentMCPServerItem] {
        var out: [AgentMCPServerItem] = []
        var currentName: String?
        var currentLines: [String] = []
        var currentCmd = "—"

        func flush() {
            guard let name = currentName else { return }
            out.append(AgentMCPServerItem(
                id: "codex_toml_\(name)",
                name: name,
                product: .codex,
                commandOrURL: currentCmd,
                argsSummary: "config.toml",
                configFileURL: configURL,
                isConfigSymlinkedToHub: false,
                rawJSONPreview: currentLines.joined(separator: "\n")
            ))
            currentName = nil
            currentLines = []
            currentCmd = "—"
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                flush()
                if line.hasPrefix("[mcp_servers.") {
                    let inner = line.dropFirst("[mcp_servers.".count).dropLast()
                    currentName = String(inner).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    currentLines = [line]
                }
            } else if currentName != nil {
                currentLines.append(line)
                if line.hasPrefix("command") || line.hasPrefix("url") {
                    if let eq = line.firstIndex(of: "=") {
                        currentCmd = String(line[line.index(after: eq)...])
                            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
                    }
                }
            }
        }
        flush()
        return out
    }

    /// Consolidating a hub never alters source files, and a standalone link is
    /// published only after its full configuration has been validated and merged.
    static func consolidateMCPToHub() throws -> String {
        try synchronizeMCP(linkStandalone: false, home: homeURL)
    }

    static func symlinkStandaloneMCPConfigsToHub() throws -> String {
        try synchronizeMCP(linkStandalone: true, home: homeURL)
    }

    static func synchronizeMCP(linkStandalone: Bool, home: URL) throws -> String {
        let hub = home.appendingPathComponent(".agents/mcp.json")
        try AgentHubMutation.assertDestination(hub, under: home)
        let hubStamp = try AgentHubMutation.stamp(hub)
        if let hubStamp, !hubStamp.isRegular {
            throw AgentHubMutationError(message: L("统一 MCP 配置不是普通文件，请先检查：\(hub.path)", "Hub MCP config is not a regular file; inspect it first: \(hub.path)"))
        }
        let hubSource = try hubStamp.map { _ in AgentHubMCPMergePlan.Source(url: hub, data: try Data(contentsOf: hub), mergeRootExtras: false) }
        let standalone = [home.appendingPathComponent(".cursor/mcp.json"),
                          home.appendingPathComponent(".gemini/antigravity/mcp_config.json")]
        let all = [home.appendingPathComponent(".claude.json"), home.appendingPathComponent(".claude/settings.json"),
                   home.appendingPathComponent(".gemini/settings.json")] + standalone
        let standalonePaths = Set(standalone.map(\.path))
        var sources: [AgentHubMCPMergePlan.Source] = []
        var observed: [(URL, AgentHubEntryStamp)] = []
        for file in all {
            guard let stamp = try AgentHubMutation.stamp(file) else { continue }
            let resolved = try AgentHubMutation.resolveExisting(file, directory: false)
            if resolved.standardizedFileURL.path == hub.standardizedFileURL.path { continue }
            try AgentHubMutation.assertDestination(resolved, under: home)
            guard let resolvedStamp = try AgentHubMutation.stamp(resolved) else { throw AgentHubMutationError(message: "Source disappeared: \(file.path)") }
            let data = try Data(contentsOf: resolved)
            guard try AgentHubMutation.stamp(file) == stamp, try AgentHubMutation.stamp(resolved) == resolvedStamp else {
                throw AgentHubMutationError(message: L("MCP 文件读取时已变化，请刷新：\(file.path)", "MCP file changed while reading: \(file.path)"))
            }
            sources.append(.init(url: file, data: data, mergeRootExtras: linkStandalone && standalonePaths.contains(file.path)))
            observed.append((file, stamp))
            observed.append((resolved, resolvedStamp))
        }
        let plan = try AgentHubMCPMergePlan.build(hub: hubSource, sources: sources)
        let links: [PlannedHubLink] = try linkStandalone ? standalone.compactMap { file in
            let parent = file.deletingLastPathComponent()
            guard try AgentHubMutation.stamp(parent) != nil else { return nil }
            _ = try AgentHubMutation.resolveExisting(parent, directory: true)
            let link = try preflightLink(at: file, hub: hub, compareWith: nil, directory: false, root: home)
            if let expected = link?.expected, !observed.contains(where: { $0.0 == file && $0.1 == expected }) {
                throw AgentHubMutationError(message: L("独立 MCP 配置在合并预检后出现或变化，请重试：\(file.path)", "Standalone MCP appeared or changed after merge preflight: \(file.path)"))
            }
            return link
        } : []
        return try AgentHubMutation.transaction(root: home) { tx in
            guard try AgentHubMutation.stamp(hub) == hubStamp else {
                throw AgentHubMutationError(message: L("统一 MCP 已变化，请刷新重试", "Hub MCP changed; refresh and retry"))
            }
            for (url, stamp) in observed {
                guard try AgentHubMutation.stamp(url) == stamp else {
                    throw AgentHubMutationError(message: L("MCP 来源已变化，请重试：\(url.path)", "MCP source changed; retry: \(url.path)"))
                }
            }
            if hubStamp == nil || plan.changed { try tx.installData(try plan.encoded, at: hub, expected: hubStamp) }
            for link in links { try tx.installLink(at: link.url, target: hub, expected: link.expected) }
            return L("统一 MCP：\(plan.serverCount) 个服务（新增 \(plan.addedCount)），新增 \(links.count) 个软链",
                     "Unified MCP: \(plan.serverCount) servers (\(plan.addedCount) added), \(links.count) new symlinks") + backupSummary(tx)
        }
    }

    /// Snapshot the actual editable target, resolving a supported link only to a
    /// regular file inside the user's home. Explicit saves alone create backups.
    static func editableTarget(_ url: URL, home: URL = AgentHubService.homeURL) throws -> (URL, AgentHubEntryStamp?) {
        let resolved: URL
        if try AgentHubMutation.stamp(url) != nil { resolved = try AgentHubMutation.resolveExisting(url, directory: false) }
        else { resolved = url }
        try AgentHubMutation.assertDestination(resolved, under: home)
        return (resolved, try AgentHubMutation.stamp(resolved))
    }

    static func saveEditableText(at url: URL, text: String, renderedText: String,
                                 expected: AgentHubEntryStamp?, validateMCP: Bool, home: URL = AgentHubService.homeURL) throws -> String {
        let (target, current) = try editableTarget(url, home: home)
        guard current == expected else {
            throw AgentHubMutationError(message: L("文件已被外部修改，请重新打开后再保存：\(url.path)", "File changed externally. Reopen before saving: \(url.path)"))
        }
        if current != nil {
            guard try String(contentsOf: target, encoding: .utf8) == renderedText else {
                throw AgentHubMutationError(message: L("文件内容已变化，请重新打开后再保存：\(url.path)", "File contents changed. Reopen before saving: \(url.path)"))
            }
            if text == renderedText { return L("内容未变化，无需保存", "No changes to save") }
        }
        let data = Data(text.utf8)
        if validateMCP { _ = try AgentHubMCPMergePlan.parse(data, at: target) }
        return try AgentHubMutation.transaction(root: home) { tx in
            try tx.installData(data, at: target, expected: expected)
            return L("已保存 \(url.lastPathComponent)", "Saved \(url.lastPathComponent)") + backupSummary(tx)
        }
    }

    // MARK: - 4.5 Read-only symlink coverage

    static let managedAgents: [AgentProduct] = [.claude, .codex, .cursor, .gemini, .antigravity]

    static func computeHealthReport(
        skills: [AgentSkillItem],
        rules: [AgentRuleFileItem],
        mcp: [AgentMCPServerItem],
        brokenSymlinks: [AgentHubBrokenSymlink] = [],
        scannedAt: Date = Date()
    ) -> AgentHubHealthReport {
        let productReports: [AgentProductHealth] = managedAgents.map { product in
            let pSkills = skills.filter { $0.product == product }
            let skillsTotal = pSkills.count
            let skillsLinked = pSkills.filter(\.isLinkedToHub).count

            let pRules = rules.filter { $0.product == product && $0.exists }
            let rulesTotal = pRules.count
            let rulesLinked = pRules.filter(\.isLinkedToHub).count

            let pMCP = mcp.filter { $0.product == product }
            var mcpByConfig: [String: Bool] = [:]
            for item in pMCP {
                let key = item.configFileURL.standardizedFileURL.path
                mcpByConfig[key] = (mcpByConfig[key] ?? false) || item.isConfigSymlinkedToHub
            }
            let mcpTotal = mcpByConfig.count
            let mcpLinked = mcpByConfig.values.filter { $0 }.count

            let pBroken = brokenSymlinks.filter { $0.product == product }
            return AgentProductHealth(
                product: product,
                skillsLinked: skillsLinked,
                skillsTotal: skillsTotal,
                rulesLinked: rulesLinked,
                rulesTotal: rulesTotal,
                mcpLinked: mcpLinked,
                mcpTotal: mcpTotal,
                brokenSymlinks: pBroken
            )
        }
        return AgentHubHealthReport(
            products: productReports,
            brokenSymlinks: brokenSymlinks,
            scannedAt: scannedAt
        )
    }

    static func scanBrokenSymlinks(home: URL = AgentHubService.homeURL) -> [AgentHubBrokenSymlink] {
        let fm = FileManager.default
        var broken: [AgentHubBrokenSymlink] = []

        func checkSymlink(_ url: URL, product: AgentProduct, category: String) {
            guard let dest = try? fm.destinationOfSymbolicLink(atPath: url.path) else { return }
            // stat follows the final link. Permission/IO errors do not prove
            // that a target is absent, so only classify confirmed missing targets.
            var st = stat()
            let result = url.path.withCString { fstatat(AT_FDCWD, $0, &st, 0) }
            let code = errno
            if result != 0 && (code == ENOENT || code == ENOTDIR) {
                broken.append(AgentHubBrokenSymlink(
                    id: "\(product.rawValue)_\(category)_\(url.path)",
                    product: product,
                    category: category,
                    path: url,
                    destination: dest
                ))
            }
        }

        let skillRoots: [(AgentProduct, String)] = [
            (.claude, ".claude/skills"),
            (.codex, ".codex/skills"),
            (.cursor, ".cursor/skills"),
            (.gemini, ".gemini/skills"),
            (.antigravity, ".gemini/antigravity/skills")
        ]
        for (product, rel) in skillRoots {
            if Task.isCancelled { break }
            let dir = home.appendingPathComponent(rel, isDirectory: true)
            checkSymlink(dir, product: product, category: "Skill")
            if let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
                for child in children {
                    if Task.isCancelled { break }
                    checkSymlink(child, product: product, category: "Skill")
                }
            }
        }

        let rulePaths: [(AgentProduct, String)] = [
            (.claude, ".claude/CLAUDE.md"),
            (.codex, ".codex/AGENTS.md"),
            (.gemini, ".gemini/GEMINI.md"),
            (.cursor, ".cursorrules")
        ]
        for (product, rel) in rulePaths {
            if Task.isCancelled { break }
            checkSymlink(home.appendingPathComponent(rel), product: product, category: "Rule")
        }

        let mcpPaths: [(AgentProduct, String)] = [
            (.claude, ".claude.json"),
            (.claude, ".claude/settings.json"),
            (.cursor, ".cursor/mcp.json"),
            (.gemini, ".gemini/settings.json"),
            (.antigravity, ".gemini/antigravity/mcp_config.json"),
            (.codex, ".codex/config.toml")
        ]
        for (product, rel) in mcpPaths {
            if Task.isCancelled { break }
            checkSymlink(home.appendingPathComponent(rel), product: product, category: "MCP")
        }
        return broken
    }

    static func scanHealthReport() async -> AgentHubHealthReport {
        async let skills = scanSkills()
        async let rules = scanRuleFiles()
        async let mcp = scanMCPServers()
        async let broken = cancellableScan { scanBrokenSymlinks() }
        return await computeHealthReport(skills: skills, rules: rules, mcp: mcp, brokenSymlinks: broken)
    }

    // Coverage is observational. Do not mass-rewrite independent Agent
    // configurations or remove links from a stale audit. Existing per-item
    // mutation paths have explicit intent, conflict checks and backups.

    // MARK: - 5. Agent Artifacts Explorer

    static func scanArtifacts(maxCount: Int = 200) async -> [AgentArtifactItem] {
        await cancellableScan {
            let roots: [(AgentProduct, URL)] = [
                (.antigravity, homeURL.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)),
                (.claude, homeURL.appendingPathComponent(".claude/plans", isDirectory: true)),
                (.claude, homeURL.appendingPathComponent(".claude/todos", isDirectory: true)),
                (.sharedHub, hubArtifactsURL)
            ]

            let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
            let allowedExts: Set<String> = ["md", "txt", "json", "html", "svg", "pdf", "png", "jpg", "jpeg", "webp", "gif"]
            let fm = FileManager.default
            var items: [AgentArtifactItem] = []

            for (product, root) in roots {
                if Task.isCancelled { break }
                guard fm.fileExists(atPath: root.path),
                      let enumerator = fm.enumerator(
                        at: root,
                        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                        options: [.skipsHiddenFiles]
                      ) else { continue }

                while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
                    let ext = url.pathExtension.lowercased()
                    guard allowedExts.contains(ext),
                          let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                          vals.isRegularFile == true else { continue }

                    let rel = url.deletingLastPathComponent().lastPathComponent
                    items.append(AgentArtifactItem(
                        id: "\(product.rawValue)_\(url.path)",
                        product: product,
                        title: url.lastPathComponent,
                        relativeContext: rel,
                        fileURL: url,
                        fileExtension: ext,
                        byteCount: Int64(vals.fileSize ?? 0),
                        modifiedAt: vals.contentModificationDate ?? .distantPast,
                        isImage: imageExts.contains(ext)
                    ))
                    if items.count > max(2, maxCount * 2) {
                        items = Array(items.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(maxCount))
                    }
                }
            }
            return Array(items.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(maxCount))
        }
    }

    // MARK: - Streaming & Utility Helpers

    private static func streamLines(url: URL, maxBytesToScan: Int, onLine: (Data) -> Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        let newlineByte: UInt8 = 0x0A
        var carry = Data()
        var totalRead = 0

        while !Task.isCancelled && totalRead < maxBytesToScan {
            let chunk: Data
            do {
                guard let next = try handle.read(upToCount: 65_536), !next.isEmpty else { break }
                chunk = next
            } catch {
                break
            }
            totalRead += chunk.count
            var start = chunk.startIndex
            while let nl = chunk[start...].firstIndex(of: newlineByte) {
                let shouldContinue: Bool = autoreleasepool {
                    if carry.isEmpty {
                        return (nl > start) ? onLine(chunk[start..<nl]) : true
                    } else {
                        carry.append(chunk[start..<nl])
                        let keepGoing = !carry.isEmpty ? onLine(carry) : true
                        carry.removeAll(keepingCapacity: true)
                        return keepGoing
                    }
                }
                if Task.isCancelled || !shouldContinue { return }
                start = chunk.index(after: nl)
            }
            if start < chunk.endIndex && carry.count < 2 * 1024 * 1024 {
                carry.append(chunk[start..<chunk.endIndex])
            }
        }
        if !Task.isCancelled && !carry.isEmpty {
            _ = onLine(carry)
        }
    }

    private static func recentFiles(in root: URL, extensions: Set<String>, maxCount: Int) -> [(url: URL, modDate: Date, fileSize: Int64)] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard fm.fileExists(atPath: root.path),
              let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
              ) else { return [] }

        var matched: [(url: URL, modDate: Date, fileSize: Int64)] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            guard extensions.contains(url.pathExtension.lowercased()),
                  let vals = try? url.resourceValues(forKeys: keys),
                  vals.isRegularFile == true else { continue }
            matched.append((url, vals.contentModificationDate ?? .distantPast, Int64(vals.fileSize ?? 0)))
            if matched.count > max(2, maxCount * 2) {
                matched = Array(matched.sorted { $0.modDate > $1.modDate }.prefix(maxCount))
            }
        }
        return Array(matched.sorted { $0.modDate > $1.modDate }.prefix(maxCount))
    }

    private static func prettifyClaudeProjectName(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let parts = cleaned.split(separator: "-")
        if parts.count >= 2 {
            return parts.suffix(2).joined(separator: "/")
        }
        return cleaned.isEmpty ? raw : cleaned
    }

    private static func isSystemNoisePrompt(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.hasPrefix("<command-name>") || lower.hasPrefix("<local-command") || lower.hasPrefix("<system-reminder>") {
            return true
        }
        if lower.hasPrefix("# agents.md") || lower.hasPrefix("<environment_context>") {
            return true
        }
        return false
    }

    private static func prettyJSONString(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }
}

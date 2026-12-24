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
    }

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
        promptCacheLock.lock()
        promptFileCache[path] = CachedPromptFile(modTime: modTime, fileSize: fileSize, entries: entries)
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
                all.append(contentsOf: part.entries)
                activePaths.formUnion(part.activePaths)
            }
            prunePromptCache(keeping: activePaths)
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
            if results.count >= limit { break }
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
            if results.count >= limit { break }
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
            if results.count >= limit { break }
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

    static func scanSkills() async -> [AgentSkillItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let hubPrefix = hubSkillsURL.standardizedFileURL.path
            var items: [AgentSkillItem] = []

            for (product, rootURL) in skillDirectories() {
                guard let children = try? fm.contentsOfDirectory(
                    at: rootURL,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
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
        }.value
    }

    /// Checks whether `linkURL` is a symlink resolving to `targetURL` (supports both absolute and relative targets).
    private static func isSymlink(_ linkURL: URL, pointingTo targetURL: URL) -> Bool {
        let fm = FileManager.default
        guard let rawDest = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) else { return false }
        let resolvedDest = URL(fileURLWithPath: rawDest, relativeTo: linkURL.deletingLastPathComponent()).standardizedFileURL
        return resolvedDest.path == targetURL.standardizedFileURL.path
    }

    /// Safely replaces an existing item at `url`: removes symlinks directly, or moves real files/directories to `<url>.bak`.
    @discardableResult
    private static func backupOrRemoveExisting(at url: URL) throws -> Bool {
        let fm = FileManager.default
        let isLink = (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
        guard isLink || fm.fileExists(atPath: url.path) else { return false }
        if isLink {
            try fm.removeItem(at: url)
            return false
        }
        let backup = url.appendingPathExtension("bak")
        if fm.fileExists(atPath: backup.path) || (try? fm.destinationOfSymbolicLink(atPath: backup.path)) != nil {
            try? fm.removeItem(at: backup)
        }
        try fm.moveItem(at: url, to: backup)
        return true
    }

    /// Moves/copies an agent's skill into `~/.agents/skills/<name>` and replaces the agent copy with a symlink.
    static func unifySkillToHub(_ skill: AgentSkillItem) throws -> String {
        guard skill.product != .sharedHub else {
            return L("该 Skill 已位于统一中心 ~/.agents/skills。", "Skill is already inside ~/.agents/skills.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: hubSkillsURL, withIntermediateDirectories: true)

        let hubTarget = hubSkillsURL.appendingPathComponent(skill.name, isDirectory: true)
        if isSymlink(skill.directoryURL, pointingTo: hubTarget) {
            return L("「\(skill.name)」已软链到 ~/.agents/skills。", "“\(skill.name)” is already symlinked to ~/.agents/skills.")
        }

        let hubAlreadyExisted = fm.fileExists(atPath: hubTarget.path)
        if !hubAlreadyExisted {
            let resolvedSource = skill.directoryURL.resolvingSymlinksInPath()
            try fm.copyItem(at: resolvedSource, to: hubTarget)
            // Source was just copied into hub, so replacing original with symlink is lossless.
            if fm.fileExists(atPath: skill.directoryURL.path) || (try? fm.destinationOfSymbolicLink(atPath: skill.directoryURL.path)) != nil {
                try fm.removeItem(at: skill.directoryURL)
            }
        } else {
            // Hub already had a same-named skill: back up local directory to .bak instead of deleting it.
            _ = try backupOrRemoveExisting(at: skill.directoryURL)
        }
        try fm.createSymbolicLink(atPath: skill.directoryURL.path, withDestinationPath: hubTarget.path)
        if hubAlreadyExisted && !skill.isSymlink {
            return L("~/.agents/skills 已存在同名「\(skill.name)」，原目录已备份为 .bak 并建立软连接。",
                     "Hub already contained “\(skill.name)”; backed up local copy to .bak and created symlink.")
        }
        return L("已将「\(skill.name)」归集至 ~/.agents/skills 并为 \(skill.product.shortBadge) 建立软连接。",
                 "Unified “\(skill.name)” into ~/.agents/skills and symlinked for \(skill.product.shortBadge).")
    }

    /// Links a hub skill (`~/.agents/skills/<name>`) into all detected agent skill folders.
    static func linkHubSkillToInstalledAgents(skillName: String) throws -> String {
        let fm = FileManager.default
        let hubTarget = hubSkillsURL.appendingPathComponent(skillName, isDirectory: true)
        guard fm.fileExists(atPath: hubTarget.path) else {
            throw NSError(domain: "AgentHub", code: 1, userInfo: [NSLocalizedDescriptionKey: L("~/.agents/skills 中未找到该技能", "Skill not found in ~/.agents/skills")])
        }

        let agentTargets: [(AgentProduct, URL, URL)] = [
            (.claude, homeURL.appendingPathComponent(".claude"), homeURL.appendingPathComponent(".claude/skills")),
            (.codex, homeURL.appendingPathComponent(".codex"), homeURL.appendingPathComponent(".codex/skills")),
            (.cursor, homeURL.appendingPathComponent(".cursor"), homeURL.appendingPathComponent(".cursor/skills")),
            (.gemini, homeURL.appendingPathComponent(".gemini"), homeURL.appendingPathComponent(".gemini/skills")),
            (.antigravity, homeURL.appendingPathComponent(".gemini/antigravity"), homeURL.appendingPathComponent(".gemini/antigravity/skills"))
        ]

        var linkedNames: [String] = []
        var backedUpAny = false
        for (prod, rootDir, skillsDir) in agentTargets {
            guard fm.fileExists(atPath: rootDir.path) else { continue }
            try fm.createDirectory(at: skillsDir, withIntermediateDirectories: true)
            let linkURL = skillsDir.appendingPathComponent(skillName)
            if isSymlink(linkURL, pointingTo: hubTarget) {
                continue
            }
            if try backupOrRemoveExisting(at: linkURL) {
                backedUpAny = true
            }
            try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: hubTarget.path)
            linkedNames.append(prod.shortBadge)
        }

        if linkedNames.isEmpty {
            return L("所有已安装 Agent 均已软链到 ~/.agents/skills/\(skillName)。", "All installed agents are already linked to \(skillName).")
        }
        let backupNote = backedUpAny ? L("（同名本地目录已备份为 .bak）", " (existing local copies backed up to .bak)") : ""
        return L("已将「\(skillName)」软链同步到：\(linkedNames.joined(separator: "、"))\(backupNote)。",
                 "Symlinked “\(skillName)” to: \(linkedNames.joined(separator: ", "))\(backupNote).")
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
        await Task.detached(priority: .userInitiated) {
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
        }.value
    }

    static func symlinkRuleToHub(_ rule: AgentRuleFileItem) throws -> String {
        guard rule.product != .sharedHub else {
            return L("此文件本身即为统一指令源 ~/.agents/AGENTS.md。", "This file is already the hub ~/.agents/AGENTS.md.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: hubRootURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: rule.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if !fm.fileExists(atPath: hubAgentsRuleURL.path) {
            if rule.exists, let content = try? String(contentsOf: rule.fileURL, encoding: .utf8) {
                try content.write(to: hubAgentsRuleURL, atomically: true, encoding: .utf8)
            } else {
                try "# Global AI Agent Instructions\n\n".write(to: hubAgentsRuleURL, atomically: true, encoding: .utf8)
            }
        }

        _ = try backupOrRemoveExisting(at: rule.fileURL)
        try fm.createSymbolicLink(atPath: rule.fileURL.path, withDestinationPath: hubAgentsRuleURL.path)
        return L("已将 \(rule.product.shortBadge) 的 \(rule.fileName) 软链到 ~/.agents/AGENTS.md（原文件已备份为 .bak）。",
                 "Symlinked \(rule.product.shortBadge) \(rule.fileName) to ~/.agents/AGENTS.md (.bak backup created).")
    }

    // MARK: - 4. MCP Unified Management & ~/.agents/mcp.json Symlink

    static func scanMCPServers() async -> [AgentMCPServerItem] {
        await Task.detached(priority: .userInitiated) {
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
        }.value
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

    /// Merges all discovered JSON `mcpServers` entries across agents into `~/.agents/mcp.json`.
    static func consolidateMCPToHub() throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: hubRootURL, withIntermediateDirectories: true)

        var merged: [String: Any] = [:]
        if let existingData = try? Data(contentsOf: hubMCPFileURL),
           let root = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any],
           let existingServers = root["mcpServers"] as? [String: Any] {
            merged = existingServers
        }

        let sources: [URL] = [
            homeURL.appendingPathComponent(".claude.json"),
            homeURL.appendingPathComponent(".claude/settings.json"),
            homeURL.appendingPathComponent(".cursor/mcp.json"),
            homeURL.appendingPathComponent(".gemini/settings.json"),
            homeURL.appendingPathComponent(".gemini/antigravity/mcp_config.json")
        ]

        var addedCount = 0
        for src in sources {
            let resolved = src.resolvingSymlinksInPath()
            guard let data = try? Data(contentsOf: resolved),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let servers = root["mcpServers"] as? [String: Any] else { continue }
            for (k, v) in servers {
                if merged[k] == nil {
                    merged[k] = v
                    addedCount += 1
                }
            }
        }

        let outObj: [String: Any] = ["mcpServers": merged]
        let outData = try JSONSerialization.data(withJSONObject: outObj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try outData.write(to: hubMCPFileURL, options: .atomic)
        return L("已汇总共 \(merged.count) 个 MCP 服务到 ~/.agents/mcp.json（新增 \(addedCount) 个）。",
                 "Consolidated \(merged.count) MCP servers into ~/.agents/mcp.json (\(addedCount) added).")
    }

    /// Symlinks standalone JSON MCP config files (Cursor / Antigravity) to `~/.agents/mcp.json` with `.bak` backup.
    static func symlinkStandaloneMCPConfigsToHub() throws -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: hubMCPFileURL.path) {
            _ = try consolidateMCPToHub()
        }

        let targets: [(String, URL, URL)] = [
            ("Cursor", homeURL.appendingPathComponent(".cursor"), homeURL.appendingPathComponent(".cursor/mcp.json")),
            ("Antigravity", homeURL.appendingPathComponent(".gemini/antigravity"), homeURL.appendingPathComponent(".gemini/antigravity/mcp_config.json"))
        ]

        var linked: [String] = []
        for (label, parentDir, fileURL) in targets {
            guard fm.fileExists(atPath: parentDir.path) else { continue }
            if isSymlink(fileURL, pointingTo: hubMCPFileURL) {
                continue
            }
            _ = try backupOrRemoveExisting(at: fileURL)
            try fm.createSymbolicLink(atPath: fileURL.path, withDestinationPath: hubMCPFileURL.path)
            linked.append(label)
        }

        if linked.isEmpty {
            return L("Cursor / Antigravity 的独立 MCP 配置均已软链到 ~/.agents/mcp.json。",
                     "Standalone Cursor / Antigravity MCP configs are already linked to ~/.agents/mcp.json.")
        }
        return L("已将 \(linked.joined(separator: "、")) 的 MCP 配置软链到 ~/.agents/mcp.json（原配置已备份 .bak）。",
                 "Symlinked \(linked.joined(separator: ", ")) MCP config to ~/.agents/mcp.json (.bak created).")
    }

    // MARK: - 5. Agent Artifacts Explorer

    static func scanArtifacts(maxCount: Int = 200) async -> [AgentArtifactItem] {
        await Task.detached(priority: .userInitiated) {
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
                guard fm.fileExists(atPath: root.path),
                      let enumerator = fm.enumerator(
                        at: root,
                        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                        options: [.skipsHiddenFiles]
                      ) else { continue }

                while let url = enumerator.nextObject() as? URL {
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
                }
            }
            return Array(items.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(maxCount))
        }.value
    }

    // MARK: - Streaming & Utility Helpers

    private static func streamLines(url: URL, maxBytesToScan: Int, onLine: (Data) -> Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        let newlineByte: UInt8 = 0x0A
        var carry = Data()
        var totalRead = 0

        while totalRead < maxBytesToScan {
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
                if !shouldContinue { return }
                start = chunk.index(after: nl)
            }
            if start < chunk.endIndex && carry.count < 2 * 1024 * 1024 {
                carry.append(chunk[start..<chunk.endIndex])
            }
        }
        if !carry.isEmpty {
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
            guard extensions.contains(url.pathExtension.lowercased()),
                  let vals = try? url.resourceValues(forKeys: keys),
                  vals.isRegularFile == true else { continue }
            matched.append((url, vals.contentModificationDate ?? .distantPast, Int64(vals.fileSize ?? 0)))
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

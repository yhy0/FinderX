import Foundation
import SQLite3
import Darwin

// MARK: - Provider Adapter Protocol

protocol LLMQuotaAdapter: Sendable {
    var provider: LLMProviderKind { get }
    func fetchSnapshot() async -> LLMProviderQuotaSnapshot
}

// MARK: - Unified Multi-LLM Quota Service

/// Aggregates local/on-device subscription quota & usage metrics across Claude Code,
/// OpenAI Codex, Cursor, Gemini CLI, and optional OpenRouter API keys.
///
/// Privacy invariant: reads only local session/state files (no passwords stored, no session
/// text uploaded). Only OpenRouter makes an HTTPS request, and only when the user explicitly
/// enters an OpenRouter API key.
@MainActor
final class LLMQuotaService {
    static let shared = LLMQuotaService()

    private var subscribers: [UUID: (LLMQuotaBundle) -> Void] = [:]
    private var refreshTimer: Timer?
    private var isRefreshing = false
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0
    private(set) var latestBundle = LLMQuotaBundle(providers: [], updatedAt: .distantPast, isRefreshing: false)

    private let adapters: [any LLMQuotaAdapter]

    private static let defaultAdapters: [any LLMQuotaAdapter] = [
        ClaudeQuotaAdapter(),
        CodexQuotaAdapter(),
        AntigravityQuotaAdapter(),
        CursorQuotaAdapter(),
        GeminiQuotaAdapter(),
        OpenRouterQuotaAdapter()
    ]

    private init() { adapters = Self.defaultAdapters }

    #if DEBUG
    /// An isolated service using fixture providers; no local user logs or network.
    init(adapters: [any LLMQuotaAdapter]) { self.adapters = adapters }
    #endif

    @discardableResult
    func subscribe(_ handler: @escaping (LLMQuotaBundle) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = handler
        handler(latestBundle)
        return id
    }

    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)
        if subscribers.isEmpty { stop() }
    }

    /// Strict on-demand policy: never run background log-scanning timers at app launch or idle.
    /// Quota & local log parsing is triggered explicitly only when the user clicks Refresh / Quota.
    func syncRunningState() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        refreshGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        if isRefreshing {
            isRefreshing = false
            latestBundle = LLMQuotaBundle(providers: latestBundle.providers, updatedAt: latestBundle.updatedAt, isRefreshing: false)
            publish()
        }
    }

    func refreshNow() {
        guard !isRefreshing else { return }
        refreshGeneration &+= 1
        let generation = refreshGeneration
        isRefreshing = true
        latestBundle = LLMQuotaBundle(
            providers: latestBundle.providers,
            updatedAt: latestBundle.updatedAt,
            isRefreshing: true
        )
        publish()

        let currentAdapters = adapters
        refreshTask = Task.detached(priority: .utility) {
            var results: [LLMProviderQuotaSnapshot] = []
            results.reserveCapacity(currentAdapters.count)
            await withTaskGroup(of: (Int, LLMProviderQuotaSnapshot).self) { group in
                // Bound simultaneous provider scans and network/parsing work.
                var next = 0
                for index in 0..<min(2, currentAdapters.count) {
                    let adapter = currentAdapters[index]
                    group.addTask { (index, await adapter.fetchSnapshot()) }
                    next += 1
                }
                var indexed: [(Int, LLMProviderQuotaSnapshot)] = []
                for await pair in group {
                    guard !Task.isCancelled else { group.cancelAll(); continue }
                    indexed.append(pair)
                    if next < currentAdapters.count {
                        let index = next, adapter = currentAdapters[next]
                        next += 1
                        group.addTask { (index, await adapter.fetchSnapshot()) }
                    }
                }
                results = indexed.sorted { $0.0 < $1.0 }.map(\.1)
            }

            guard !Task.isCancelled else { return }
            let finalResults = results
            await MainActor.run { [weak self] in
                guard let self, self.refreshGeneration == generation else { return }
                self.refreshTask = nil
                self.isRefreshing = false
                self.latestBundle = LLMQuotaBundle(
                    providers: finalResults,
                    updatedAt: Date(),
                    isRefreshing: false
                )
                self.publish()
            }
        }
    }

    private func publish() {
        for handler in subscribers.values {
            handler(latestBundle)
        }
    }

    // MARK: - Formatting Helpers

    nonisolated static func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000_000 {
            return String(format: "%.2fB", Double(count) / 1_000_000_000.0)
        } else if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    nonisolated static func formatUSD(_ amount: Double) -> String {
        if amount >= 100 {
            return String(format: "$%.0f", amount)
        } else if amount >= 10 {
            return String(format: "$%.1f", amount)
        }
        return String(format: "$%.2f", amount)
    }
}

// MARK: - 1. Claude Code Adapter (Local ~/.claude/projects JSONL)

private struct ClaudeQuotaAdapter: LLMQuotaAdapter {
    let provider: LLMProviderKind = .claude

    private struct TokenTotals {
        var input: Int = 0
        var output: Int = 0
        var cacheRead: Int = 0
        var cacheWrite: Int = 0
        var costUSD: Double = 0
        var earliestInWindow: Date?

        var totalTokens: Int { input + output + cacheRead + cacheWrite }
    }

    func fetchSnapshot() async -> LLMProviderQuotaSnapshot {
        let now = Date()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let claudeDir = home.appendingPathComponent(".claude")
        let projectsDir = claudeDir.appendingPathComponent("projects")

        guard FileManager.default.fileExists(atPath: claudeDir.path) else {
            return LLMProviderQuotaSnapshot(
                provider: .claude,
                status: .notConfigured,
                planBadge: L("未检测到", "Not Found"),
                windows: [],
                detailLine: L("未找到 ~/.claude 目录", "~/.claude not found"),
                sourceLabel: "Local JSONL",
                updatedAt: now
            )
        }

        let fiveHoursAgo = now.addingTimeInterval(-5 * 3600)
        let sevenDaysAgo = now.addingTimeInterval(-7 * 86400)

        var seenMessageIDs = Set<String>()
        var window5h = TokenTotals()
        var window7d = TokenTotals()

        let jsonlFiles = collectRecentJSONLFiles(in: projectsDir, modifiedAfter: sevenDaysAgo)
        for fileURL in jsonlFiles {
            if Task.isCancelled { break }
            parseClaudeJSONL(
                url: fileURL,
                fiveHoursAgo: fiveHoursAgo,
                sevenDaysAgo: sevenDaysAgo,
                seenMessageIDs: &seenMessageIDs,
                window5h: &window5h,
                window7d: &window7d
            )
        }

        // Reference soft caps for Pro/Max visual progress bar (configurable later)
        let fiveHourSoftCapUSD = 15.0
        let weeklySoftCapUSD = 140.0

        let reset5h = window5h.earliestInWindow?.addingTimeInterval(5 * 3600)
        let frac5h = min(1.0, window5h.costUSD / fiveHourSoftCapUSD)
        let frac7d = min(1.0, window7d.costUSD / weeklySoftCapUSD)

        let windows = [
            LLMQuotaWindow(
                title: L("5小时窗口", "5h Window"),
                usedFraction: window5h.totalTokens > 0 ? frac5h : 0,
                valueText: "\(LLMQuotaService.formatTokens(window5h.totalTokens)) · \(LLMQuotaService.formatUSD(window5h.costUSD))",
                resetDate: reset5h
            ),
            LLMQuotaWindow(
                title: L("7天累计", "7d Usage"),
                usedFraction: window7d.totalTokens > 0 ? frac7d : 0,
                valueText: "\(LLMQuotaService.formatTokens(window7d.totalTokens)) · \(LLMQuotaService.formatUSD(window7d.costUSD))",
                resetDate: nil
            )
        ]

        let hasUsage = window7d.totalTokens > 0
        let tokenSummary: LLMTokenUsageSummary? = hasUsage
            ? LLMTokenUsageSummary(
                inputTokens: window7d.input,
                outputTokens: window7d.output,
                cacheReadTokens: window7d.cacheRead,
                cacheWriteTokens: window7d.cacheWrite,
                estimatedCostUSD: window7d.costUSD
            )
            : nil
        return LLMProviderQuotaSnapshot(
            provider: .claude,
            status: hasUsage ? .active : .idleNoRecentUsage,
            planBadge: L("本地日志", "Local Logs"),
            windows: windows,
            detailLine: hasUsage
                ? L("近7天 \(seenMessageIDs.count) 次响应 · 缓存命中 \(LLMQuotaService.formatTokens(window7d.cacheRead))",
                    "\(seenMessageIDs.count) turns (7d) · Cache \(LLMQuotaService.formatTokens(window7d.cacheRead))")
                : L("近 7 天暂无 Claude Code 使用记录", "No Claude Code sessions in last 7 days"),
            sourceLabel: "~/.claude/projects",
            updatedAt: now,
            tokenUsage7d: tokenSummary
        )
    }

    private func parseClaudeJSONL(
        url: URL,
        fiveHoursAgo: Date,
        sevenDaysAgo: Date,
        seenMessageIDs: inout Set<String>,
        window5h: inout TokenTotals,
        window7d: inout TokenTotals
    ) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]
        let usageNeedle = Data("\"usage\"".utf8)
        let newlineByte: UInt8 = 0x0A
        var carry = Data()

        func processLine(_ lineData: Data) {
            guard lineData.range(of: usageNeedle) != nil,
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                return
            }
            guard let tsString = obj["timestamp"] as? String,
                  let ts = isoWithFrac.date(from: tsString) ?? isoPlain.date(from: tsString),
                  ts >= sevenDaysAgo else {
                return
            }
            let message = obj["message"] as? [String: Any]
            guard let usage = (message?["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any]) else {
                return
            }
            if let msgID = message?["id"] as? String, !msgID.isEmpty {
                if seenMessageIDs.contains(msgID) { return }
                seenMessageIDs.insert(msgID)
            }

            let input = (usage["input_tokens"] as? Int) ?? 0
            let output = (usage["output_tokens"] as? Int) ?? 0
            let cacheRead = (usage["cache_read_input_tokens"] as? Int) ?? 0
            let cacheWrite = (usage["cache_creation_input_tokens"] as? Int) ?? 0
            guard input + output + cacheRead + cacheWrite > 0 else { return }

            let model = (message?["model"] as? String) ?? ""
            let cost = estimateClaudeCostUSD(model: model, input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite)

            window7d.input += input
            window7d.output += output
            window7d.cacheRead += cacheRead
            window7d.cacheWrite += cacheWrite
            window7d.costUSD += cost

            if ts >= fiveHoursAgo {
                window5h.input += input
                window5h.output += output
                window5h.cacheRead += cacheRead
                window5h.cacheWrite += cacheWrite
                window5h.costUSD += cost
                if let existing = window5h.earliestInWindow {
                    if ts < existing { window5h.earliestInWindow = ts }
                } else {
                    window5h.earliestInWindow = ts
                }
            }
        }

        // Stream in 64 KB chunks so multi-hundred-MB Claude logs never spike RAM or peg CPU.
        while !Task.isCancelled {
            let chunk: Data
            do {
                guard let next = try handle.read(upToCount: 65_536), !next.isEmpty else { break }
                chunk = next
            } catch {
                break
            }
            var start = chunk.startIndex
            while let nl = chunk[start...].firstIndex(of: newlineByte) {
                if carry.isEmpty {
                    if nl > start {
                        autoreleasepool { processLine(chunk[start..<nl]) }
                    }
                } else {
                    carry.append(chunk[start..<nl])
                    if !carry.isEmpty {
                        autoreleasepool { processLine(carry) }
                        carry.removeAll(keepingCapacity: true)
                    }
                }
                if Task.isCancelled { break }
                start = chunk.index(after: nl)
            }
            if start < chunk.endIndex {
                if carry.count < 4 * 1024 * 1024 {
                    carry.append(chunk[start..<chunk.endIndex])
                }
            }
        }
        if !Task.isCancelled, !carry.isEmpty {
            autoreleasepool { processLine(carry) }
        }
    }

    private func estimateClaudeCostUSD(model: String, input: Int, output: Int, cacheRead: Int, cacheWrite: Int) -> Double {
        let lower = model.lowercased()
        let (inRate, outRate, crRate, cwRate): (Double, Double, Double, Double)
        if lower.contains("opus") {
            (inRate, outRate, crRate, cwRate) = (15.0, 75.0, 1.5, 18.75)
        } else if lower.contains("haiku") {
            (inRate, outRate, crRate, cwRate) = (0.8, 4.0, 0.08, 1.0)
        } else {
            // Sonnet default
            (inRate, outRate, crRate, cwRate) = (3.0, 15.0, 0.3, 3.75)
        }
        return (Double(input) * inRate + Double(output) * outRate + Double(cacheRead) * crRate + Double(cacheWrite) * cwRate) / 1_000_000.0
    }
}

// Timestamped token-count events, not file modification time or a full-session
// cumulative counter. A cache hit is already part of Codex input_tokens.
struct CodexLocalUsageSample {
    private(set) var input = 0
    private(set) var output = 0
    private(set) var cacheRead = 0
    private(set) var cacheWrite = 0
    private(set) var sessionCount = 0

    private struct Counts: Equatable {
        let input: Int
        let output: Int
        let read: Int
        let write: Int
        init(input: Int, output: Int, read: Int, write: Int) {
            self.input = input; self.output = output; self.read = read; self.write = write
        }
        func delta(from base: Counts) -> Counts? {
            let i = input - base.input, o = output - base.output
            let r = read - base.read, w = write - base.write
            guard i >= 0, o >= 0, r >= 0, w >= 0, r + w <= i else { return nil }
            return Counts(input: i, output: o, read: r, write: w)
        }
        init?(_ raw: [String: Any]) {
            func count(_ key: String) -> Int? {
                guard let n = raw[key] as? Int, n >= 0, n <= 1_000_000_000_000 else { return nil }
                return n
            }
            guard let input = count("input_tokens"), let output = count("output_tokens"),
                  let total = count("total_tokens"), total == input + output else { return nil }
            guard let read = raw["cached_input_tokens"] == nil ? 0 : count("cached_input_tokens"),
                  let write = raw["cache_write_input_tokens"] == nil ? 0 : count("cache_write_input_tokens"),
                  read + write <= input else { return nil }
            self.input = input; self.output = output; self.read = read; self.write = write
        }
    }

    private struct Anchor {
        let date: Date
        let total: Counts
        let last: Counts?
    }
    private var coveredRanges = Set<String>()
    private static let seekLimit = 18
    private static let regionBytes = 2_097_152

    /// A bounded cumulative delta between verified timestamps is much more useful
    /// than summing only the last few turns in multi-GB sessions. Never count a
    /// fork's inherited starting counter, or a pre-window cumulative total.
    mutating func scanFile(url: URL, tailLines: [Data], cutoff: Date, now: Date,
                           remainingBudget: inout Int) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        func date(_ raw: String) -> Date? { iso.date(from: raw) ?? plain.date(from: raw) }
        func anchors(_ lines: [Data]) -> [Anchor] {
            let needle = Data("\"token_count\"".utf8)
            var result: [Anchor] = []
            for line in lines {
                if Task.isCancelled { break }
                guard line.range(of: needle) != nil,
                      let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                      let payload = obj["payload"] as? [String: Any],
                      payload["type"] as? String == "token_count",
                      let stamp = obj["timestamp"] as? String,
                      let when = date(stamp), when <= now,
                      let info = payload["info"] as? [String: Any],
                      let raw = info["total_token_usage"] as? [String: Any],
                      let total = Counts(raw) else { continue }
                result.append(Anchor(date: when, total: total,
                                     last: (info["last_token_usage"] as? [String: Any]).flatMap(Counts.init)))
            }
            return result.sorted { $0.date < $1.date }
        }
        let tail = anchors(tailLines)
        guard let final = tail.last, final.date >= cutoff, remainingBudget > 0,
              let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size <= UInt64(Int.max) else { return }
        let length = Int(size)
        // Read at most the budget, drop a truncated leading line. At the
        // trailing edge JSON parsing simply rejects incomplete records.
        func slice(_ offset: Int, _ count: Int) -> (Data, Int)? {
            guard !Task.isCancelled, offset >= 0, offset < length, remainingBudget > 0 else { return nil }
            let requested = min(count, length - offset, remainingBudget)
            guard requested > 0 else { return nil }
            do {
                try handle.seek(toOffset: UInt64(offset))
                guard let data = try handle.read(upToCount: requested) else { return nil }
                remainingBudget -= data.count
                if offset == 0 { return (data, 0) }
                guard let newline = data.firstIndex(of: 0x0A) else { return nil }
                let skipped = data.distance(from: data.startIndex, to: newline) + 1
                return (Data(data.dropFirst(skipped)), offset + skipped)
            } catch { return nil }
        }
        func readAnchors(_ offset: Int, _ bytes: Int) -> [Anchor] {
            guard let (data, _) = slice(offset, bytes) else { return [] }
            return anchors(data.split(separator: 0x0A).map { Data($0) })
        }

        let head = readAnchors(0, 1_048_576)
        let first = head.first
        var baseline: Anchor?
        var baseCounts: Counts?
        // A file wholly inside the period: starting from its first recorded
        // counter excludes a predecessor's inherited/forked tokens. Include
        // first turn only if the counter proves it started at zero.
        if let first, first.date >= cutoff {
            baseline = first
            if first.last == first.total {
                baseCounts = Counts(input: 0, output: 0, read: 0, write: 0)
            } else {
                baseCounts = first.total
            }
        } else {
            let inTail = tail.first { $0.date >= cutoff }
            if let before = tail.last(where: { $0.date < cutoff }), inTail != nil {
                baseline = before; baseCounts = before.total
            } else if let first, first.date < cutoff {
                // Bounded seek on chronological JSONL timestamps: no full
                // traversal of multi-GB files. Search only the short header of
                // the next complete record (never inspect its message text).
                var low = 0, high = length
                var sawBefore = false, sawAfter = false
                let regex = try? NSRegularExpression(pattern: #"^\s*\{\s*"timestamp"\s*:\s*"([^"]+)""#)
                for _ in 0..<Self.seekLimit {
                    if Task.isCancelled || high - low < 262_144 || remainingBudget < 262_144 { break }
                    let mid = low + (high - low) / 2
                    guard let (data, start) = slice(mid, 262_144),
                          let regex else { break }
                    let text = String(decoding: data.prefix(512), as: UTF8.self)
                    guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                          let range = Range(match.range(at: 1), in: text),
                          let when = date(String(text[range])) else { break }
                    if when < cutoff {
                        sawBefore = true
                        low = min(high - 1, max(mid + 1, start))
                    } else {
                        sawAfter = true
                        high = mid
                    }
                }
                let regionStart = max(0, low - Self.regionBytes)
                let boundary = readAnchors(regionStart, Self.regionBytes * 2 + min(Self.regionBytes, max(0, high - low)))
                let bracketed = sawBefore && sawAfter && high - low <= Self.regionBytes
                if let before = boundary.last(where: { $0.date < cutoff }),
                   bracketed || boundary.contains(where: { $0.date >= cutoff }) {
                    baseline = before; baseCounts = before.total
                } else if let firstInside = boundary.first(where: { $0.date >= cutoff }), firstInside.date <= final.date {
                    baseline = firstInside; baseCounts = firstInside.total
                }
            }
            // Unknown boundary: only count the verified in-window sampled
            // delta, never claim the inherited lifetime total.
            if baseline == nil, let inTail { baseline = inTail; baseCounts = inTail.total }
        }
        guard !Task.isCancelled, let baseline, let baseCounts,
              baseline.date <= final.date, let change = final.total.delta(from: baseCounts),
              change.input + change.output > 0 else { return }
        let identity = first.map { "\($0.date.timeIntervalSince1970)|\($0.total)" }
            ?? "\(baseline.date.timeIntervalSince1970)|\(baseCounts)"
        guard coveredRanges.insert(identity).inserted else { return }
        input += change.input - change.read - change.write
        output += change.output
        cacheRead += change.read
        cacheWrite += change.write
        sessionCount += 1
    }

    var summary: LLMTokenUsageSummary? {
        guard sessionCount > 0 else { return nil }
        return .init(inputTokens: input, outputTokens: output, cacheReadTokens: cacheRead,
                     cacheWriteTokens: cacheWrite, estimatedCostUSD: nil)
    }
}

// MARK: - 2. OpenAI Codex Adapter (Local ~/.codex/sessions JSONL rate_limits)

struct CodexQuotaAdapter: LLMQuotaAdapter {
    let provider: LLMProviderKind = .codex
    var homeURL = FileManager.default.homeDirectoryForCurrentUser
    var referenceDate: Date? = nil

    func fetchSnapshot() async -> LLMProviderQuotaSnapshot {
        let now = referenceDate ?? Date()
        let codexDir = homeURL.appendingPathComponent(".codex")
        let sessionsDir = codexDir.appendingPathComponent("sessions")

        guard FileManager.default.fileExists(atPath: codexDir.path) else {
            return LLMProviderQuotaSnapshot(
                provider: .codex,
                status: .notConfigured,
                planBadge: L("未检测到", "Not Found"),
                windows: [],
                detailLine: L("未找到 ~/.codex 目录", "~/.codex not found"),
                sourceLabel: "Local Session",
                updatedAt: now
            )
        }

        let sevenDaysAgo = now.addingTimeInterval(-7 * 86400)
        let files = collectRecentJSONLFiles(in: sessionsDir, modifiedAfter: sevenDaysAgo)

        var primaryPercent: Double?
        var primaryReset: Date?
        var secondaryPercent: Double?
        var secondaryReset: Date?
        var usage = CodexLocalUsageSample()
        var remainingUsageBudget = 96 * 1024 * 1024

        // Explicit refresh only; bounded I/O. This is a sample, not a claim of
        // complete weekly usage. Parse each complete line independently.
        for fileURL in files.prefix(40) {
            if Task.isCancelled { break }
            if remainingUsageBudget <= 0 && (primaryPercent != nil || secondaryPercent != nil) { break }
            guard let tailData = readFileTail(url: fileURL, maxBytes: 1_048_576) else { continue }
            let lines = tailData.split(separator: 0x0A).map { Data($0) }
            remainingUsageBudget = max(0, remainingUsageBudget - tailData.count)
            usage.scanFile(url: fileURL, tailLines: lines, cutoff: sevenDaysAgo, now: now,
                           remainingBudget: &remainingUsageBudget)
            if primaryPercent != nil || secondaryPercent != nil { continue }
            let needle = Data("\"rate_limits\"".utf8)
            for line in lines.reversed() {
                if Task.isCancelled { break }
                guard line.range(of: needle) != nil,
                      let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                      let payload = obj["payload"] as? [String: Any],
                      payload["type"] as? String == "token_count",
                      let rl = payload["rate_limits"] as? [String: Any] else { continue }
                if let primary = rl["primary"] as? [String: Any],
                   let usedPct = primary["used_percent"] as? Double, usedPct.isFinite {
                    primaryPercent = min(100, max(0, usedPct))
                    if let resetSec = primary["resets_at"] as? Double, resetSec.isFinite {
                        primaryReset = Date(timeIntervalSince1970: resetSec)
                    }
                }
                if let secondary = rl["secondary"] as? [String: Any],
                   let usedPct = secondary["used_percent"] as? Double, usedPct.isFinite {
                    secondaryPercent = min(100, max(0, usedPct))
                    if let resetSec = secondary["resets_at"] as? Double, resetSec.isFinite {
                        secondaryReset = Date(timeIntervalSince1970: resetSec)
                    }
                }
                if primaryPercent != nil || secondaryPercent != nil { break }
            }
        }
        let tokenSummary = usage.summary
        let sampledTokens = tokenSummary?.totalTokens ?? 0
        let hasSample = sampledTokens > 0

        var windows: [LLMQuotaWindow] = []
        if let p = primaryPercent {
            let remaining = max(0, Int(round(100 - p)))
            windows.append(LLMQuotaWindow(
                title: L("5小时窗口", "5h Window"),
                usedFraction: p / 100.0,
                valueText: L("剩 \(remaining)%（已用 \(Int(round(p)))%）", "\(remaining)% left (\(Int(round(p)))%)"),
                resetDate: primaryReset
            ))
        }
        if let s = secondaryPercent {
            let remaining = max(0, Int(round(100 - s)))
            windows.append(LLMQuotaWindow(
                title: L("每周额度", "Weekly"),
                usedFraction: s / 100.0,
                valueText: L("剩 \(remaining)%（已用 \(Int(round(s)))%）", "\(remaining)% left (\(Int(round(s)))%)"),
                resetDate: secondaryReset
            ))
        }

        let hasData = !windows.isEmpty || hasSample
        if windows.isEmpty && hasSample {
            windows.append(LLMQuotaWindow(
                title: L("近7天日志样本", "7d Log Sample"),
                usedFraction: nil,
                valueText: "\(LLMQuotaService.formatTokens(sampledTokens)) tokens",
                resetDate: nil
            ))
        }

        return LLMProviderQuotaSnapshot(
            provider: .codex,
            status: hasData ? .active : .idleNoRecentUsage,
            planBadge: primaryPercent != nil ? L("官方窗口", "Official") : L("本地会话", "Local"),
            windows: windows,
            detailLine: hasSample
                ? L("近7天已核验 \(usage.sessionCount) 个会话增量 · 非完整统计",
                    "\(usage.sessionCount) session deltas (7d) · partial")
                : L("暂无可确认的近7天本地用量样本", "No verified local 7d usage sample"),
            sourceLabel: "~/.codex/sessions",
            updatedAt: now,
            tokenUsage7d: tokenSummary
        )
    }
}

// MARK: - 3. Cursor Adapter (Read-only Local SQLite state.vscdb)

private struct CursorQuotaAdapter: LLMQuotaAdapter {
    let provider: LLMProviderKind = .cursor

    func fetchSnapshot() async -> LLMProviderQuotaSnapshot {
        let now = Date()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dbURL = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")

        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return LLMProviderQuotaSnapshot(
                provider: .cursor,
                status: .notConfigured,
                planBadge: L("未安装", "Not Installed"),
                windows: [],
                detailLine: L("未检测到 Cursor 本地配置", "Cursor not detected"),
                sourceLabel: "Local DB",
                updatedAt: now
            )
        }

        let membership = readSQLiteValue(dbPath: dbURL.path, key: "cursorAuth/stripeMembershipType")
        let email = readSQLiteValue(dbPath: dbURL.path, key: "cursorAuth/cachedEmail")
        let maskedEmail = email.map(maskEmail) ?? L("已登录本机", "Local session")
        let planTitle = membership.map { $0.uppercased() } ?? "CURSOR"

        let modDate = (try? FileManager.default.attributesOfItem(atPath: dbURL.path)[.modificationDate] as? Date)
        let activeRecently = modDate.map { now.timeIntervalSince($0) < 7 * 86400 } ?? false

        let windows = [
            LLMQuotaWindow(
                title: L("当前套餐", "Plan"),
                usedFraction: nil,
                valueText: planTitle,
                resetDate: nil
            )
        ]

        return LLMProviderQuotaSnapshot(
            provider: .cursor,
            status: activeRecently ? .active : .idleNoRecentUsage,
            planBadge: planTitle,
            windows: windows,
            detailLine: L("账号 \(maskedEmail) · 仅本机只读检测", "\(maskedEmail) · Local read-only"),
            sourceLabel: "Cursor state.vscdb",
            updatedAt: now
        )
    }

    private func readSQLiteValue(dbPath: String, key: String) -> String? {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbPath, &db, flags, nil) == SQLITE_OK, let db else {
            return nil
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let sql = "SELECT value FROM ItemTable WHERE key = ? LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (key as NSString).utf8String, -1, nil)
        if sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
            let val = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
            return val.isEmpty ? nil : val
        }
        return nil
    }

}

// MARK: - 4. Antigravity Adapter (Local Language Server gRPC-Web / Connect RPC)

/// A credential-bearing request is tied to one verified loopback endpoint.
/// Never carry its custom CSRF header through a redirect, even to localhost.
final class AntigravityCredentialSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let port: Int

    init(port: Int) { self.port = port }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        if space.host == "127.0.0.1", space.port == port,
           let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.0
        config.timeoutIntervalForResource = 4.0
        config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
        return config
    }
}

enum AntigravityEndpointPolicy {
    /// The actual executable path (not ps arguments) must be inside the
    /// Antigravity bundle's language server directory. A same-UID process
    /// start identity is rechecked before credentials leave the process.
    static func matchesExecutable(_ executable: URL, bundleIdentifier: (URL) -> String?) -> Bool {
        let path = executable.standardizedFileURL
        guard path.lastPathComponent.hasPrefix("language_server") else { return false }
        let bin = path.deletingLastPathComponent()
        let resources = bin.deletingLastPathComponent()
        let contents = resources.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        return bin.lastPathComponent == "bin" && resources.lastPathComponent == "Resources"
            && contents.lastPathComponent == "Contents" && app.pathExtension.lowercased() == "app"
            && bundleIdentifier(app) == "com.google.antigravity"
    }

    /// lsof -Fpn produces explicit process and socket name fields. Accept
    /// only IPv4 loopback/wildcard listeners attributed to exactly this PID.
    /// A port claimed in command-line arguments is not ownership evidence.
    static func ownedIPv4Ports(_ fields: String, pid: Int32, preferred: Int?) -> [Int] {
        var process: Int32?
        var ports: [Int] = []
        for line in fields.split(separator: "\n") {
            if line.first == "p" {
                process = Int32(line.dropFirst())
            } else if line.first == "n", process == pid {
                let endpoint = line.dropFirst().split(separator: ":", omittingEmptySubsequences: false)
                guard endpoint.count == 2,
                      ["127.0.0.1", "0.0.0.0", "*"].contains(String(endpoint[0])),
                      let port = Int(endpoint[1]), (1...65535).contains(port),
                      !ports.contains(port) else { continue }
                ports.append(port)
            }
        }
        if let preferred, let index = ports.firstIndex(of: preferred) {
            ports.remove(at: index)
            ports.insert(preferred, at: 0)
        }
        return ports
    }
}

private struct AntigravityQuotaAdapter: LLMQuotaAdapter {
    let provider: LLMProviderKind = .antigravity

    private struct ProcessInfoMatch {
        let pid: Int32
        let identity: ProcessStartIdentity
        let executable: URL
        let csrfToken: String
        let extensionPort: Int?
    }

    private struct ModelQuotaItem {
        let label: String
        let remainingFraction: Double
        let resetDate: Date?
    }

    func fetchSnapshot() async -> LLMProviderQuotaSnapshot {
        let now = Date()

        if let proc = discoverAntigravityProcess() {
            let candidatePorts = discoverListeningPorts(process: proc)
            for port in candidatePorts {
                if let snap = await queryLocalServer(port: port, process: proc, now: now) {
                    return snap
                }
            }
            return LLMProviderQuotaSnapshot(
                provider: .antigravity,
                status: .idleNoRecentUsage,
                planBadge: L("运行中", "Running"),
                windows: [],
                detailLine: L("已检测到 Antigravity 进程，暂未获取到本地额度端口", "Antigravity running; local quota port unavailable"),
                sourceLabel: "Antigravity Local",
                updatedAt: now
            )
        }

        // Offline presence check
        let home = FileManager.default.homeDirectoryForCurrentUser
        let fm = FileManager.default
        let isInstalled = fm.fileExists(atPath: "/Applications/Antigravity.app")
            || fm.fileExists(atPath: home.appendingPathComponent("Library/Application Support/Antigravity/User/globalStorage/state.vscdb").path)
            || fm.fileExists(atPath: home.appendingPathComponent(".gemini/antigravity").path)

        guard isInstalled else {
            return LLMProviderQuotaSnapshot(
                provider: .antigravity,
                status: .notConfigured,
                planBadge: L("未安装", "Not Installed"),
                windows: [],
                detailLine: L("未检测到 Antigravity", "Antigravity not detected"),
                sourceLabel: "Antigravity",
                updatedAt: now
            )
        }

        return LLMProviderQuotaSnapshot(
            provider: .antigravity,
            status: .idleNoRecentUsage,
            planBadge: L("未运行", "Offline"),
            windows: [
                LLMQuotaWindow(
                    title: L("状态", "Status"),
                    usedFraction: nil,
                    valueText: L("打开 Antigravity 以读取实时额度", "Open Antigravity for live quota"),
                    resetDate: nil
                )
            ],
            detailLine: L("Antigravity 启动后将自动读取各模型剩余额度", "Live model quotas appear while Antigravity is running"),
            sourceLabel: "Antigravity Local",
            updatedAt: now
        )
    }

    private func executableURL(pid: Int32) -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).standardizedFileURL.resolvingSymlinksInPath()
    }

    private func stillOwnsProcess(_ process: ProcessInfoMatch) -> Bool {
        process.identity.uid == getuid() && process.identity.matches(pid: process.pid)
            && executableURL(pid: process.pid) == process.executable
    }

    private func discoverAntigravityProcess() -> ProcessInfoMatch? {
        // Do not read every process's arguments (which may contain secrets).
        guard let output = runCommand("/bin/ps", arguments: ["-ax", "-o", "pid=,comm="]) else { return nil }
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.lowercased().contains("language_server") else { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2, let pid = Int32(parts[0]),
                  let identity = ProcessStartIdentity.read(pid: pid), identity.uid == getuid(),
                  let executable = executableURL(pid: pid),
                  AntigravityEndpointPolicy.matchesExecutable(executable, bundleIdentifier: { Bundle(url: $0)?.bundleIdentifier }),
                  let cmd = runCommand("/bin/ps", arguments: ["-p", "\(pid)", "-o", "command="]),
                  identity.matches(pid: pid), executableURL(pid: pid) == executable,
                  let token = extractFlag("--csrf_token", from: cmd), !token.isEmpty else { continue }
            let extPort = extractFlag("--extension_server_port", from: cmd).flatMap(Int.init)
            return ProcessInfoMatch(pid: pid, identity: identity, executable: executable, csrfToken: token, extensionPort: extPort)
        }
        return nil
    }

    private func extractFlag(_ flag: String, from command: String) -> String? {
        let tokens = command.split(whereSeparator: \.isWhitespace).map(String.init)
        for (idx, tok) in tokens.enumerated() {
            if tok == flag, idx + 1 < tokens.count {
                return tokens[idx + 1]
            }
            if tok.hasPrefix(flag + "=") {
                return String(tok.dropFirst(flag.count + 1))
            }
        }
        return nil
    }

    private func discoverListeningPorts(process: ProcessInfoMatch) -> [Int] {
        guard stillOwnsProcess(process),
              let output = runCommand("/usr/sbin/lsof", arguments: ["-nP", "-i4TCP", "-sTCP:LISTEN", "-a", "-p", "\(process.pid)", "-Fpn"]),
              stillOwnsProcess(process) else { return [] }
        return AntigravityEndpointPolicy.ownedIPv4Ports(output, pid: process.pid, preferred: process.extensionPort)
    }

    private func queryLocalServer(port: Int, process: ProcessInfoMatch, now: Date) async -> LLMProviderQuotaSnapshot? {
        let delegate = AntigravityCredentialSessionDelegate(port: port)
        let session = URLSession(configuration: AntigravityCredentialSessionDelegate.configuration(), delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let bodyObj: [String: Any] = [
            "metadata": [
                "ideName": "antigravity",
                "extensionName": "antigravity",
                "locale": "en"
            ]
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else { return nil }

        for scheme in ["https", "http"] {
            // Revalidate the process identity and listener ownership after
            // any previous await/failed connection before trying another.
            guard discoverListeningPorts(process: process).contains(port) else { return nil }
            guard let url = URL(string: "\(scheme)://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetUserStatus") else {
                continue
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = bodyData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            req.setValue(process.csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, http.url == url,
                  stillOwnsProcess(process),
                  (200..<300).contains(http.statusCode),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let userStatus = root["userStatus"] as? [String: Any] else {
                continue
            }

            return parseUserStatus(userStatus, now: now)
        }
        return nil
    }

    private func parseUserStatus(_ userStatus: [String: Any], now: Date) -> LLMProviderQuotaSnapshot {
        let planStatus = userStatus["planStatus"] as? [String: Any]
        let planInfo = planStatus?["planInfo"] as? [String: Any]
        let planName = (planInfo?["planName"] as? String)
            ?? (planInfo?["teamsTier"] as? String)
            ?? L("实时额度", "Live")
        let email = userStatus["email"] as? String

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        var items: [ModelQuotaItem] = []
        if let cascade = userStatus["cascadeModelConfigData"] as? [String: Any],
           let configs = cascade["clientModelConfigs"] as? [[String: Any]] {
            var seenLabels = Set<String>()
            for cfg in configs {
                guard let label = cfg["label"] as? String, !label.isEmpty,
                      let quotaInfo = cfg["quotaInfo"] as? [String: Any] else { continue }
                let rem: Double
                if let frac = quotaInfo["remainingFraction"] as? Double {
                    rem = min(1.0, max(0.0, frac))
                } else if quotaInfo["resetTime"] != nil {
                    rem = 0.0
                } else {
                    continue
                }
                let resetStr = quotaInfo["resetTime"] as? String
                let resetDate = resetStr.flatMap { isoWithFrac.date(from: $0) ?? isoPlain.date(from: $0) }
                let shortLabel = shortenModelLabel(label)
                if seenLabels.insert(shortLabel).inserted {
                    items.append(ModelQuotaItem(label: shortLabel, remainingFraction: rem, resetDate: resetDate))
                }
            }
        }

        let sorted = items.sorted { lhs, rhs in
            if abs(lhs.remainingFraction - rhs.remainingFraction) > 0.01 {
                return lhs.remainingFraction < rhs.remainingFraction
            }
            return lhs.label < rhs.label
        }

        let windows: [LLMQuotaWindow] = sorted.prefix(3).map { item in
            let used = min(1.0, max(0.0, 1.0 - item.remainingFraction))
            let remPct = Int(round(item.remainingFraction * 100))
            let usedPct = Int(round(used * 100))
            return LLMQuotaWindow(
                title: item.label,
                usedFraction: used,
                valueText: L("剩 \(remPct)%（已用 \(usedPct)%）", "\(remPct)% left (\(usedPct)% used)"),
                resetDate: item.resetDate
            )
        }

        let masked = email.map(maskEmail) ?? L("本机实时连接", "Local live session")
        let modelCountNote = items.count > 3 ? L(" · 共 \(items.count) 个模型", " · \(items.count) models") : ""

        return LLMProviderQuotaSnapshot(
            provider: .antigravity,
            status: .active,
            planBadge: planName,
            windows: windows.isEmpty
                ? [LLMQuotaWindow(title: L("当前套餐", "Plan"), usedFraction: nil, valueText: planName, resetDate: nil)]
                : windows,
            detailLine: "\(masked)\(modelCountNote)",
            sourceLabel: "Antigravity Local",
            updatedAt: now
        )
    }

    private func shortenModelLabel(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: " (Thinking)", with: "")
            .replacingOccurrences(of: " (High)", with: "")
            .replacingOccurrences(of: " (Low)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > 22 {
            s = String(s.prefix(21)) + "…"
        }
        return s
    }


    private func runCommand(_ executable: String, arguments: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}

// MARK: - 5. Gemini CLI Adapter (Local ~/.gemini — shown only when Gemini CLI has active sessions)

private struct GeminiQuotaAdapter: LLMQuotaAdapter {
    let provider: LLMProviderKind = .gemini

    func fetchSnapshot() async -> LLMProviderQuotaSnapshot {
        let now = Date()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let geminiDir = home.appendingPathComponent(".gemini")
        let tmpDir = geminiDir.appendingPathComponent("tmp")
        let sevenDaysAgo = now.addingTimeInterval(-7 * 86400)
        let recentFiles = collectRecentJSONLFiles(in: tmpDir, modifiedAfter: sevenDaysAgo, extensions: ["json", "jsonl"])

        // Only surface Gemini CLI when it actually has recent CLI session files,
        // so Antigravity users (who also have ~/.gemini) don't see an empty 0-file card.
        guard !recentFiles.isEmpty else {
            return LLMProviderQuotaSnapshot(
                provider: .gemini,
                status: .notConfigured,
                planBadge: L("未检测到", "Not Found"),
                windows: [],
                detailLine: L("近 7 天暂无 Gemini CLI 会话", "No recent Gemini CLI sessions"),
                sourceLabel: "Local CLI",
                updatedAt: now
            )
        }

        // No verified timestamped Gemini CLI token schema on this machine.
        // Preserve session discovery, but never invent a cross-provider total.
        let hasOAuth = FileManager.default.fileExists(atPath: geminiDir.appendingPathComponent("oauth_creds.json").path)
        return LLMProviderQuotaSnapshot(
            provider: .gemini,
            status: .active,
            planBadge: hasOAuth ? "OAuth" : "CLI",
            windows: [LLMQuotaWindow(
                title: L("近期会话文件", "Recent Session Files"),
                usedFraction: nil,
                valueText: L("\(recentFiles.count) 个文件", "\(recentFiles.count) files"),
                resetDate: nil
            )],
            detailLine: L("已检测到本机 Gemini 会话；用量暂不可验证", "Local Gemini sessions detected; token usage unavailable"),
            sourceLabel: "~/.gemini",
            updatedAt: now
        )
    }
}

// MARK: - 5. OpenRouter Adapter (Optional User API Key)

private struct OpenRouterQuotaAdapter: LLMQuotaAdapter {
    let provider: LLMProviderKind = .openRouter

    func fetchSnapshot() async -> LLMProviderQuotaSnapshot {
        let now = Date()
        let apiKey = await MainActor.run { AppSettings.shared.openRouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !apiKey.isEmpty else {
            return LLMProviderQuotaSnapshot(
                provider: .openRouter,
                status: .notConfigured,
                planBadge: L("未配置 Key", "No Key"),
                windows: [],
                detailLine: L("可在设置中填写 OpenRouter API Key 查看实时余额", "Add an OpenRouter API key in Settings"),
                sourceLabel: "OpenRouter API",
                updatedAt: now
            )
        }

        guard let url = URL(string: "https://openrouter.ai/api/v1/auth/key") else {
            return LLMProviderQuotaSnapshot(
                provider: .openRouter,
                status: .error("Invalid URL"),
                planBadge: "API",
                windows: [],
                detailLine: L("请求地址无效", "Invalid URL"),
                sourceLabel: "OpenRouter API",
                updatedAt: now
            )
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 8
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = root["data"] as? [String: Any] else {
                return LLMProviderQuotaSnapshot(
                    provider: .openRouter,
                    status: .error(L("鉴权失败", "Auth Error")),
                    planBadge: "API",
                    windows: [],
                    detailLine: L("OpenRouter Key 无效或网络不可达", "Invalid key or network unreachable"),
                    sourceLabel: "OpenRouter API",
                    updatedAt: now
                )
            }

            let usage = (payload["usage"] as? Double) ?? 0
            let limit = payload["limit"] as? Double
            let remaining = payload["limit_remaining"] as? Double
            let frac: Double? = {
                guard let limit, limit > 0 else { return nil }
                return min(1.0, max(0.0, usage / limit))
            }()
            let valueText: String = {
                if let limit, limit > 0 {
                    let remStr = LLMQuotaService.formatUSD(remaining ?? max(0, limit - usage))
                    return L("剩 \(remStr) / \(LLMQuotaService.formatUSD(limit))", "\(remStr) left / \(LLMQuotaService.formatUSD(limit))")
                }
                return L("已用 \(LLMQuotaService.formatUSD(usage))", "Used \(LLMQuotaService.formatUSD(usage))")
            }()

            let windows = [
                LLMQuotaWindow(
                    title: L("Key 额度", "Credits"),
                    usedFraction: frac,
                    valueText: valueText,
                    resetDate: nil
                )
            ]

            return LLMProviderQuotaSnapshot(
                provider: .openRouter,
                status: .active,
                planBadge: (payload["is_free_tier"] as? Bool) == true ? "Free" : "Paid",
                windows: windows,
                detailLine: L("已消费 \(LLMQuotaService.formatUSD(usage))", "Spent \(LLMQuotaService.formatUSD(usage))"),
                sourceLabel: "openrouter.ai",
                updatedAt: now
            )
        } catch {
            return LLMProviderQuotaSnapshot(
                provider: .openRouter,
                status: .error(error.localizedDescription),
                planBadge: "API",
                windows: [],
                detailLine: L("网络请求失败", "Network request failed"),
                sourceLabel: "OpenRouter API",
                updatedAt: now
            )
        }
    }
}

// MARK: - Shared File Scanning & Formatting Utilities

private func maskEmail(_ email: String) -> String {
    let parts = email.split(separator: "@", maxSplits: 1)
    guard parts.count == 2 else { return email }
    return "\(parts[0].prefix(2))***@\(parts[1])"
}

func readFileTail(url: URL, maxBytes: UInt64) -> Data? {
    guard maxBytes > 0, maxBytes <= UInt64(Int.max) else { return nil }
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    do {
        let size = try handle.seekToEnd()
        if size > maxBytes {
            try handle.seek(toOffset: size - maxBytes - 1)
            let preceding = try handle.read(upToCount: 1)?.first
            guard let data = try handle.read(upToCount: Int(maxBytes)) else { return nil }
            if preceding == 0x0A { return data }
            guard let newline = data.firstIndex(of: 0x0A) else { return nil }
            return Data(data[data.index(after: newline)...])
        }
        try handle.seek(toOffset: 0)
        return try handle.read(upToCount: Int(maxBytes))
    } catch {
        return nil
    }
}

private func collectRecentJSONLFiles(
    in root: URL,
    modifiedAfter cutoff: Date,
    extensions: Set<String> = ["jsonl"]
) -> [URL] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: root.path),
          let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
          ) else {
        return []
    }

    var matched: [(URL, Date)] = []
    for case let fileURL as URL in enumerator {
        if Task.isCancelled { break }
        guard extensions.contains(fileURL.pathExtension.lowercased()),
              let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
              vals.isRegularFile == true,
              let mod = vals.contentModificationDate,
              mod >= cutoff else {
            continue
        }
        matched.append((fileURL, mod))
    }
    return matched.sorted { $0.1 > $1.1 }.map(\.0)
}

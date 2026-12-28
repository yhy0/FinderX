import AppKit
import Foundation

enum LLMProviderKind: String, CaseIterable, Codable, Sendable {
    case claude
    case codex
    case antigravity
    case cursor
    case gemini
    case openRouter

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "OpenAI Codex"
        case .antigravity: return "Antigravity"
        case .cursor: return "Cursor"
        case .gemini: return "Gemini CLI"
        case .openRouter: return "OpenRouter"
        }
    }

    var shortName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .cursor: return "Cursor"
        case .gemini: return "Gemini"
        case .openRouter: return "OpenRouter"
        }
    }

    var symbolName: String {
        switch self {
        case .claude: return "sparkles"
        case .codex: return "terminal"
        case .antigravity: return "atom"
        case .cursor: return "cursorarrow.rays"
        case .gemini: return "wand.and.stars"
        case .openRouter: return "network"
        }
    }

    var accentColor: NSColor {
        switch self {
        case .claude: return NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1.0)
        case .codex: return NSColor(calibratedRed: 0.12, green: 0.68, blue: 0.56, alpha: 1.0)
        case .antigravity: return NSColor(calibratedRed: 0.34, green: 0.46, blue: 0.96, alpha: 1.0)
        case .cursor: return .systemBlue
        case .gemini: return .systemIndigo
        case .openRouter: return .systemPurple
        }
    }
}

enum LLMQuotaStatus: Equatable, Sendable {
    case active
    case idleNoRecentUsage
    case notConfigured
    case error(String)

    var isVisibleByDefault: Bool {
        switch self {
        case .active, .idleNoRecentUsage, .error:
            return true
        case .notConfigured:
            return false
        }
    }
}

struct LLMQuotaWindow: Equatable, Sendable {
    let title: String
    /// 0.0 ... 1.0 used ratio (nil if only raw count/balance is known without a cap)
    let usedFraction: Double?
    let valueText: String
    let resetDate: Date?

    var resetCountdownText: String? {
        guard let resetDate else { return nil }
        let remaining = resetDate.timeIntervalSinceNow
        guard remaining > 30 else { return L("即将重置", "Resets soon") }
        let mins = Int(remaining / 60)
        let days = mins / (60 * 24)
        let hours = (mins % (60 * 24)) / 60
        let remMins = mins % 60
        if days > 0 {
            return L("\(days)天\(hours)时后重置", "Resets in \(days)d \(hours)h")
        }
        if hours > 0 {
            return L("\(hours)时\(remMins)分后重置", "Resets in \(hours)h \(remMins)m")
        }
        return L("\(remMins)分钟后重置", "Resets in \(remMins)m")
    }
}

/// Disjoint buckets. For providers whose cached input is included in input,
/// normalize before building this summary; the sum must not count it twice.
/// Local log coverage can be partial and is presented as a sample.
struct LLMTokenUsageSummary: Equatable, Sendable {
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheWriteTokens: Int
    let estimatedCostUSD: Double?

    var cacheTokens: Int {
        cacheReadTokens + cacheWriteTokens
    }

    var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
    }
}

struct LLMProviderQuotaSnapshot: Equatable, Sendable {
    let provider: LLMProviderKind
    let status: LLMQuotaStatus
    let planBadge: String
    let windows: [LLMQuotaWindow]
    let detailLine: String
    let sourceLabel: String
    let updatedAt: Date
    let tokenUsage7d: LLMTokenUsageSummary?

    init(
        provider: LLMProviderKind,
        status: LLMQuotaStatus,
        planBadge: String,
        windows: [LLMQuotaWindow],
        detailLine: String,
        sourceLabel: String,
        updatedAt: Date,
        tokenUsage7d: LLMTokenUsageSummary? = nil
    ) {
        self.provider = provider
        self.status = status
        self.planBadge = planBadge
        self.windows = windows
        self.detailLine = detailLine
        self.sourceLabel = sourceLabel
        self.updatedAt = updatedAt
        self.tokenUsage7d = tokenUsage7d
    }

    var highestUsedFraction: Double {
        windows.compactMap(\.usedFraction).max() ?? 0
    }
}

struct LLMQuotaBundle: Equatable, Sendable {
    let providers: [LLMProviderQuotaSnapshot]
    let updatedAt: Date
    let isRefreshing: Bool

    var activeProviders: [LLMProviderQuotaSnapshot] {
        providers.filter { $0.status.isVisibleByDefault }
    }

    var highestRiskProvider: LLMProviderQuotaSnapshot? {
        activeProviders
            .filter { $0.highestUsedFraction >= 0.80 }
            .max(by: { $0.highestUsedFraction < $1.highestUsedFraction })
    }

    var totalTokens7d: Int {
        providers.compactMap { $0.tokenUsage7d?.totalTokens }.reduce(0, +)
    }

    var totalInputTokens7d: Int {
        providers.compactMap { $0.tokenUsage7d?.inputTokens }.reduce(0, +)
    }

    var totalOutputTokens7d: Int {
        providers.compactMap { $0.tokenUsage7d?.outputTokens }.reduce(0, +)
    }

    var totalCacheTokens7d: Int {
        providers.compactMap { $0.tokenUsage7d?.cacheTokens }.reduce(0, +)
    }

    var totalEstimatedCostUSD7d: Double {
        providers.compactMap { $0.tokenUsage7d?.estimatedCostUSD }.reduce(0, +)
    }

    var tokenBreakdownByProvider: [(provider: LLMProviderKind, tokens: Int)] {
        providers.compactMap { snap in
            guard let tokens = snap.tokenUsage7d?.totalTokens, tokens > 0 else { return nil }
            return (snap.provider, tokens)
        }
        .sorted { $0.tokens > $1.tokens }
    }
}

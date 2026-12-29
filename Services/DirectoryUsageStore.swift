import Foundation

/// Only explicitly opened local folders, never the search query, file contents,
/// background enumeration or a remote folder. The snapshot is immutable, so
/// search ranking and candidate validation need not run on the main actor.
struct DirectoryUsageSnapshot: Sendable {
    struct Entry: Codable, Sendable, Equatable {
        let path: String
        let lastVisit: Date
        let score: Double

        func score(at now: Date) -> Double {
            // Recency and frequency compete smoothly; old visits don't win forever.
            score * pow(0.5, max(0, now.timeIntervalSince(lastVisit)) / (14 * 86_400))
        }
    }

    let entries: [Entry]
    let capturedAt: Date
    private let scores: [String: Double]

    init(entries: [Entry], capturedAt: Date) {
        self.entries = entries
        self.capturedAt = capturedAt
        self.scores = Dictionary(entries.map { ($0.path, $0.score(at: capturedAt)) },
                                 uniquingKeysWith: max)
    }

    func score(for url: URL) -> Double {
        scores[url.standardizedFileURL.path] ?? 0
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Exact > exact filename without extension > prefix > contains >
    /// content/path-only match. Learning never displaces a better name match.
    static func nameTier(_ name: String, keyword: String, isFolder: Bool = false) -> Int {
        let query = normalized(keyword.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return 0 }
        let full = normalized(name)
        if full == query { return 4 }
        if !isFolder, normalized((name as NSString).deletingPathExtension) == query { return 3 }
        if full.hasPrefix(query) { return 2 }
        if full.contains(query) { return 1 }
        return 0
    }

    /// Preserve original ordering (e.g. Spotlight date order) when no evidence
    /// differentiates two rows. This also makes equal scores deterministic.
    func rank(_ items: [FileItem], keyword: String) -> [FileItem] {
        items.enumerated().map { index, item in
            (index: index, item: item,
             tier: Self.nameTier(item.name, keyword: keyword, isFolder: item.isNavigableFolder),
             score: item.isNavigableFolder ? score(for: item.url) : 0)
        }.sorted { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }.map(\.item)
    }

    /// No directory traversal, stat or resolving symlinks here. The search
    /// worker must revalidate each candidate's existence and eligibility.
    func candidateURLs(matching keyword: String, scope: URL?, limit: Int = 32) -> [URL] {
        guard limit > 0, !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        if let scope, !scope.isFileURL { return [] }
        let scopeParts = scope?.standardizedFileURL.pathComponents
        return entries.compactMap { entry -> (url: URL, tier: Int, score: Double)? in
            let url = URL(fileURLWithPath: entry.path, isDirectory: true)
            if let scopeParts, !url.pathComponents.starts(with: scopeParts) { return nil }
            let tier = Self.nameTier(url.lastPathComponent, keyword: keyword, isFolder: true)
            guard tier > 0 else { return nil }
            return (url, tier, entry.score(at: capturedAt))
        }.sorted {
            if $0.tier != $1.tier { return $0.tier > $1.tier }
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.url.path < $1.url.path
        }.prefix(limit).map(\.url)
    }
}

@MainActor
final class DirectoryUsageStore {
    static let shared = DirectoryUsageStore()
    static let enabledKey = "FinderX.spotlight.directoryUsageEnabled"

    private let defaults: UserDefaults
    private let key: String
    private let maxEntries: Int
    private let expiration: TimeInterval
    private let persistenceDelay: TimeInterval
    private let now: () -> Date
    private var entries: [String: DirectoryUsageSnapshot.Entry] = [:]
    private var pendingSave: DispatchWorkItem?

    init(defaults: UserDefaults = .standard,
         key: String = "FinderX.spotlight.directoryUsage.v1",
         maxEntries: Int = 256, expiration: TimeInterval = 90 * 86_400,
         persistenceDelay: TimeInterval = 1, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.key = key
        self.maxEntries = max(1, maxEntries)
        self.expiration = max(0, expiration)
        self.persistenceDelay = max(0, persistenceDelay)
        self.now = now
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([DirectoryUsageSnapshot.Entry].self, from: data) {
            for entry in saved where Self.validPath(entry.path) && entry.score.isFinite && entry.score > 0 {
                if let older = entries[entry.path], older.lastVisit >= entry.lastVisit { continue }
                entries[entry.path] = entry
            }
        }
        if trim(at: now()) { scheduleSave() }
    }

    var isEnabled: Bool {
        defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledKey)
        if !enabled {
            // Disabling learning also erases its local history; re-enabling starts fresh.
            clear()
        }
    }

    private static func validPath(_ path: String) -> Bool {
        // No persistent history for Trash or system-wide root paths.
        path.hasPrefix("/") && path != "/" && path != "/Volumes"
            && !path.split(separator: "/").contains(where: { $0 == ".Trash" || $0 == ".Trashes" })
    }

    /// Caller must have obtained an actual successful local directory result.
    /// Explicit remote flag avoids a second potentially blocking volume lookup.
    func recordVisit(_ url: URL, isRemote: Bool = false) {
        guard isEnabled, url.isFileURL, !isRemote else { return }
        let path = url.standardizedFileURL.path
        guard Self.validPath(path) else { return }
        let date = now()
        let score = entries[path]?.score(at: date) ?? 0
        entries[path] = .init(path: path, lastVisit: date, score: min(64, score + 1))
        _ = trim(at: date)
        scheduleSave()
    }

    func snapshot() -> DirectoryUsageSnapshot {
        let date = now()
        if trim(at: date) { scheduleSave() }
        return .init(entries: isEnabled ? entries.values.sorted(by: { $0.path < $1.path }) : [],
                     capturedAt: date)
    }

    func clear() {
        pendingSave?.cancel()
        pendingSave = nil
        entries.removeAll()
        defaults.removeObject(forKey: key)
    }

    /// A bounded store retaining the most valuable recent/frequent directories.
    @discardableResult
    private func trim(at date: Date) -> Bool {
        let before = entries.count
        entries = entries.filter { date.timeIntervalSince($0.value.lastVisit) <= expiration }
        if entries.count > maxEntries {
            let keep = entries.values.sorted {
                let lhs = $0.score(at: date), rhs = $1.score(at: date)
                if lhs != rhs { return lhs > rhs }
                if $0.lastVisit != $1.lastVisit { return $0.lastVisit > $1.lastVisit }
                return $0.path < $1.path
            }.prefix(maxEntries)
            entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.path, $0) })
        }
        return before != entries.count
    }

    private func scheduleSave() {
        // Coalesce navigation bursts into one small local defaults update, but
        // don't postpone indefinitely during continuous navigation.
        guard pendingSave == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flush() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + persistenceDelay, execute: work)
    }

    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard isEnabled, !entries.isEmpty else {
            defaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(Array(entries.values)) {
            defaults.set(data, forKey: key)
        }
    }
}

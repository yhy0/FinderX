import Foundation
import AppKit

/// Chrome itself annotates the accessible window title with the Profile name.
/// Only parse a confirmed native Window-menu title followed by Chrome's
/// exact documented branding separator. Never read Chrome files, web content,
/// account identifiers, credentials or an app-wide current-profile menu.
enum SpatialDockChromeProfile {
    static let bundleID = "com.google.Chrome"
    static let marker = " - Google Chrome - "

    struct Match: Equatable {
        let menuIndex: Int
        let title: String
        let label: String?
    }

    /// Presentation only; the exact raw AX title stays in the action identity.
    /// On an unverified title, omit the recognized suffix rather than reveal
    /// a potentially private profile in the default-off experience.
    static func privacyTitle(_ accessibleTitle: String) -> String {
        guard let range = accessibleTitle.range(of: marker, options: .backwards),
              range.lowerBound > accessibleTitle.startIndex else { return accessibleTitle }
        return String(accessibleTitle[..<range.lowerBound])
    }

    static func safeLabel(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 48,
              !name.contains("@"), !name.contains("＠"), !name.contains("://"),
              !name.contains("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }),
              !name.localizedCaseInsensitiveContains("google membership"),
              !name.localizedCaseInsensitiveContains("google ai") else { return nil }
        return name
    }

    /// Uniqueness in both source lists, not focus, order, title substring or
    /// process-wide profile. An ambiguous page title never acquires a label.
    static func matches(axTitles: [String], menuTitles: [String], includeLabel: Bool = true) -> [Int: Match] {
        let counts = Dictionary(grouping: menuTitles.indices, by: { menuTitles[$0] })
        var proposals: [Int: Match] = [:]
        for (i, raw) in axTitles.enumerated() {
            let candidates = menuTitles.indices.filter { menuIndex in
                let title = menuTitles[menuIndex]
                return !title.isEmpty && counts[title]?.count == 1 && raw.hasPrefix(title + marker)
            }
            guard candidates.count == 1, let j = candidates.first else { continue }
            let prefix = menuTitles[j] + marker
            let suffix = String(raw.dropFirst(prefix.count))
            proposals[i] = Match(menuIndex: j, title: menuTitles[j], label: includeLabel ? safeLabel(suffix) : nil)
        }
        let owners = Dictionary(grouping: proposals.keys, by: { proposals[$0]!.menuIndex })
        return proposals.filter { owners[$0.value.menuIndex]?.count == 1 }
    }
}

/// Opt-in, queue-confined transient evidence for windows naturally observed
/// during hover. No timer, disk writes, analytics, title logging or app
/// activation. The exact native menu reference and complete candidate cohort
/// must still agree; changing title/cohort or process identity expires it.
struct SpatialDockChromeProfileMemory {
    private struct Item {
        let identity: SpatialDockProcessIdentity
        let reference: SpatialDockNativeWindowMenu.Reference
        let label: String
        let expires: TimeInterval
    }
    private var items: [Item] = []
    static let lifetime: TimeInterval = 300
    static let maxEntries = 32

    mutating func clear() { items.removeAll() }

    mutating func labels(for rows: [SpatialDockWindowChoice], identity: SpatialDockProcessIdentity,
                         now: TimeInterval, enabled: Bool) -> [String?] {
        guard enabled else { clear(); return Array(repeating: nil, count: rows.count) }
        items.removeAll { item in
            item.expires <= now || item.identity != identity ||
                !rows.contains { row in row.profileReference.map { item.reference.matchesProfileEvidence($0) } == true }
        }
        for row in rows {
            guard let name = row.profileName, let proof = row.profileReference else { continue }
            items.removeAll { $0.reference.matchesProfileEvidence(proof) }
            items.append(.init(identity: identity, reference: proof, label: name, expires: now + Self.lifetime))
        }
        if items.count > Self.maxEntries { items.removeFirst(items.count - Self.maxEntries) }
        return rows.map { row in
            if let label = row.profileName { return label }
            // Only an inaccessible native-menu row can reuse a prior label;
            // a currently readable AX row that supplies no name overrides it.
            guard row.nativeMenuOnly, let reference = row.profileReference else { return nil }
            let matches = items.filter { $0.reference.matchesProfileEvidence(reference) }
            return matches.count == 1 ? matches[0].label : nil
        }
    }
}

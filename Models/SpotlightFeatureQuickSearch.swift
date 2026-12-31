import Foundation

/// Spotlight prefixes that open Finder X features instead of searching the web.
/// Alias semantics match `SpotlightWebQuickSearch`: the alias is the whole first
/// whitespace-separated token, compared case-insensitively. Unlike web search,
/// a bare alias (no query) is meaningful and lists the feature's default content.
enum SpotlightFeaturePrefix: String, CaseIterable, Sendable {
    case clipboard, junkCleanup, appUninstaller

    var defaultAlias: String {
        switch self {
        case .clipboard: return "cb"
        case .junkCleanup: return "clean"
        case .appUninstaller: return "remove"
        }
    }
}

struct SpotlightFeatureQuickSearch: Equatable, Sendable {
    let feature: SpotlightFeaturePrefix
    /// Text after the alias; empty when only the alias was typed.
    let query: String

    static func parse(
        _ input: String,
        clipboardAlias: String = SpotlightFeaturePrefix.clipboard.defaultAlias,
        cleanAlias: String = SpotlightFeaturePrefix.junkCleanup.defaultAlias,
        removeAlias: String = SpotlightFeaturePrefix.appUninstaller.defaultAlias,
        githubAlias: String = "gh",
        googleAlias: String = "g"
    ) -> Self? {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return nil }
        let alias: String
        let query: String
        if let separator = source.firstIndex(where: { $0.isWhitespace }) {
            alias = String(source[..<separator]).lowercased()
            query = String(source[separator...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            alias = source.lowercased()
            query = ""
        }
        guard query.utf8.count <= 4096,
              !query.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\t" }) else { return nil }

        let configured: [(SpotlightFeaturePrefix, String)] = [
            (SpotlightFeaturePrefix.clipboard, clipboardAlias), (.junkCleanup, cleanAlias), (.appUninstaller, removeAlias)
        ].map { ($0.0, SpotlightWebQuickSearch.normalizedAlias($0.1) ?? "") }
        let web = [githubAlias, googleAlias].map { SpotlightWebQuickSearch.normalizedAlias($0) ?? "" }
        let all = (configured.map(\.1) + web).filter { !$0.isEmpty }

        for (feature, value) in configured where !value.isEmpty && value == alias {
            // Corrupted duplicate settings fail closed, like the web aliases.
            guard all.filter({ $0 == value }).count == 1 else { return nil }
            return Self(feature: feature, query: query)
        }
        return nil
    }
}

/// A Spotlight row that opens an existing maintenance page. Selecting it never
/// cleans or uninstalls anything; it only navigates.
struct SpotlightMaintenanceEntry: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case junkCleanup
        case junkCategory(JunkCategory)
        case appUninstaller
        case uninstallApp(URL)
    }
    let target: Target
    /// Filter text applied to the destination page's existing search field.
    let filter: String
    let title: String
    let subtitle: String
    let symbol: String
    let appPath: String?

    var id: String {
        switch target {
        case .junkCleanup: return "maintenance:clean"
        case .junkCategory(let category): return "maintenance:clean:\(category.rawValue)"
        case .appUninstaller: return "maintenance:remove"
        case .uninstallApp(let url): return "maintenance:remove:\(url.standardizedFileURL.path)"
        }
    }

    static func entries(for command: SpotlightFeatureQuickSearch, apps: [InstalledAppEntry]) -> [Self] {
        let query = command.query
        switch command.feature {
        case .clipboard:
            return []
        case .junkCleanup:
            var result = [Self(
                target: .junkCleanup, filter: query,
                title: L("打开垃圾清理", "Open Junk Cleanup"),
                subtitle: query.isEmpty
                    ? L("进入空间与清理的「垃圾清理」，不会自动清理任何内容", "Opens Junk Cleanup in Space & Cleanup; nothing is cleaned automatically")
                    : L("进入「垃圾清理」并筛选「\(query)」，不会自动清理任何内容", "Opens Junk Cleanup filtered by “\(query)”; nothing is cleaned automatically"),
                symbol: "trash", appPath: nil)]
            if !query.isEmpty {
                for category in JunkCategory.allCases
                where category.title.localizedCaseInsensitiveContains(query)
                    || category.rawValue.localizedCaseInsensitiveContains(query) {
                    result.append(Self(
                        target: .junkCategory(category), filter: "",
                        title: category.title, subtitle: category.subtitle,
                        symbol: "sparkles", appPath: nil))
                }
            }
            return result
        case .appUninstaller:
            var result = [Self(
                target: .appUninstaller, filter: query,
                title: L("打开应用卸载", "Open App Uninstaller"),
                subtitle: query.isEmpty
                    ? L("进入空间与清理的「应用卸载」，不会自动卸载任何应用", "Opens App Uninstaller in Space & Cleanup; nothing is uninstalled automatically")
                    : L("进入「应用卸载」并筛选「\(query)」，不会自动卸载任何应用", "Opens App Uninstaller filtered by “\(query)”; nothing is uninstalled automatically"),
                symbol: "xmark.bin", appPath: nil)]
            if !query.isEmpty {
                for app in apps.prefix(8) {
                    result.append(Self(
                        target: .uninstallApp(app.url), filter: "",
                        title: app.displayName,
                        subtitle: L("在应用卸载中查看 \(app.url.path)", "Show in App Uninstaller · \(app.url.path)"),
                        symbol: "xmark.bin", appPath: app.url.path))
                }
            }
            return result
        }
    }
}

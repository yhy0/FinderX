import Foundation

struct ReleaseVersion: Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ value: String) {
        let unprefixed = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = unprefixed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]) else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

struct FinderXRelease: Decodable {
    struct Asset: Decodable {
        let name: String
    }

    let tag_name: String
    let body: String?
    let assets: [Asset]
    let draft: Bool?
    let prerelease: Bool?

    var version: ReleaseVersion? { ReleaseVersion(tag_name) }
    var notes: String { body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    var url: URL { GitHubReleases.repository.appendingPathComponent("releases/tag").appendingPathComponent(tag_name) }

    var downloadURL: URL {
        for ext in ["dmg", "zip"] {
            let candidate = downloadURL(ext: ext)
            if assets.contains(where: { $0.name == candidate.lastPathComponent }) { return candidate }
        }
        return url
    }

    private func downloadURL(ext: String) -> URL {
        GitHubReleases.repository.appendingPathComponent("releases/download").appendingPathComponent(tag_name)
            .appendingPathComponent("Finder-X-\(tag_name)-macOS-universal.\(ext)")
    }
}

enum GitHubReleases {
    static let repository = URL(string: "https://github.com/yhy0/FinderX")!
    private static let latestPage = repository.appendingPathComponent("releases/latest")
    private static let manifest = latestPage.appendingPathComponent("download/FinderX-update.json")
    private static let atom = repository.appendingPathComponent("releases.atom")
    private static let api = URL(string: "https://api.github.com/repos/yhy0/FinderX/releases/latest")!

    static func latest(using session: URLSession = .shared) async throws -> FinderXRelease {
        if let release = try? await fetch(manifest, using: session) { return release }
        if let release = try? await fetch(api, using: session) { return release }

        // Existing releases may lack a manifest when the anonymous API is rate-limited.
        var request = URLRequest(url: latestPage, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (_, response) = try await session.data(for: request)
        let releasePrefix = "/yhy0/FinderX/releases/tag/"
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let url = http.url, url.scheme == "https", url.host == repository.host,
              url.path.hasPrefix(releasePrefix) else { throw URLError(.badServerResponse) }
        let tag = url.lastPathComponent
        guard ReleaseVersion(tag) != nil else { throw URLError(.cannotParseResponse) }
        let notes = try? await publishedNotes(for: url, using: session)
        return FinderXRelease(tag_name: tag, body: notes, assets: [], draft: false, prerelease: false)
    }

    private static func publishedNotes(for url: URL, using session: URLSession) async throws -> String? {
        let request = URLRequest(url: atom, timeoutInterval: 12)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { return nil }
        let feed = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        for node in feed.rootElement()?.elements(forLocalName: "entry", uri: "http://www.w3.org/2005/Atom") ?? [] {
            let entryURL = node.elements(forLocalName: "link", uri: node.uri).first?.attribute(forName: "href")?.stringValue
            guard entryURL == url.absoluteString,
                  let html = node.elements(forLocalName: "content", uri: node.uri).first?.stringValue else { continue }
            let fragment = try XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
            let paragraphs = try fragment.nodes(forXPath: "//body/*").compactMap(\.stringValue)
            return paragraphs.joined(separator: "\n")
        }
        return nil
    }

    private static func fetch(_ url: URL, using session: URLSession) async throws -> FinderXRelease {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if url == api { request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { throw URLError(.badServerResponse) }
        let release = try JSONDecoder().decode(FinderXRelease.self, from: data)
        guard release.version != nil, release.prerelease != true, release.draft != true else { throw URLError(.cannotParseResponse) }
        return release
    }
}

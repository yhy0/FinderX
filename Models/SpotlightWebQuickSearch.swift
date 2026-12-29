import Foundation

/// Explicit local command aliases. A URL is constructed only from the chosen
/// provider and one encoded query parameter; no browser automation/network
/// request is performed while editing the command palette.
enum SpotlightWebSearchProvider: String, CaseIterable, Codable, Sendable {
    case github, google
    var name: String { self == .github ? "GitHub" : "Google" }
    var host: String { self == .github ? "github.com" : "www.google.com" }
    var defaultAlias: String { self == .github ? "gh" : "g" }
    var symbol: String { self == .github ? "chevron.left.forwardslash.chevron.right" : "globe" }
}

struct SpotlightWebQuickSearch: Equatable, Sendable {
    let provider: SpotlightWebSearchProvider
    let query: String
    let url: URL

    /// Alias must be one short ASCII token. An empty value disables a provider.
    /// Reserved palette commands must continue to reach their original handler.
    static func normalizedAlias(_ raw: String) -> String? {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if value.isEmpty { return "" }
        guard value.count<=16, value.first?.isASCII==true, value.first?.isLetter==true,
              value.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber || $0=="-" || $0=="_")}),
              !["port","kill","proc","uuid","now","date","time","random"].contains(value) else {return nil}
        return value
    }

    static func parse(_ input: String, githubAlias: String = "gh", googleAlias: String = "g") -> Self? {
        let source=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let separator=source.firstIndex(where:{$0.isWhitespace}) else{return nil}
        let alias=String(source[..<separator]).lowercased()
        let query=String(source[separator...]).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty, query.utf8.count<=4096,
              !query.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0) && $0 != "\t"}) else{return nil}
        let gh=normalizedAlias(githubAlias),g=normalizedAlias(googleAlias)
        guard gh != g || gh == "" else{return nil} // corrupted duplicate settings fail closed
        let provider:SpotlightWebSearchProvider
        if gh==alias {provider = .github}
        else if g==alias {provider = .google}
        else {return nil}
        var parts=URLComponents()
        parts.scheme="https";parts.host=provider.host;parts.path="/search"
        // Only RFC 3986 unreserved characters are left raw. In particular,
        // a literal + must be %2B rather than form-decoded as a space.
        let allowed=CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded=query.addingPercentEncoding(withAllowedCharacters:allowed) else{return nil}
        parts.percentEncodedQuery="q="+encoded+(provider == .github ? "&type=repositories":"")
        guard let url=parts.url else{return nil}
        return Self(provider:provider,query:query,url:url)
    }
}

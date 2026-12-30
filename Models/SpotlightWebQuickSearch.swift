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

/// 聚焦搜索本地目录路径直达解析结果。
/// 仅在本地文件系统存在且目标为目录（含指向目录的符号链接）时生效，零副作用。
struct SpotlightDirectDirectory: Equatable, Sendable {
    let url: URL
    let displayName: String
    let displayPath: String

    /// 判断去空白与成对引号后的原始输入是否具备本地路径前缀（`/` 或 `~`）。
    static func looksLikeLocalPath(_ input: String) -> Bool {
        let cleaned = stripWrappingQuotesAndWhitespace(input)
        guard !cleaned.isEmpty else { return false }
        return cleaned == "~" || cleaned.hasPrefix("~/") || cleaned.hasPrefix("/")
    }

    static func parse(_ input: String, fileManager: FileManager = .default) -> Self? {
        let stripped = stripWrappingQuotesAndWhitespace(input)
        guard !stripped.isEmpty, stripped.utf8.count <= 4096 else { return nil }
        guard !stripped.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        guard stripped == "~" || stripped.hasPrefix("~/") || stripped.hasPrefix("/") else { return nil }

        let unescaped = unescapeCommonShellCharacters(stripped)
        let homePath = fileManager.homeDirectoryForCurrentUser.path
        let expanded: String
        if unescaped == "~" {
            expanded = homePath
        } else if unescaped.hasPrefix("~/") {
            let suffix = String(unescaped.dropFirst(2))
            expanded = homePath.hasSuffix("/") ? homePath + suffix : homePath + "/" + suffix
        } else {
            expanded = unescaped
        }

        // 兼容带或不带尾部 `/` 的输入，仅保留根目录的单个 `/`。
        var normalized = expanded
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        guard normalized.hasPrefix("/") else { return nil }

        let url = URL(fileURLWithPath: normalized, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        // FileManager.fileExists(atPath:isDirectory:) 会自动跟随符号链接判断最终目标是否为目录。
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }

        let name = url.path == "/" ? "/" : url.lastPathComponent
        let displayPath: String
        if url.path == homePath {
            displayPath = "~"
        } else if url.path.hasPrefix(homePath + "/") {
            displayPath = "~" + String(url.path.dropFirst(homePath.count))
        } else {
            displayPath = url.path
        }
        return Self(url: url, displayName: name, displayPath: displayPath)
    }

    private static func stripWrappingQuotesAndWhitespace(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.count >= 2 {
            let first = text.first, last = text.last
            let paired = (first == "\"" && last == "\"")
                || (first == "'" && last == "'")
                || (first == "“" && last == "”")
            guard paired else { break }
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    /// 还原终端拖入或复制路径时常见的反斜杠转义（如 `\ `、`\(`、`\)`、`\&`、`\'`、`\"`、`\\`）。
    private static func unescapeCommonShellCharacters(_ input: String) -> String {
        guard input.contains("\\") else { return input }
        let escapable: Set<Character> = [" ", "(", ")", "&", "'", "\"", "[", "]", ";", "$", "#", "!", "~", "\\"]
        var result = ""
        result.reserveCapacity(input.count)
        var index = input.startIndex
        while index < input.endIndex {
            let ch = input[index]
            if ch == "\\" {
                let next = input.index(after: index)
                if next < input.endIndex, escapable.contains(input[next]) {
                    result.append(input[next])
                    index = input.index(after: next)
                    continue
                }
            }
            result.append(ch)
            index = input.index(after: index)
        }
        return result
    }
}

/// 聚焦搜索网址链接直达解析结果。
/// 严格区分显式协议、明确无协议网址与常见带扩展名文件名，防止将代码或文档名误判为网址。
struct SpotlightDirectURL: Equatable, Sendable {
    let url: URL
    let displayURL: String
    let hostDisplay: String

    /// 判断输入是否以显式 `http://` 或 `https://` 协议开头。
    static func hasExplicitHTTPProtocol(_ input: String) -> Bool {
        let lower = stripWrapping(input).lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    /// 常见文件扩展名黑名单：无协议且非 `www.` 开头时严禁将其后缀识别为网址顶级域。
    private static let fileExtensionBlacklist: Set<String> = [
        "swift", "m", "mm", "h", "c", "cc", "cpp", "cxx", "hpp", "hh",
        "rs", "go", "py", "rb", "js", "jsx", "ts", "tsx", "mjs", "cjs",
        "java", "kt", "kts", "cs", "php", "lua", "pl", "pm", "r", "dart", "scala",
        "sh", "zsh", "bash", "fish", "bat", "cmd", "ps1", "sql",
        "md", "markdown", "rst", "txt", "rtf", "csv", "tsv", "log", "out",
        "json", "jsonl", "ndjson", "yaml", "yml", "toml", "ini", "cfg", "conf", "env",
        "xml", "plist", "html", "htm", "xhtml", "css", "scss", "sass", "less", "svg",
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "ico", "icns", "tiff", "tif", "psd", "sketch", "fig",
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "pkg", "iso", "img",
        "app", "appex", "framework", "xcframework", "dylib", "a", "o", "so", "exe", "dll", "bin", "dat",
        "db", "sqlite", "sqlite3", "wal", "shm", "lock", "bak", "tmp", "swp",
        "pbxproj", "xcodeproj", "xcworkspace", "storyboard", "xib", "nib", "entitlements", "strings", "lproj", "modulemap",
        "mp3", "mp4", "mov", "m4a", "m4v", "wav", "flac", "aac", "ogg", "avi", "mkv", "webm",
        "ttf", "otf", "woff", "woff2", "pem", "crt", "cer", "csr", "p12", "pub", "diff", "patch", "wasm", "map", "dsym"
    ]

    /// 无协议且非 `www.` 开头时允许自动补全为网页的常见无冲突顶级域名白名单。
    private static let safeWebTLDWhitelist: Set<String> = [
        "com", "org", "net", "io", "dev", "ai", "co", "cn", "edu", "gov", "mil",
        "me", "tv", "gg", "xyz", "info", "biz", "tech", "cloud", "site", "online",
        "top", "vip", "store", "shop", "pro", "design", "blog", "wiki", "news",
        "live", "page", "link", "club", "fun", "run", "codes", "systems", "tools",
        "uk", "de", "jp", "fr", "ca", "au", "hk", "tw", "sg", "kr", "in", "ru",
        "eu", "us", "ch", "nl", "se", "no", "fi", "es", "it", "br", "mx", "cz",
        "at", "be", "dk", "nz", "za", "il", "tr", "ua", "ie", "pt", "gr", "hu"
    ]

    static func parse(_ input: String) -> Self? {
        let raw = stripWrapping(input)
        guard !raw.isEmpty, raw.utf8.count <= 4096 else { return nil }
        // 网址输入不应包含任何空白字符或控制字符，也避免与别名搜索或普通短语冲突。
        guard !raw.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }) else { return nil }
        // 本地路径前缀优先让位给路径直达逻辑。
        guard !raw.hasPrefix("/"), !raw.hasPrefix("~") else { return nil }

        let lower = raw.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return parseWithExplicitScheme(raw)
        }
        // 包含其它非 HTTP(S) 协议前缀（如 file://、javascript:、mailto:）时不作为网页直达。
        if hasNonHTTPURLScheme(raw) {
            return nil
        }
        return parseImplicitURL(raw)
    }

    private static func parseWithExplicitScheme(_ raw: String) -> Self? {
        guard let components = buildComponents(from: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              isValidHost(host, allowSingleLabelLocalhost: true, requireSafeWebTLD: false) else {
            return nil
        }
        if let port = components.port, !(1...65535).contains(port) { return nil }
        guard let url = components.url else { return nil }
        return makeResult(url: url, host: host, port: components.port)
    }

    private static func parseImplicitURL(_ raw: String) -> Self? {
        // 拆分主机（含可选端口）与后续路径/查询/锚点。
        let delimiterIndex = raw.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" })
        let authority = delimiterIndex.map { String(raw[..<$0]) } ?? raw
        let suffix = delimiterIndex.map { String(raw[$0...]) } ?? ""
        guard !authority.isEmpty, !authority.contains("@") else { return nil }

        // 解析 IPv6 字面量（如 [::1]:3000）或常规 host[:port]。
        let host: String
        let portString: String?
        if authority.hasPrefix("[") {
            guard let closeBracket = authority.firstIndex(of: "]") else { return nil }
            let ip6 = String(authority[authority.index(after: authority.startIndex)..<closeBracket])
            guard !ip6.isEmpty, ip6.contains(":"),
                  ip6.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return nil }
            let remainder = authority[authority.index(after: closeBracket)...]
            if remainder.isEmpty {
                portString = nil
            } else if remainder.hasPrefix(":") {
                portString = String(remainder.dropFirst())
            } else {
                return nil
            }
            host = "[\(ip6)]"
        } else if let colon = authority.lastIndex(of: ":") {
            // 多个冒号且无方括号属于非法主机或非网址标记。
            guard authority.firstIndex(of: ":") == colon else { return nil }
            host = String(authority[..<colon])
            portString = String(authority[authority.index(after: colon)...])
        } else {
            host = authority
            portString = nil
        }

        guard !host.isEmpty else { return nil }
        if let portString {
            guard !portString.isEmpty, portString.allSatisfy(\.isASCII),
                  let port = Int(portString), (1...65535).contains(port) else { return nil }
        }

        let lowerHost = host.lowercased()
        let scheme: String
        if lowerHost == "localhost" {
            // 单独输入 localhost 可能是搜索本地文件，仅带端口或路径时识别为本地服务网址。
            guard portString != nil || !suffix.isEmpty else { return nil }
            scheme = "http"
        } else if host.hasPrefix("[") {
            guard portString != nil || !suffix.isEmpty else { return nil }
            scheme = "http"
        } else if isValidIPv4(lowerHost) {
            // 明确 IPv4 网址（含 IP:端口 或 本机/内网 IP）。
            guard portString != nil || !suffix.isEmpty || isLocalOrPrivateIPv4(lowerHost) else { return nil }
            scheme = (isLocalOrPrivateIPv4(lowerHost) || portString != nil) ? "http" : "https"
        } else if lowerHost.hasPrefix("www.") {
            guard isValidHost(lowerHost, allowSingleLabelLocalhost: false, requireSafeWebTLD: false),
                  let tld = lowerHost.split(separator: ".").last.map(String.init),
                  !fileExtensionBlacklist.contains(tld) else { return nil }
            scheme = "https"
        } else {
            // 无协议且非 www. 开头：严格要求合法域名且命中无冲突网页顶级域，拦截所有常见源码/文档文件名。
            guard isValidHost(lowerHost, allowSingleLabelLocalhost: false, requireSafeWebTLD: true) else {
                return nil
            }
            scheme = "https"
        }

        let candidate = "\(scheme)://\(authority)\(suffix)"
        guard let components = buildComponents(from: candidate),
              let url = components.url,
              let resolvedHost = components.host, !resolvedHost.isEmpty else {
            return nil
        }
        return makeResult(url: url, host: resolvedHost, port: components.port)
    }

    private static func buildComponents(from raw: String) -> URLComponents? {
        if let direct = URLComponents(string: raw) {
            return direct
        }
        // 对含中文等非 ASCII 字符的合法路径/查询片段做定向编码，避免破坏已有 `%` 转义与保留字符。
        var allowed = CharacterSet.urlQueryAllowed
        allowed.formUnion(.urlPathAllowed)
        allowed.formUnion(.urlFragmentAllowed)
        allowed.insert(charactersIn: ":/?#[]@!$&'()*+,;=%-")
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URLComponents(string: encoded)
    }

    private static func hasNonHTTPURLScheme(_ raw: String) -> Bool {
        guard let colon = raw.firstIndex(of: ":") else { return false }
        let prefix = raw[..<colon]
        guard !prefix.isEmpty, let first = prefix.first, first.isASCII && first.isLetter else { return false }
        guard prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".") }) else {
            return false
        }
        let afterColon = raw[raw.index(after: colon)...]
        // `host:8080` 中冒号后为纯数字端口，不属于协议名；`scheme://` 或 `mailto:xxx` 才属于协议。
        if afterColon.hasPrefix("//") { return true }
        let portHead = afterColon.prefix(while: { $0 != "/" && $0 != "?" && $0 != "#" })
        if !portHead.isEmpty && portHead.allSatisfy(\.isNumber) { return false }
        // 若前缀为常见非网页协议则拒绝。
        let lowerPrefix = prefix.lowercased()
        return ["file", "ftp", "ftps", "mailto", "tel", "javascript", "data", "about", "ssh", "sftp", "finderx"].contains(lowerPrefix)
    }

    private static func isValidHost(_ host: String, allowSingleLabelLocalhost: Bool, requireSafeWebTLD: Bool) -> Bool {
        let lower = host.lowercased()
        if allowSingleLabelLocalhost && lower == "localhost" { return true }
        // URLComponents 对 IPv6 字面量返回的 host 可能不带方括号（如 "::1"），需兼容两种形态。
        if lower.contains(":"),
           lower.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." || $0 == "[" || $0 == "]" }) {
            return true
        }
        if isValidIPv4(lower) { return true }
        guard lower.contains("."), !lower.hasPrefix("."), !lower.hasSuffix("."), !lower.contains("..") else {
            return false
        }
        let labels = lower.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63,
                  !label.hasPrefix("-"), !label.hasSuffix("-"),
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
                return false
            }
        }
        guard let tld = labels.last.map(String.init),
              tld.count >= 2, tld.count <= 24,
              tld.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            return false
        }
        if requireSafeWebTLD {
            guard !fileExtensionBlacklist.contains(tld), safeWebTLDWhitelist.contains(tld) else {
                return false
            }
        }
        return true
    }

    private static func isValidIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            if part.count > 1 && part.hasPrefix("0") { return false }
            guard let num = Int(part), (0...255).contains(num) else { return false }
        }
        return true
    }

    private static func isLocalOrPrivateIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        if octets[0] == 127 || octets[0] == 10 || host == "0.0.0.0" { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        return false
    }

    private static func makeResult(url: URL, host: String, port: Int?) -> Self {
        let formattedHost = (host.contains(":") && !host.hasPrefix("[")) ? "[\(host)]" : host
        let hostDisplay = port.map { "\(formattedHost):\($0)" } ?? formattedHost
        return Self(url: url, displayURL: url.absoluteString, hostDisplay: hostDisplay)
    }

    private static func stripWrapping(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.count >= 2 {
            let first = text.first, last = text.last
            let paired = (first == "\"" && last == "\"")
                || (first == "'" && last == "'")
                || (first == "<" && last == ">")
                || (first == "“" && last == "”")
            guard paired else { break }
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}

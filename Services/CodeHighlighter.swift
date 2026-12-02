import Foundation
import JavaScriptCore

enum CodeLanguage: String {
    case swift, python, javascript, typescript, bash, json, yaml, c, cpp, rust, go, xml, css, markdown, sql

    init?(filename: String) {
        let name = filename.lowercased()
        switch (name as NSString).pathExtension {
        case "swift": self = .swift
        case "py", "pyw": self = .python
        case "js", "jsx", "mjs", "cjs": self = .javascript
        case "ts", "tsx", "mts", "cts": self = .typescript
        case "sh", "bash", "zsh": self = .bash
        case "json", "jsonl", "ndjson": self = .json
        case "yaml", "yml": self = .yaml
        case "c", "h": self = .c
        case "cc", "cpp", "cxx", "hpp": self = .cpp
        case "rs": self = .rust
        case "go": self = .go
        case "xml", "html", "plist": self = .xml
        case "css": self = .css
        case "md", "markdown": self = .markdown
        case "sql": self = .sql
        default:
            guard [".bashrc", ".bash_profile", ".zshrc", ".zprofile", ".profile"].contains(name) else { return nil }
            self = .bash
        }
    }

    var title: String {
        switch self {
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .bash: return "Shell"
        case .swift: return "Swift"
        case .python: return "Python"
        case .cpp: return "C++"
        case .rust: return "Rust"
        case .go: return "Go"
        case .markdown: return "Markdown"
        default: return rawValue.uppercased()
        }
    }
}

struct CodeDocument {
    static let maximumBytes = 256 * 1024
    let language: CodeLanguage
    let text: String

    static func read(_ url: URL, language: CodeLanguage) throws -> Self? {
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attributes.isRegularFile == true, (attributes.fileSize ?? 0) <= maximumBytes else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = try file.read(upToCount: maximumBytes + 1) ?? Data()
        guard bytes.count <= maximumBytes, !bytes.contains(0),
              let text = String(data: bytes, encoding: .utf8) else { return nil }
        // XML 1.0 does not preserve literal CRs in character data.
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return Self(language: language, text: normalized)
    }
}

struct CodeToken {
    enum Kind {
        case keyword, string, comment, number, name, meta

        init?(scope: String) {
            switch scope {
            case "keyword", "selector-tag", "title", "section": self = .keyword
            case "string", "regexp", "template-string", "quote": self = .string
            case "comment", "doctag": self = .comment
            case "number", "literal", "symbol": self = .number
            case "built_in", "type", "attr", "attribute", "function", "variable": self = .name
            case "meta", "addition", "deletion": self = .meta
            default: return nil
            }
        }
    }

    let range: NSRange
    let kind: Kind
}

final class CodeHighlighter {
    static let shared = CodeHighlighter()
    private let queue = DispatchQueue(label: "com.local.FinderX.code-highlighter", qos: .userInitiated)
    private lazy var engine: JSValue? = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let scriptURL = bundle.url(forResource: "highlight.min", withExtension: "js", subdirectory: "CodeHighlight"),
              let script = try? String(contentsOf: scriptURL, encoding: .utf8),
              let context = JSContext() else { return nil }

        // Only the bundled syntax rules are evaluated. The file is passed as an argument.
        context.evaluateScript(script, withSourceURL: scriptURL)
        return context.objectForKeyedSubscript("hljs")
    }()

    func tokens(for document: CodeDocument) -> [CodeToken] {
        queue.sync {
            guard let markup = engine?.invokeMethod("highlight", withArguments: [
                document.text, ["language": document.language.rawValue, "ignoreIllegals": true]
            ])?.forProperty("value")?.toString() else { return [] }
            let parser = XMLParser(data: Data(("<code>" + markup + "</code>").utf8))
            let collector = HighlightedText()
            parser.delegate = collector
            parser.shouldResolveExternalEntities = false
            return parser.parse() && collector.text == document.text ? collector.tokens : []
        }
    }
}

private final class HighlightedText: NSObject, XMLParserDelegate {
    private var scopes: [CodeToken.Kind?] = []
    private var length = 0
    private(set) var text = ""
    private(set) var tokens: [CodeToken] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        let scope = attributes["class"]?.split(separator: " ").first.map(String.init)
        let kind = scope.flatMap { CodeToken.Kind(scope: String($0.dropFirst("hljs-".count))) }
        scopes.append(kind ?? (scopes.last ?? nil))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        _ = scopes.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        let count = string.utf16.count
        if let kind = scopes.last ?? nil {
            tokens.append(CodeToken(range: NSRange(location: length, length: count), kind: kind))
        }
        length += count
        text += string
    }
}

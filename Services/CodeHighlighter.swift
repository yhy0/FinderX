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
        case "xml", "html", "htm", "xhtml", "plist": self = .xml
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
    private let bundle = {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }()
    private lazy var context = JSContext()
    private lazy var engine = loadLibrary("highlight.min", directory: "CodeHighlight", symbol: "hljs")
    private lazy var markdown = loadLibrary("markdown-it.min", directory: "Markdown", symbol: "markdownit")

    private func loadLibrary(_ name: String, directory: String, symbol: String) -> JSValue? {
        guard let url = bundle.url(forResource: name, withExtension: "js", subdirectory: directory),
              let script = try? String(contentsOf: url, encoding: .utf8), let context
        else { return nil }
        context.evaluateScript(script, withSourceURL: url)
        let value = context.objectForKeyedSubscript(symbol)
        return value?.isUndefined == false ? value : nil
    }

    private lazy var renderMarkdown: JSValue? = {
        guard let markdown, let context else { return nil }
        let factory = context.evaluateScript("""
            (function (markdownit, highlighter) {
                const parser = markdownit({
                    html: false,
                    highlight: function (source, language) {
                        if (highlighter && language && highlighter.getLanguage(language)) {
                            return highlighter.highlight(source, { language: language, ignoreIllegals: true }).value;
                        }
                        return "";
                    }
                });
                const renderImage = parser.renderer.rules.image;
                parser.renderer.rules.image = function (tokens, index, options, env, renderer) {
                    const token = tokens[index];
                    const localImage = env.readImage(token.attrGet("src") || "");
                    if (localImage) token.attrSet("src", localImage);
                    return renderImage(tokens, index, options, env, renderer);
                };
                return function (source, readImage) { return parser.render(source, { readImage: readImage }); };
            })
            """)
        return factory?.call(withArguments: [markdown, engine as Any? ?? NSNull()])
    }()

    func markdownHTML(for text: String, readImage: @escaping @convention(block) (String) -> String?) -> String? {
        queue.sync {
            // Only bundled code is evaluated. Document content enters as a string argument.
            guard let value = renderMarkdown?.call(withArguments: [text, readImage]), value.isString else { return nil }
            return value.toString()
        }
    }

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

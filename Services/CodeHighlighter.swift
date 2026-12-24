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
    static let defaultChunkBytes = maximumBytes
    // Keep repeated Load More bounded. This limits preview memory, not file access.
    static let maximumSourcePreviewBytes = 2 * 1024 * 1024
    static let maximumRenderedPreviewBytes = 1024 * 1024

    let language: CodeLanguage
    let text: String
    let totalBytes: Int64
    let loadedBytes: Int64
    let isTruncated: Bool

    init(
        language: CodeLanguage,
        text: String,
        totalBytes: Int64? = nil,
        loadedBytes: Int64? = nil,
        isTruncated: Bool = false
    ) {
        let utf8Count = Int64(text.utf8.count)
        self.language = language
        self.text = text
        self.totalBytes = totalBytes ?? utf8Count
        self.loadedBytes = loadedBytes ?? utf8Count
        self.isTruncated = isTruncated
    }

    var formattedByteProgress: String {
        let loaded = ByteCountFormatter.string(fromByteCount: loadedBytes, countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return isTruncated ? "\(loaded) / \(total)" : total
    }

    func appending(_ next: CodeDocument) -> CodeDocument {
        CodeDocument(
            language: language,
            text: text + next.text,
            totalBytes: next.totalBytes,
            loadedBytes: next.loadedBytes,
            isTruncated: next.isTruncated
        )
    }

    static func read(
        _ url: URL,
        language: CodeLanguage,
        maxBytes: Int = defaultChunkBytes,
        offset: UInt64 = 0,
        alignToNewline: Bool = true,
        maxLines: Int? = nil
    ) throws -> Self? {
        guard maxBytes > 0 else { return nil }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attributes.isRegularFile == true else { return nil }
        let totalBytes = Int64(max(0, attributes.fileSize ?? 0))
        if offset >= UInt64(totalBytes) {
            return Self(
                language: language,
                text: "",
                totalBytes: totalBytes,
                loadedBytes: totalBytes,
                isTruncated: false
            )
        }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        if offset > 0 {
            try file.seek(toOffset: offset)
        }
        let raw = try file.read(upToCount: maxBytes) ?? Data()
        guard !raw.contains(0) else { return nil }

        let reachedEOF = Int64(offset) + Int64(raw.count) >= totalBytes
        var slice = raw

        if !reachedEOF {
            slice = trimIncompleteTrailingUTF8(slice)
            if alignToNewline, let lastNewline = slice.lastIndex(of: 0x0A) {
                let alignedEnd = slice.index(after: lastNewline)
                if alignedEnd > slice.startIndex {
                    slice = slice[..<alignedEnd]
                }
            }
        }

        if let maxLines, maxLines > 0 {
            var count = 0
            for index in slice.indices where slice[index] == 0x0A {
                count += 1
                if count == maxLines {
                    slice = slice.prefix(through: index)
                    break
                }
            }
        }
        guard let text = String(data: slice, encoding: .utf8) else { return nil }
        // XML 1.0 does not preserve literal CRs in character data.
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let nextLoadedBytes = min(totalBytes, Int64(offset) + Int64(slice.count))
        return Self(
            language: language,
            text: normalized,
            totalBytes: totalBytes,
            loadedBytes: nextLoadedBytes,
            isTruncated: nextLoadedBytes < totalBytes
        )
    }

    /// Trims at most 3 trailing bytes if a multi-byte UTF-8 sequence was cut at a chunk boundary.
    private static func trimIncompleteTrailingUTF8(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        let count = data.count
        let inspectCount = min(4, count)
        var startIdx = count - 1
        var continuations = 0
        while startIdx >= count - inspectCount {
            let byte = data[data.index(data.startIndex, offsetBy: startIdx)]
            if (byte & 0xC0) == 0x80 {
                continuations += 1
                startIdx -= 1
            } else {
                let expectedLength: Int
                if (byte & 0x80) == 0x00 { expectedLength = 1 }
                else if (byte & 0xE0) == 0xC0 { expectedLength = 2 }
                else if (byte & 0xF0) == 0xE0 { expectedLength = 3 }
                else if (byte & 0xF8) == 0xF0 { expectedLength = 4 }
                else { return data }

                let actualLength = 1 + continuations
                if actualLength < expectedLength {
                    return data.prefix(startIdx)
                }
                return data
            }
        }
        return data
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
    private var context: JSContext?
    private var engine: JSValue?
    private var markdown: JSValue?
    private var renderMarkdown: JSValue?
    private var idleReleaseWork: DispatchWorkItem?
    private static let idleTimeout: TimeInterval = 12

    private func ensureContextLocked() -> JSContext? {
        scheduleIdleReleaseLocked()
        if let context { return context }
        let ctx = JSContext()
        context = ctx
        return ctx
    }

    private func ensureEngineLocked() -> JSValue? {
        if let engine { return engine }
        let loaded = loadLibraryLocked("highlight.min", directory: "CodeHighlight", symbol: "hljs")
        engine = loaded
        return loaded
    }

    private func ensureRenderMarkdownLocked() -> JSValue? {
        if let renderMarkdown { return renderMarkdown }
        guard let ctx = ensureContextLocked() else { return nil }
        if markdown == nil {
            markdown = loadLibraryLocked("markdown-it.min", directory: "Markdown", symbol: "markdownit")
        }
        guard let markdown else { return nil }
        let hljs = ensureEngineLocked()
        let factory = ctx.evaluateScript("""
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
        let fn = factory?.call(withArguments: [markdown, hljs as Any? ?? NSNull()])
        renderMarkdown = fn
        return fn
    }

    private func loadLibraryLocked(_ name: String, directory: String, symbol: String) -> JSValue? {
        guard let url = bundle.url(forResource: name, withExtension: "js", subdirectory: directory),
              let script = try? String(contentsOf: url, encoding: .utf8),
              let ctx = ensureContextLocked()
        else { return nil }
        ctx.evaluateScript(script, withSourceURL: url)
        let value = ctx.objectForKeyedSubscript(symbol)
        return value?.isUndefined == false ? value : nil
    }

    private func scheduleIdleReleaseLocked() {
        idleReleaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clearContextLocked()
        }
        idleReleaseWork = work
        queue.asyncAfter(deadline: .now() + Self.idleTimeout, execute: work)
    }

    private func clearContextLocked() {
        idleReleaseWork?.cancel()
        idleReleaseWork = nil
        renderMarkdown = nil
        markdown = nil
        engine = nil
        context = nil
    }

    /// Reclaims the JavaScriptCore VM heap (~25-35 MB) when idle or under memory pressure.
    func releaseIdleContext() {
        queue.async { [weak self] in
            self?.clearContextLocked()
        }
    }

    func markdownHTML(for text: String, readImage: @escaping @convention(block) (String) -> String?) -> String? {
        queue.sync {
            // Only bundled code is evaluated. Document content enters as a string argument.
            guard let fn = ensureRenderMarkdownLocked(),
                  let value = fn.call(withArguments: [text, readImage]),
                  value.isString else { return nil }
            return value.toString()
        }
    }

    func tokens(for document: CodeDocument, isCancelled: () -> Bool = { false }) -> [CodeToken] {
        guard !isCancelled() else { return [] }
        return queue.sync {
            // A cancelled request waiting behind another JS evaluation should never
            // consume a second full tokenization pass.
            guard !isCancelled() else { return [] }
            guard let markup = ensureEngineLocked()?.invokeMethod("highlight", withArguments: [
                document.text, ["language": document.language.rawValue, "ignoreIllegals": true]
            ])?.forProperty("value")?.toString() else { return [] }
            guard !isCancelled() else { return [] }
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

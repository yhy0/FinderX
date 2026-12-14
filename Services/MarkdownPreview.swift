import Foundation
import UniformTypeIdentifiers

enum MarkdownPreview {
    static func page(for url: URL) -> String? {
        guard let document = try? CodeDocument.read(url, language: .markdown) else { return nil }
        return page(for: document, baseDirectory: url.deletingLastPathComponent())
    }

    static func page(for document: CodeDocument, baseDirectory: URL? = nil) -> String? {
        let notice = document.isTruncated
            ? "<div class=\"stream-notice\">已流式加载 \(document.formattedByteProgress)，点击顶部「加载更多」继续读取。</div>"
            : ""
        return page(forMarkdown: document.text, baseDirectory: baseDirectory, footerHTML: notice)
    }

    static func page(forMarkdown text: String, baseDirectory: URL? = nil, footerHTML: String = "") -> String? {
        let reader: @convention(block) (String) -> String?
        if let dir = baseDirectory {
            let images = MarkdownImages(directory: dir)
            reader = { images.read($0) }
        } else {
            reader = { _ in nil }
        }
        guard let content = CodeHighlighter.shared.markdownHTML(for: text, readImage: reader) else { return nil }
        return """
            <!doctype html>
            <html>
            <head>
              <meta charset="utf-8">
              <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                :root { color-scheme: light dark; --rule: #8886; --muted: #8882; }
                html, body { background: transparent; }
                body { font: 14px/1.6 -apple-system, system-ui, sans-serif; padding: 22px 26px;
                       margin: auto; max-width: 860px; overflow-wrap: anywhere; }
                h1, h2, h3, h4, h5, h6 { line-height: 1.3; margin: 1.45em 0 .5em; }
                h1 { font-size: 2em; }
                h2 { font-size: 1.5em; }
                h1, h2 { border-bottom: 1px solid var(--rule); padding-bottom: .2em; }
                body > :first-child { margin-top: 0; }
                a { color: LinkText; }
                img { max-width: 100%; height: auto; }
                pre, code { font: 13px/1.5 ui-monospace, monospace; background: var(--muted); border-radius: 4px; }
                code { padding: .12em .28em; }
                pre { padding: 12px 14px; overflow: auto; overflow-wrap: normal; }
                pre code { padding: 0; background: none; }
                blockquote { border-inline-start: 3px solid var(--rule); margin-inline: 0; padding-inline: 14px; }
                hr { border: none; border-top: 1px solid var(--rule); }
                table { display: block; overflow-x: auto; border-collapse: collapse; }
                th, td { padding: 5px 10px; border: 1px solid var(--rule); }
                thead, tr:nth-child(even) { background: var(--muted); }
                .stream-notice { margin-top: 18px; padding: 10px 14px; text-align: center; font-size: 12px;
                                 color: #888; border: 1px dashed var(--rule); border-radius: 8px; }
                .hljs-keyword, .hljs-selector-tag, .hljs-title { color: #8747ae; }
                .hljs-string, .hljs-regexp { color: #a12637; }
                .hljs-comment { color: #667267; }
                .hljs-number, .hljs-literal { color: #225bb0; }
                .hljs-attr, .hljs-type, .hljs-name { color: #087b75; }
                @media (prefers-color-scheme: dark) {
                  .hljs-keyword, .hljs-selector-tag, .hljs-title { color: #d7a0eb; }
                  .hljs-string, .hljs-regexp { color: #f1a2a9; }
                  .hljs-comment { color: #a5b6a5; }
                  .hljs-number, .hljs-literal { color: #9fc4ff; }
                  .hljs-attr, .hljs-type, .hljs-name { color: #82d1c9; }
                }
              </style>
            </head>
            <body>\(content)\(footerHTML)</body>
            </html>
            """
    }
}

private final class MarkdownImages {
    private let directory: URL
    private let prefix: String
    private var remainingBytes = 8 * 1024 * 1024

    init(directory: URL) {
        self.directory = URL(fileURLWithPath: directory.resolvingSymlinksInPath().path, isDirectory: true)
        let path = self.directory.path
        prefix = path.hasSuffix("/") ? path : path + "/"
    }

    func read(_ source: String) -> String? {
        guard remainingBytes > 0, !source.isEmpty,
              let url = URL(string: source, relativeTo: directory)?.absoluteURL, url.isFileURL
        else { return nil }
        let file = url.resolvingSymlinksInPath()
        guard file.path.hasPrefix(prefix),
              let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
              let mime = type.preferredMIMEType,
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= remainingBytes,
              let handle = try? FileHandle(forReadingFrom: file)
        else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: size + 1), data.count == size else { return nil }
        remainingBytes -= data.count
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }
}

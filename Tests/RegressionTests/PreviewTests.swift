import XCTest
@testable import FinderX

final class PreviewTests: XCTestCase {
    func testSingleSourceUsesHighlightAndMixedSelectionUsesQuickLook() {
        let code = URL(fileURLWithPath: "/fixtures/Example.SWIFT")
        let image = URL(fileURLWithPath: "/fixtures/Image.svg")
        XCTAssertEqual(PreviewSelection([code]).codeLanguage, .swift)
        XCTAssertNil(PreviewSelection([image]).codeLanguage)
        XCTAssertNil(PreviewSelection([code, image]).codeLanguage)
        XCTAssertTrue(PreviewSelection([code]).shouldClose(previous: PreviewSelection([code]), isVisible: true))
        XCTAssertFalse(PreviewSelection([image]).shouldClose(previous: PreviewSelection([code]), isVisible: true))
        XCTAssertFalse(PreviewSelection([code]).shouldClose(previous: PreviewSelection([code]), isVisible: false))
    }

    func testHTMLUsesPageAndSourcePreviewOnlyForASingleFile() {
        let html = URL(fileURLWithPath: "/fixtures/page.HTML")
        let htm = URL(fileURLWithPath: "/fixtures/page.htm")
        let xhtml = URL(fileURLWithPath: "/fixtures/page.xhtml")
        let folder = URL(fileURLWithPath: "/fixtures/folder.html", isDirectory: true)

        for file in [html, htm, xhtml] {
            XCTAssertEqual(PreviewSelection([file]).renderedDocument?.file, file)
            XCTAssertEqual(PreviewSelection([file]).codeLanguage, .xml)
        }

        XCTAssertNil(PreviewSelection([folder]).renderedDocument?.file)
        XCTAssertNil(PreviewSelection([html, htm]).renderedDocument?.file)
        XCTAssertNil(PreviewSelection([URL(fileURLWithPath: "/fixtures/config.xml")]).renderedDocument?.file)
    }

    func testMarkdownUsesRenderedPreviewAndKeepsItsSourceLanguage() {
        for extensionName in ["md", "MARKDOWN"] {
            let file = URL(fileURLWithPath: "/fixtures/readme.\(extensionName)")
            XCTAssertEqual(PreviewSelection([file]).renderedDocument?.format, .markdown)
            XCTAssertEqual(PreviewSelection([file]).codeLanguage, .markdown)
            XCTAssertNil(PreviewSelection([file, file]).renderedDocument)
        }
    }

    func testArchiveSelectionDetectsSupportedSingleArchiveFilesOnly() {
        let zip = URL(fileURLWithPath: "/fixtures/release.ZIP")
        let tarGz = URL(fileURLWithPath: "/fixtures/source.tar.gz")
        let sevenZ = URL(fileURLWithPath: "/fixtures/assets.7z")
        let rar = URL(fileURLWithPath: "/fixtures/backup.rar")
        let folder = URL(fileURLWithPath: "/fixtures/folder.zip", isDirectory: true)
        let plain = URL(fileURLWithPath: "/fixtures/notes.txt")

        for archive in [zip, tarGz, sevenZ, rar] {
            XCTAssertEqual(PreviewSelection([archive]).archiveFile, archive)
        }
        XCTAssertNil(PreviewSelection([folder]).archiveFile)
        XCTAssertNil(PreviewSelection([plain]).archiveFile)
        XCTAssertNil(PreviewSelection([zip, tarGz]).archiveFile)
    }

    func testMarkdownRendersTablesAndHighlightsCodeWithoutRawHTML() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let fixture = """
            # 内容

            | 项目 | 数量 |
            | --- | ---: |
            | 文件 | 2 |

            ```swift
            let value = 2
            ```

            ![示例](images/sample.png)

            <script>alert(1)</script>

            [invalid](javascript:alert(1))
            """
        try Data(fixture.utf8).write(to: url)
        let page = try XCTUnwrap(MarkdownPreview.page(for: url))
        XCTAssertTrue(page.contains("<h1>内容</h1>"))
        XCTAssertTrue(page.contains("<table>"))
        XCTAssertTrue(page.contains("<span class=\"hljs-keyword\">let</span>"))
        XCTAssertTrue(page.contains("src=\"images/sample.png\""))
        XCTAssertTrue(page.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertFalse(page.contains("href=\"javascript:"))
    }

    func testMarkdownEmbedsImagesFromTheDocumentDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let documents = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = documents.appendingPathComponent("README.md")
        let image = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1\" height=\"1\"/>".utf8)
        try image.write(to: documents.appendingPathComponent("local.svg"))
        try image.write(to: root.appendingPathComponent("outside.svg"))
        try Data("![local](local.svg)\n![outside](../outside.svg)".utf8).write(to: document)

        let page = try XCTUnwrap(MarkdownPreview.page(for: document))
        let embedded = "src=\"data:image/svg+xml;base64,\(image.base64EncodedString())\""
        XCTAssertEqual(page.components(separatedBy: embedded).count - 1, 1)
        XCTAssertTrue(page.contains("img-src data:"))
    }

    func testHighlightUsesPackagedGrammarAndPreservesUnicodeAndEscapedText() {
        let source = "let greeting = \"👋 <&>'\"\n// comment"
        let document = CodeDocument(language: .swift, text: source)
        let tokens = CodeHighlighter.shared.tokens(for: document)
        let text = source as NSString
        XCTAssertTrue(tokens.contains { $0.kind == .keyword && text.substring(with: $0.range) == "let" })
        XCTAssertTrue(tokens.contains { $0.kind == .comment && text.substring(with: $0.range).contains("comment") })
        XCTAssertTrue(tokens.contains { $0.kind == .string })
        XCTAssertTrue(tokens.allSatisfy { NSMaxRange($0.range) <= text.length })
    }

    func testCoreLanguagesProduceTokens() {
        let examples: [(CodeLanguage, String)] = [
            (.python, "def f():\n  return True"), (.javascript, "const a = 12;"), (.typescript, "const x: number = 42;"),
            (.bash, "if test -f 'foo'; then echo 1; fi"), (.json, "{\"enabled\": true}"), (.yaml, "a: true")
        ]
        for (language, source) in examples {
            XCTAssertFalse(CodeHighlighter.shared.tokens(for: .init(language: language, text: source)).isEmpty, language.title)
        }
    }

    func testCodeReadIsBoundedAndRejectsBinaryFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 65, count: CodeDocument.maximumBytes + 1).write(to: url)
        XCTAssertNil(try CodeDocument.read(url, language: .swift))
        try Data([65, 0, 66]).write(to: url)
        XCTAssertNil(try CodeDocument.read(url, language: .swift))
    }
}

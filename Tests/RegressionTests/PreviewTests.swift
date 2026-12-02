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

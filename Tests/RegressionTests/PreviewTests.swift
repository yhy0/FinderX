import AppKit
import QuickLookUI
import XCTest
@testable import FinderX

final class PreviewTests: XCTestCase {
    func testQuickLookAnchorUsesWholeVisibleIconAndRejectsClippedOrMissingOrigin() {
        let viewport = CGRect(x: 100, y: 70, width: 640, height: 400)
        let icon = CGRect(x: 112, y: 80, width: 17, height: 17)
        XCTAssertEqual(QuickLookSourceAnchor.visibleIconFrame(icon, in: viewport), icon)
        XCTAssertNil(QuickLookSourceAnchor.visibleIconFrame(icon.offsetBy(dx: 0, dy: -15), in: viewport))
        XCTAssertNil(QuickLookSourceAnchor.visibleIconFrame(icon.offsetBy(dx: -20, dy: 0), in: viewport))
        XCTAssertNil(QuickLookSourceAnchor.visibleIconFrame(.zero, in: viewport))
    }

    @MainActor
    func testNativeQuickLookClosesToRequestedVisibleIcon() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PREVIEW_LIVE"] == "1" else { throw XCTSkip("Opt-in native Quick Look fixture") }
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXPreviewAnchor-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aD90AAAAASUVORK5CYII="))
        let files = (0..<80).map { root.appendingPathComponent(String(format: "fixture-%02d.png", $0)) }
        for url in files { try png.write(to: url) }
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root)
        let window = NSPanel(contentRect: CGRect(x: 100, y: 150, width: 700, height: 400),
                             styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = pane
        window.setContentSize(CGSize(width: 700, height: 400))
        window.orderFrontRegardless()
        let preview = FilePreviewController.shared
        defer {
            preview.closeEntryPreviewIfOwned(by: window)
            pane.setUpdatesPaused(true)
            window.orderOut(nil); window.contentViewController = nil; window.close()
        }
        pane.setBrowsingMode(.list, persist: false)
        pane.setPresentationActive(true)
        pane.navigate(to: root)
        func outline(in view: NSView) -> NSOutlineView? {
            if let outline = view as? NSOutlineView { return outline }
            return view.subviews.lazy.compactMap { outline(in: $0) }.first
        }
        let list = try XCTUnwrap(outline(in: pane.view))
        let deadline = Date().addingTimeInterval(5)
        while list.numberOfRows < files.count, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        pane.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(list.numberOfRows, files.count)
        list.scrollRowToVisible(0)
        list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let target = try XCTUnwrap((list.item(atRow: 1) as? FileNode)?.item)
        let selected = try XCTUnwrap((list.item(atRow: 0) as? FileNode)?.item)
        pane.quickLookItems([target])
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        let native = try XCTUnwrap(QLPreviewPanel.shared())
        XCTAssertTrue(preview.hasVisibleEntryPreview(ownedBy: window))
        let anchor = preview.previewPanel(native, sourceFrameOnScreenFor: target.url as NSURL)
        let other = preview.previewPanel(native, sourceFrameOnScreenFor: selected.url as NSURL)
        XCTAssertGreaterThan(anchor.width, 0)
        XCTAssertLessThanOrEqual(anchor.width, 24)
        XCTAssertLessThanOrEqual(anchor.height, 24)
        XCTAssertNotEqual(anchor, other, "The native source must be the requested item, not the current selection")
        // Actual sort direction is user-configurable; use a realized index
        // outside the visible range rather than assuming the last name is offscreen.
        let visibleRange = list.rows(in: list.visibleRect)
        let offscreenRow = try XCTUnwrap((0..<list.numberOfRows).first { !NSLocationInRange($0, visibleRange) })
        let offscreenItem = try XCTUnwrap((list.item(atRow: offscreenRow) as? FileNode)?.item)
        XCTAssertEqual(preview.previewPanel(native, sourceFrameOnScreenFor: offscreenItem.url as NSURL), .zero)
        pane.quickLookItems([target])
        let closeDeadline = Date().addingTimeInterval(2)
        while preview.hasVisibleEntryPreview(ownedBy: window), Date() < closeDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(preview.hasVisibleEntryPreview(ownedBy: window), "Native dismissal should finish without reopening")
        XCTAssertEqual(preview.previewPanel(native, sourceFrameOnScreenFor: target.url as NSURL), anchor)
        print("QUICKLOOK_NATIVE iconAnchor=\(anchor.width)x\(anchor.height) retainedOnDismissal=true")
    }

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

    func testCodeReadStreamsLargeFilesCleanlyAndRejectsBinaryFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }

        // Large UTF-8 file with multi-byte characters and newlines streams in bounded chunks.
        let line = "let greeting = \"你好世界👋\"\n"
        let repeated = String(repeating: line, count: 12_000) // > 256 KB
        try Data(repeated.utf8).write(to: url)

        let first = try XCTUnwrap(try CodeDocument.read(url, language: .swift))
        XCTAssertTrue(first.isTruncated)
        XCTAssertLessThanOrEqual(first.loadedBytes, Int64(CodeDocument.defaultChunkBytes))
        XCTAssertEqual(first.totalBytes, Int64(repeated.utf8.count))
        XCTAssertTrue(first.text.hasSuffix("\n"))

        let second = try XCTUnwrap(try CodeDocument.read(url, language: .swift, offset: UInt64(first.loadedBytes)))
        let merged = try first.appending(second)
        XCTAssertEqual(merged.loadedBytes, second.loadedBytes)
        XCTAssertTrue(merged.text.hasPrefix(first.text))

        // Binary files containing NUL bytes are still rejected.
        try Data([65, 0, 66]).write(to: url)
        XCTAssertNil(try CodeDocument.read(url, language: .swift))
    }

    func testCodeContinuationRejectsSameSizeReplacementAndRecoversWithFreshRead() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FXCodeVersion-\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("old\nold\nold\n".utf8).write(to: url)
        let original = try XCTUnwrap(CodeDocument.read(url, language: .swift, maxBytes: 4))
        let version = try XCTUnwrap(original.sourceVersion)
        try Data("new\nnew\nnew\n".utf8).write(to: url, options: .atomic)
        XCTAssertThrowsError(try CodeDocument.read(url, language: .swift, maxBytes: 4,
            offset: UInt64(original.loadedBytes), expectedVersion: version)) { error in
            XCTAssertEqual(error as? CodeSourceReadError, .sourceChanged)
        }
        let newChunk = try XCTUnwrap(CodeDocument.read(url, language: .swift, maxBytes: 4,
            offset: UInt64(original.loadedBytes)))
        XCTAssertThrowsError(try original.appending(newChunk))
        let fresh = try XCTUnwrap(CodeDocument.read(url, language: .swift, maxBytes: 4))
        let next = try XCTUnwrap(CodeDocument.read(url, language: .swift, maxBytes: 8,
            offset: UInt64(fresh.loadedBytes), expectedVersion: fresh.sourceVersion))
        XCTAssertEqual(try fresh.appending(next).text, "new\nnew\nnew\n")
        XCTAssertFalse(try fresh.appending(next).isTruncated)
    }

    func testCodeContinuationRejectsInPlaceEditDeletionAndWrongOffset() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FXCodeVersion-\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("one\ntwo\nthree\n".utf8).write(to: url)
        let original = try XCTUnwrap(CodeDocument.read(url, language: .swift, maxBytes: 4))
        let wrong = try XCTUnwrap(CodeDocument.read(url, language: .swift, maxBytes: 4))
        XCTAssertThrowsError(try original.appending(wrong))
        let file = try FileHandle(forWritingTo: url)
        try file.write(contentsOf: Data("xxx\n".utf8)); try file.close()
        XCTAssertThrowsError(try CodeDocument.read(url, language: .swift,
            offset: UInt64(original.loadedBytes), expectedVersion: original.sourceVersion))
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try CodeDocument.read(url, language: .swift,
            offset: UInt64(original.loadedBytes), expectedVersion: original.sourceVersion))
    }

    @MainActor
    func testNativeSourcePreviewReloadsAfterReplacementWithoutMixingChunks() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PREVIEW_LIVE"] == "1" else {
            throw XCTSkip("Opt-in native source preview fixture")
        }
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FXPreviewReload-\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: url) }
        let old = String(repeating: "// OLD fixture data\n", count: 16_000)
        try Data(old.utf8).write(to: url)
        let owner = NSPanel(contentRect: NSRect(x: 120, y: 150, width: 500, height: 260),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        let preview = FilePreviewController()
        defer { preview.closeEntryPreviewIfOwned(by: owner); owner.close() }
        func wait(_ seconds: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            repeat {
                if condition() { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            } while Date() < deadline
            return condition()
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func views() -> [NSView] {
            guard let panel = NSApp.windows.first(where: { preview.isPreviewWindow($0, openedFrom: owner) && $0.isVisible }),
                  let content = panel.contentView else { return [] }
            return descendants(content)
        }
        func button(_ title: String) -> NSButton? {
            views().compactMap { $0 as? NSButton }.first { $0.title == title && !$0.isHidden && $0.isEnabled }
        }
        func text() -> String { views().compactMap { $0 as? NSTextView }.first?.string ?? "" }
        preview.toggle([url], relativeTo: owner)
        XCTAssertTrue(wait { text().contains("OLD fixture") && button(L("加载更多", "Load More")) != nil })
        try Data("// NEW only\n".utf8).write(to: url, options: .atomic)
        try XCTUnwrap(button(L("加载更多", "Load More"))).performClick(nil)
        XCTAssertTrue(wait { button(L("重新读取", "Reload Source")) != nil })
        XCTAssertFalse(text().contains("OLD fixture"))
        try XCTUnwrap(button(L("重新读取", "Reload Source"))).performClick(nil)
        XCTAssertTrue(wait { text() == "// NEW only\n" })
        XCTAssertNil(button(L("加载更多", "Load More")))
    }

    func testJSONLUsesRenderedPreviewAndStreamsAcrossChunks() throws {
        for ext in ["jsonl", "NDJSON"] {
            let file = URL(fileURLWithPath: "/fixtures/session.\(ext)")
            XCTAssertEqual(PreviewSelection([file]).renderedDocument?.format, .jsonl)
            XCTAssertEqual(PreviewSelection([file]).codeLanguage, .json)
            XCTAssertNil(PreviewSelection([file, file]).renderedDocument)
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let sample = """
            {"role":"user","type":"message","text":"hello <world>"}
            not valid json line
            [1, 2, 3]
            {"role":"assistant","status":"ok","tokens":42}
            """
        try Data(sample.utf8).write(to: url)

        let first = try XCTUnwrap(JSONLPreview.loadInitial(from: url, maxBytes: 80))
        XCTAssertTrue(first.document.isTruncated)
        XCTAssertEqual(first.records.count, 2)
        XCTAssertEqual(first.records[0].lineNumber, 1)
        XCTAssertEqual(first.records[0].summaryChips.first?.key, "role")
        XCTAssertEqual(first.records[0].summaryChips.first?.value, "user")
        XCTAssertTrue(first.records[1].kind.isInvalid)

        let full = try XCTUnwrap(JSONLPreview.loadMore(from: url, state: first, maxBytes: 4096))
        XCTAssertFalse(full.document.isTruncated)
        XCTAssertEqual(full.records.count, 4)
        XCTAssertEqual(full.records[2].lineNumber, 3)
        XCTAssertEqual(full.records[3].lineNumber, 4)
        XCTAssertEqual(full.invalidCount, 1)

        let html = JSONLPreview.renderHTML(for: full)
        XCTAssertTrue(html.contains("#1"))
        XCTAssertTrue(html.contains("&lt;world&gt;"))
        XCTAssertTrue(html.contains("Invalid JSON"))
        XCTAssertTrue(html.contains("4 条记录"))
    }
}

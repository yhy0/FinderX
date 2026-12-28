import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class ProgressiveSourcePreviewTests: XCTestCase {
    @MainActor
    func testProgressiveHighlightPreservesSourceSelectionAndChunkBoundaries() {
        _ = NSApplication.shared
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        CodePreviewText.configure(view)
        let first = CodeDocument(language: .swift, text: "let 🐱 = 1\n")
        let second = CodeDocument(language: .swift, text: "var x = 2\n")
        CodePreviewText.render(first, tokens: [], in: view)
        XCTAssertEqual(view.string, first.text)
        CodePreviewText.append(second, tokens: [], in: view)
        let selection = NSRange(location: 0, length: 3)
        view.setSelectedRange(selection)
        let tokens = [CodeToken(range: NSRange(location: 0, length: 3), kind: .keyword),
                      CodeToken(range: NSRange(location: 100, length: 1), kind: .number)]
        CodePreviewText.applyHighlightBatch(tokens[...], offset: first.text.utf16.count,
                                            chunkLength: second.text.utf16.count, in: view)
        XCTAssertEqual(view.string, first.text + second.text)
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .textColor)
        XCTAssertEqual(view.textStorage?.attribute(.foregroundColor, at: first.text.utf16.count, effectiveRange: nil) as? NSColor, .systemPurple)
    }

    @MainActor
    func testNativeSourceFirstPaintAndProgressiveColoring() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PREVIEW_LIVE"] == "1" else {
            throw XCTSkip("Opt-in isolated native preview")
        }
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FXProgressive-\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: url) }
        let contents = (0..<20_000).map { "let value\($0) = \($0) // bounded preview fixture\n" }.joined()
        try Data(contents.utf8).write(to: url)
        let owner = NSPanel(contentRect: NSRect(x: 120, y: 150, width: 500, height: 260),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        let preview = FilePreviewController()
        defer { preview.closeEntryPreviewIfOwned(by: owner); owner.close() }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func textView() -> NSTextView? {
            guard let panel = NSApp.windows.first(where: { preview.isPreviewWindow($0, openedFrom: owner) && $0.isVisible }),
                  let content = panel.contentView else { return nil }
            return descendants(content).compactMap { $0 as? NSTextView }.first
        }
        func wait(_ condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(8)
            repeat {
                if condition() { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            } while Date() < deadline
            return condition()
        }
        let start = CACurrentMediaTime()
        preview.toggle([url], relativeTo: owner)
        XCTAssertTrue(wait { textView()?.string.hasPrefix("let value0") == true })
        let first = CACurrentMediaTime()
        let view = try XCTUnwrap(textView())
        let selection = NSRange(location: 4, length: 6)
        view.setSelectedRange(selection)
        XCTAssertTrue(wait {
            view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemPurple
        })
        XCTAssertEqual(view.selectedRange(), selection)
        print(String(format: "SOURCE_PROGRESSIVE firstText=%.2fms firstColor=%.2fms", (first-start)*1000, (CACurrentMediaTime()-start)*1000))
    }
}

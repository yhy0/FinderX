import Foundation
import XCTest
@testable import FinderX

final class DiffPreviewSafetyTests: XCTestCase {
    func testDetachedDirectoryDiffRespectsAlreadyCancelledParent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-DiffCancel-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let left = root.appendingPathComponent("left", isDirectory: true)
        let right = root.appendingPathComponent("right", isDirectory: true)
        for folder in [left, right] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: folder.appendingPathComponent("file.txt"))
        }
        let caller = Task {
            while !Task.isCancelled { await Task.yield() }
            return await DirectoryDiffService.compare(leftRoot: left, rightRoot: right, options: DirectoryDiffOptions())
        }
        caller.cancel()
        let result = await caller.value
        XCTAssertTrue(result.entries.isEmpty)
        XCTAssertEqual(result.totalDiffCount, 0)
        XCTAssertEqual(result.sameCount, 0)
    }

    func testTextDiffBudgetAndCommonEdges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-TextDiffBudget-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let left = root.appendingPathComponent("left.txt"), right = root.appendingPathComponent("right.txt")
        let lines = (0..<6000).map { "left-\($0)" }
        try Data(lines.joined(separator: "\n").utf8).write(to: left)
        try Data((0..<6000).map { "different-\($0)" }.joined(separator: "\n").utf8).write(to: right)
        let bounded = await FileDiffEngine.compareFiles(leftURL: left, rightURL: right)
        guard case .tooComplex(let l, let r) = bounded else { return XCTFail("Expected complexity budget") }
        XCTAssertEqual(l, 6000)
        XCTAssertEqual(r, 6000)
        var edited = lines
        edited[4000] = "changed"
        try Data(edited.joined(separator: "\n").utf8).write(to: right)
        let sparse = await FileDiffEngine.compareFiles(leftURL: left, rightURL: right)
        guard case .text(let rows, let added, let removed, let modified) = sparse else { return XCTFail("Sparse change must still compare") }
        XCTAssertEqual(rows.count, 6000)
        XCTAssertEqual(added + removed + modified, 1)
        XCTAssertEqual(rows[4000].leftLineNumber, 4001)
        XCTAssertEqual(rows[4000].rightText, "changed")
    }

    func testFileDiffParentCancellation() async throws {
        let caller = Task {
            while !Task.isCancelled { await Task.yield() }
            let url = URL(fileURLWithPath: "/nonexistent-FinderX-regression-fixture")
            return await FileDiffEngine.compareFiles(leftURL: url, rightURL: url)
        }
        caller.cancel()
        guard case .cancelled = await caller.value else { return XCTFail("Cancelled comparison must not publish a binary/text result") }
    }

    func testJSONLPhysicalLineBudgetDoesNotSkipBytesBetweenPages() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-JSONLBudget-\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let lines = (0..<5000).map { "{\"n\":\($0),\"text\":\"你好\"}\n" }
        try Data(lines.joined().utf8).write(to: file)
        var state = try XCTUnwrap(JSONLPreview.loadInitial(from: file))
        XCTAssertEqual(state.totalPhysicalLinesLoaded, 1000)
        XCTAssertEqual(state.document.text, lines.prefix(1000).joined())
        for _ in 0..<3 { state = try XCTUnwrap(JSONLPreview.loadMore(from: file, state: state)) }
        XCTAssertEqual(state.totalPhysicalLinesLoaded, JSONLPreview.maximumPreviewRecords)
        XCTAssertEqual(state.records.count, JSONLPreview.maximumPreviewRecords)
        XCTAssertEqual(state.document.text, lines.prefix(JSONLPreview.maximumPreviewRecords).joined())
        XCTAssertTrue(state.document.isTruncated)
        let capped = try XCTUnwrap(JSONLPreview.loadMore(from: file, state: state))
        XCTAssertEqual(capped.document.loadedBytes, state.document.loadedBytes)
    }

    func testCancelledHighlightSkipsWork() {
        let doc = CodeDocument(language: .swift, text: "let x = 42")
        XCTAssertTrue(CodeHighlighter.shared.tokens(for: doc, isCancelled: { true }).isEmpty)
    }
}

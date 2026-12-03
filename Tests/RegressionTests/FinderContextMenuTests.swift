import AppKit
import XCTest
@testable import FinderX

final class FinderContextMenuTests: XCTestCase {
    @MainActor
    func testFinderMenuUsesFileActionsAndAnExplicitRevealDestination() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("source.txt")
        try Data("content".utf8).write(to: url)
        let item = try XCTUnwrap(FileItem(url: url))
        let handler = FinderContextMenuActions(directory: directory) { _, _ in nil }
        var didReveal = false
        let menu = ContextMenuBuilder.buildMenu(for: [item], handler: handler) { didReveal = true }

        XCTAssertTrue(menu.items.contains { $0.title == L("压缩…", "Compress…") })
        let reveal = try XCTUnwrap(menu.items.first { $0.title == L("在 Finder X 中定位", "Reveal in Finder X") })
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(reveal.action), to: reveal.target, from: reveal))
        XCTAssertTrue(didReveal)
    }

    @MainActor
    func testFinderBackgroundMenuHasFolderActionsWithoutWorkspaceControls() {
        let handler = FinderContextMenuActions(directory: FileManager.default.temporaryDirectory) { _, _ in nil }
        let menu = ContextMenuBuilder.buildMenu(for: [], handler: handler, openInFinderX: {})

        XCTAssertTrue(menu.items.contains { $0.title == "新建" && $0.hasSubmenu })
        XCTAssertTrue(menu.items.contains { $0.title == L("在 Finder X 中打开", "Open in Finder X") })
        XCTAssertFalse(menu.items.contains { $0.title == "排序方式" })
    }
}

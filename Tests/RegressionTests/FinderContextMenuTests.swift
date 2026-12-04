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
    func testOpenWithMenuShowsApplicationIconsForFilesAndFolders() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("source.txt")
        try Data("content".utf8).write(to: url)
        let handler = FinderContextMenuActions(directory: directory) { _, _ in nil }

        for targetURL in [url, directory] {
            let item = try XCTUnwrap(FileItem(url: targetURL))
            let workspace = NSWorkspace.shared
            let defaultApp = try XCTUnwrap(workspace.urlForApplication(toOpen: targetURL))
            let candidates = [defaultApp] + workspace.urlsForApplications(toOpen: targetURL)
            let expectedPaths = Set(candidates.map { $0.standardizedFileURL.path })

            let menu = ContextMenuBuilder.buildMenu(for: [item], handler: handler)
            let submenu = try XCTUnwrap(menu.items.first { $0.title == L("打开方式", "Open With") }?.submenu)
            let applicationItems = submenu.items.filter { !$0.isSeparatorItem }
            let applicationPaths = try applicationItems.map {
                try XCTUnwrap($0.representedObject as? URL).standardizedFileURL.path
            }

            XCTAssertEqual(applicationPaths.first, defaultApp.standardizedFileURL.path)
            XCTAssertTrue(applicationItems.first?.title.hasSuffix(L("（默认）", " (Default)")) == true)
            XCTAssertEqual(submenu.items.filter(\.isSeparatorItem).count, expectedPaths.count > 1 ? 1 : 0)
            XCTAssertEqual(applicationPaths.count, expectedPaths.count)
            XCTAssertEqual(Set(applicationPaths), expectedPaths)
            for applicationItem in applicationItems {
                let image = try XCTUnwrap(applicationItem.image)
                XCTAssertTrue(image.isValid)
                XCTAssertFalse(image.isTemplate)
                if #available(macOS 27, *) {
                    XCTAssertEqual(applicationItem.value(forKey: "preferredImageVisibility") as? NSNumber, 1)
                }
            }
        }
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

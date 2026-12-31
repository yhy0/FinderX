import AppKit
import XCTest
@testable import FinderX

@MainActor
final class DockHoverThumbnailDropTests: XCTestCase {
    private func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }

    private func syntheticImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 320, height: 200))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: 320, height: 200).fill()
        image.unlockFocus()
        return image
    }

    private func anchor(on screen: NSScreen) -> CGRect {
        CGRect(x: screen.visibleFrame.midX - 24, y: screen.frame.minY + 4, width: 48, height: 48)
    }

    private func identified(_ root: NSView, _ id: String) -> [NSView] {
        descendants(root).filter { $0.identifier?.rawValue == id }
    }

    func testThumbnailPolicyNeverCapturesWithoutPermissionOrForMinimizedWindows() {
        XCTAssertFalse(DockHoverThumbnailPolicy.shouldCapture(permissionGranted: false, minimized: false, windowID: 42))
        XCTAssertFalse(DockHoverThumbnailPolicy.shouldCapture(permissionGranted: true, minimized: true, windowID: 42))
        XCTAssertFalse(DockHoverThumbnailPolicy.shouldCapture(permissionGranted: true, minimized: false, windowID: nil))
        XCTAssertTrue(DockHoverThumbnailPolicy.shouldCapture(permissionGranted: true, minimized: false, windowID: 42))
        let size = DockHoverThumbnailPolicy.thumbnailPixelSize(for: CGSize(width: 1600, height: 1000))
        XCTAssertLessThanOrEqual(max(size.width, size.height), DockHoverThumbnailPolicy.maxPixelEdge)
        XCTAssertEqual(size.width / size.height, 1.6, accuracy: 0.02)
    }

    func testPreviewCardsRenderSyntheticThumbnailsAndMinimizedBadge() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let panel = try XCTUnwrap(hover.renderThumbnailFixture(anchor: anchor(on: screen), screen: screen, count: 3,
                                                               minimizedIndices: [2], permissionGranted: true,
                                                               thumbnails: [0: syntheticImage(), 1: syntheticImage(), 2: syntheticImage()]))
        XCTAssertTrue(hover.thumbnailFixturePreviewCards)
        let root = try XCTUnwrap(panel.contentView)
        root.layoutSubtreeIfNeeded()
        let cards = hover.thumbnailFixtureCards
        XCTAssertEqual(cards.count, 3)
        XCTAssertEqual(identified(cards[0], "dockHover.thumbnail").count, 1)
        XCTAssertEqual(identified(cards[1], "dockHover.thumbnail").count, 1)
        // Minimized windows have no live bitmap: app icon + badge instead.
        XCTAssertEqual(identified(cards[2], "dockHover.thumbnail").count, 0)
        XCTAssertEqual(identified(cards[2], "dockHover.fallbackIcon").count, 1)
        let badge = try XCTUnwrap(identified(cards[2], "dockHover.minimizedBadge").first as? NSTextField)
        XCTAssertEqual(badge.stringValue, L("已最小化", "Minimized"))
        for card in cards {
            XCTAssertGreaterThanOrEqual(card.frame.width, 128)
            XCTAssertGreaterThan(card.frame.height, 80)
            XCTAssertTrue(card.hitTest(CGPoint(x: card.frame.midX, y: card.frame.midY)) === card)
        }
        XCTAssertTrue(screen.visibleFrame.intersects(panel.frame))
        snapshot(root, "thumbnails")
    }

    private func snapshot(_ root: NSView, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["FINDERX_DOCK_THUMB_OUTPUT"],
              let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("dock-hover-\(name).png"))
    }

    func testNoScreenRecordingPermissionFallsBackToIconTitleCards() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let panel = try XCTUnwrap(hover.renderThumbnailFixture(anchor: anchor(on: screen), screen: screen, count: 3,
                                                               minimizedIndices: [1], permissionGranted: false,
                                                               thumbnails: [0: syntheticImage()]))
        let root = try XCTUnwrap(panel.contentView)
        root.layoutSubtreeIfNeeded()
        let cards = hover.thumbnailFixtureCards
        XCTAssertEqual(cards.count, 3)
        for card in cards {
            XCTAssertTrue(identified(card, "dockHover.thumbnail").isEmpty, "No capture without permission")
            XCTAssertEqual(identified(card, "dockHover.fallbackIcon").count, 1)
            XCTAssertEqual(identified(card, "dockHover.cardTitle").count, 1)
        }
        XCTAssertEqual(identified(cards[1], "dockHover.minimizedBadge").count, 1)
        XCTAssertTrue(identified(cards[0], "dockHover.minimizedBadge").isEmpty)
        XCTAssertTrue((cards[1].accessibilityHelp() ?? "").contains(L("已最小化", "Minimized")))
        snapshot(root, "fallback")
    }

    func testDropTargetingSelectsCardUnderPointerAndRejectsGaps() {
        let frames = [CGRect(x: 0, y: 0, width: 160, height: 130),
                      CGRect(x: 168, y: 0, width: 160, height: 130),
                      CGRect(x: 0, y: 138, width: 160, height: 130)]
        XCTAssertEqual(DockHoverFileDropPolicy.targetIndex(at: CGPoint(x: 20, y: 20), frames: frames), 0)
        XCTAssertEqual(DockHoverFileDropPolicy.targetIndex(at: CGPoint(x: 300, y: 60), frames: frames), 1)
        XCTAssertEqual(DockHoverFileDropPolicy.targetIndex(at: CGPoint(x: 40, y: 200), frames: frames), 2)
        XCTAssertNil(DockHoverFileDropPolicy.targetIndex(at: CGPoint(x: 164, y: 20), frames: frames))
        XCTAssertNil(DockHoverFileDropPolicy.targetIndex(at: CGPoint(x: 20, y: 134), frames: frames))
    }

    func testFileURLFilteringAcceptsFilesAndRejectsNonFileDrags() {
        let pasteboard = NSPasteboard(name: .init("FinderXDockHoverDropTests." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([NSURL(fileURLWithPath: "/tmp/a.txt"), NSURL(fileURLWithPath: "/tmp/b.txt")])
        let files = DockHoverFileDropPolicy.fileURLs(on: pasteboard)
        XCTAssertEqual(files.map(\.lastPathComponent), ["a.txt", "b.txt"])
        XCTAssertTrue(DockHoverFileDropPolicy.accepts(fileURLs: files))

        pasteboard.clearContents()
        pasteboard.setString("just text", forType: .string)
        let none = DockHoverFileDropPolicy.fileURLs(on: pasteboard)
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(DockHoverFileDropPolicy.accepts(fileURLs: none))
    }

    func testHoveringCardDuringFileDragSpringLoadsThatWindow() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        _ = try XCTUnwrap(hover.renderThumbnailFixture(anchor: anchor(on: screen), screen: screen, count: 3,
                                                       minimizedIndices: [1], permissionGranted: false, fileDrag: true))
        let ids = hover.thumbnailFixtureRowIDs
        XCTAssertEqual(ids.count, 3)
        XCTAssertNotNil(hover.thumbnailFixtureDropGrid)
        hover.thumbnailFixtureTarget(ids[1])
        XCTAssertNil(hover.fileDragRaisedWindow, "Spring-load waits for the dwell")
        let deadline = Date().addingTimeInterval(5)
        while hover.fileDragRaisedWindow == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        XCTAssertEqual(hover.fileDragRaisedWindow, ids[1])
        // Leaving the card before the dwell cancels the pending raise.
        hover.thumbnailFixtureTarget(ids[2])
        hover.thumbnailFixtureTarget(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(DockHoverFileDropPolicy.springLoadDelay + 0.2))
        XCTAssertEqual(hover.fileDragRaisedWindow, ids[1])
    }

    func testMultiFileDropOnCardOpensWithTargetAppAndClosesPanel() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        var opened: [[URL]] = []
        hover.fileDropOpener = { _, urls in opened.append(urls) }
        _ = try XCTUnwrap(hover.renderThumbnailFixture(anchor: anchor(on: screen), screen: screen, count: 2,
                                                       minimizedIndices: [1], permissionGranted: true, fileDrag: true))
        let ids = hover.thumbnailFixtureRowIDs
        let urls = [URL(fileURLWithPath: "/tmp/one.txt"), URL(fileURLWithPath: "/tmp/two.txt")]
        XCTAssertFalse(hover.thumbnailFixtureDrop(ids[0], urls: []), "Non-file drop is rejected")
        XCTAssertFalse(hover.thumbnailFixtureDrop(UUID(), urls: urls), "Unknown row is rejected")
        XCTAssertTrue(opened.isEmpty)
        XCTAssertTrue(hover.thumbnailFixturePanelVisible)
        XCTAssertTrue(hover.thumbnailFixtureDrop(ids[1], urls: urls))
        let deadline = Date().addingTimeInterval(2)
        while opened.isEmpty && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        XCTAssertEqual(opened, [urls])
        XCTAssertFalse(hover.thumbnailFixturePanelVisible)
        XCTAssertFalse(hover.fileDragSessionActive)
    }

    func testEndingFileDragSessionDoesNotLeakHoverPanel() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        _ = try XCTUnwrap(hover.renderThumbnailFixture(anchor: anchor(on: screen), screen: screen, count: 2,
                                                       permissionGranted: false, fileDrag: true))
        XCTAssertTrue(hover.fileDragPanelVisibleForTesting)
        hover.endFileDragSession()
        XCTAssertFalse(hover.thumbnailFixturePanelVisible)
        XCTAssertFalse(hover.fileDragSessionActive)
        XCTAssertFalse(hover.fileDragPointerInsidePanel(NSEvent.mouseLocation))
        hover.thumbnailFixtureBeginFileDrag()
        hover.endFileDragSession()
        XCTAssertFalse(hover.fileDragSessionActive)
    }
}

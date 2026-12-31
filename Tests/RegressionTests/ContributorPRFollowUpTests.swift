import AppKit
import XCTest
@testable import FinderX

/// Follow-up coverage for the issues fixed after merging contributor PRs #3 and #4.
final class ContributorPRFollowUpTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderX-PRFollowUp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants($0) }
    }

    // MARK: Cloud badges

    func testCloudBadgesOnlyShowMeaningfulStates() {
        XCTAssertFalse(CloudSyncStatus.none.showsBadge)
        XCTAssertFalse(CloudSyncStatus.synced.showsBadge, "Already-synced local files must not carry a badge")
        XCTAssertNil(CloudSyncStatus.synced.badgeImage(pointSize: 11, isDark: false))
        for status in [CloudSyncStatus.cloudOnly, .syncing, .excluded, .error] {
            XCTAssertTrue(status.showsBadge, "\(status) should show a subtle badge")
            XCTAssertNotNil(status.badgeImage(pointSize: 11, isDark: true))
        }
    }

    func testCloudResolverUsesOnlyPublicResourceKeys() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("local.txt")
        try Data("x".utf8).write(to: file)
        XCTAssertEqual(CloudSyncStatusResolver.status(for: file, isDirectory: false), CloudSyncStatus.none)
        XCTAssertEqual(CloudSyncStatusResolver.status(for: dir, isDirectory: true), CloudSyncStatus.none)
        XCTAssertTrue(FileItem.cloudResourceKeys.contains(.ubiquitousItemHasUnresolvedConflictsKey))
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(
            of: "Tests/RegressionTests/ContributorPRFollowUpTests.swift",
            with: "Services/DirectoryContents.swift"), encoding: .utf8)
        XCTAssertFalse(source.contains("FPItemManager"), "Private FileProvider API must not be used")
    }

    // MARK: Directory cache

    @MainActor
    func testCacheInvalidationDropsUnopenedCachedDirectories() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let child = root.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)

        let notifications = NotificationCenter()
        let store = DirectoryContents(read: { _ in [] }, observeDisk: false, notifications: notifications)
        let loaded = expectation(description: "initial read")
        let token = store.observe(child) { snapshot in
            if case .success = snapshot { loaded.fulfill() }
        }
        await fulfillment(of: [loaded], timeout: 5)
        store.removeObserver(token, from: child)
        XCTAssertNotNil(store.cachedItems(for: child))

        notifications.post(name: .directoryContentsDidChange, object: root.standardizedFileURL)
        XCTAssertTrue(waitUntil { store.cachedItems(for: child) == nil },
                      "Mutating a parent must invalidate cached snapshots of unopened child directories")
    }

    @MainActor
    func testCachedDirectoryIsRevalidatedWhenReopened() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        var readCount = 0
        let store = DirectoryContents(read: { _ in
            readCount += 1
            return []
        }, observeDisk: false)
        let first = expectation(description: "first read")
        let token1 = store.observe(dir) { if case .success = $0 { first.fulfill() } }
        await fulfillment(of: [first], timeout: 5)
        store.removeObserver(token1, from: dir)
        XCTAssertEqual(readCount, 1)

        var deliveries = 0
        let cached = expectation(description: "cached delivery")
        let revalidated = expectation(description: "revalidated delivery")
        let token2 = store.observe(dir) { snapshot in
            guard case .success = snapshot else { return }
            deliveries += 1
            if deliveries == 1 { cached.fulfill() }
            if deliveries == 2 { revalidated.fulfill() }
        }
        await fulfillment(of: [cached, revalidated], timeout: 5)
        XCTAssertEqual(readCount, 2, "Reopening a cached directory must revalidate it in the background")
        store.removeObserver(token2, from: dir)
    }

    // MARK: Remote detection

    func testRemoteDetectionFollowsSymlinksAndLocalPathsStayLocal() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("target", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertFalse(NetworkServerService.isRemoteVolume(link))
        XCTAssertFalse(NetworkServerService.isRemoteVolume(URL(fileURLWithPath: "/")))
    }

    // MARK: Breadcrumb icons

    @MainActor
    func testBreadcrumbKeepsSpecializedFolderIcons() throws {
        _ = NSApplication.shared
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: downloads.path))
        let bar = BreadcrumbBarView(frame: NSRect(x: 0, y: 0, width: 640, height: 28))
        let window = NSPanel(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 28),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = bar
        defer { window.orderOut(nil) }
        bar.update(url: downloads)
        bar.layoutSubtreeIfNeeded()

        let button = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSButton }.first { $0.toolTip == downloads.path && $0.title != "▸" })
        let image = try XCTUnwrap(button.image)
        XCTAssertTrue(waitUntil {
            guard let current = button.image else { return false }
            return current.tiffRepresentation == FileIconCache.shared.icon(forPath: downloads.path, pointSize: 14).tiffRepresentation
        }, "Downloads breadcrumb must use its specialized folder icon, not a generic folder")
        _ = image
        let generic = FileIconCache.shared.icon(for: .folder, pointSize: 14)
        let specialized = FileIconCache.shared.icon(forPath: downloads.path, pointSize: 14)
        if generic.tiffRepresentation != specialized.tiffRepresentation {
            XCTAssertNotEqual(button.image?.tiffRepresentation, generic.tiffRepresentation)
        }
    }

    // MARK: Sidebar AirDrop & Trash

    func testSidebarAirDropTooltipExplainsClickAndDrop() {
        let tip = SidebarViewController.airDropTooltip
        XCTAssertTrue(tip.contains("选中") || tip.contains("selected"))
        XCTAssertTrue(tip.contains("拖") || tip.contains("drop"))
    }

    func testTrashDirectoryDetection() {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        XCTAssertTrue(FilePaneViewController.isTrashDirectory(trash))
        XCTAssertTrue(FilePaneViewController.isTrashDirectory(trash.appendingPathComponent("sub")))
        XCTAssertFalse(FilePaneViewController.isTrashDirectory(FileManager.default.homeDirectoryForCurrentUser))
    }

    // MARK: Cached navigation

    @MainActor
    func testEnteringCachedDirectoryScrollsBackToTop() throws {
        _ = NSApplication.shared
        let parent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let child = parent.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        for idx in 0..<60 {
            try Data(count: 16).write(to: parent.appendingPathComponent(String(format: "p-%02d.txt", idx)))
            try Data(count: 16).write(to: child.appendingPathComponent(String(format: "c-%02d.txt", idx)))
        }

        let pane = FilePaneViewController(paneIndex: 0, initialURL: child)
        pane.setBrowsingMode(.list, persist: false)
        let panel = NSPanel(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 300),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentViewController = pane
        panel.layoutIfNeeded()
        defer { panel.orderOut(nil); panel.contentViewController = nil }

        func findScrollAndOutline(in root: NSView) -> (NSScrollView, NSOutlineView)? {
            if let sv = root as? NSScrollView, let ov = sv.documentView as? NSOutlineView { return (sv, ov) }
            for sub in root.subviews { if let found = findScrollAndOutline(in: sub) { return found } }
            return nil
        }
        let (scrollView, outlineView) = try XCTUnwrap(findScrollAndOutline(in: pane.view))
        XCTAssertTrue(waitUntil { outlineView.numberOfRows >= 60 })

        // Leave the child (it is now cached), scroll the parent down, then re-enter the cached child.
        pane.navigate(to: parent)
        XCTAssertTrue(waitUntil { outlineView.numberOfRows >= 61 })
        panel.layoutIfNeeded()
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: 400))
        scrollView.reflectScrolledClipView(clip)
        XCTAssertGreaterThan(clip.bounds.origin.y, 0)

        pane.navigate(to: child)
        XCTAssertTrue(waitUntil { outlineView.numberOfRows == 60 })
        panel.layoutIfNeeded()
        XCTAssertTrue(waitUntil { abs(clip.bounds.origin.y - (-clip.contentInsets.top)) <= 1.0 },
                      "Entering a cached directory is a navigation and must scroll to the top, got \(clip.bounds.origin.y)")
    }

    @MainActor
    func testSwitchingBetweenCachedEmptyDirectoriesUpdatesBreadcrumb() throws {
        _ = NSApplication.shared
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("empty-a", isDirectory: true)
        let b = root.appendingPathComponent("empty-b", isDirectory: true)
        try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)

        let pane = FilePaneViewController(paneIndex: 0, initialURL: a)
        pane.setBrowsingMode(.list, persist: false)
        let panel = NSPanel(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 300),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentViewController = pane
        panel.layoutIfNeeded()
        defer { panel.orderOut(nil); panel.contentViewController = nil }

        func crumbShows(_ url: URL) -> Bool {
            guard let bar = descendants(pane.view).compactMap({ $0 as? BreadcrumbBarView }).first else { return false }
            return descendants(bar).compactMap { $0 as? NSButton }.contains { $0.toolTip == url.path && $0.title == url.lastPathComponent }
        }
        pane.navigate(to: b)
        XCTAssertTrue(waitUntil { crumbShows(b) })
        pane.navigate(to: a) // cached
        XCTAssertTrue(waitUntil { crumbShows(a) && !crumbShows(b) }, "Returning to cached empty folder A must show A")
        pane.navigate(to: b) // cached
        XCTAssertTrue(waitUntil { crumbShows(b) && !crumbShows(a) }, "Switching to cached empty folder B must show B, not stale A")
    }
}

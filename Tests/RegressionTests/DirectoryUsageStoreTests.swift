import AppKit
import XCTest
@testable import FinderX

final class DirectoryUsageStoreTests: XCTestCase {
    private func fixtureDefaults() -> (UserDefaults, String) {
        let suite = "FinderX.DirectoryUsageTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    private func folder(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

    @MainActor
    func testRankPreservesNameRelevanceAndLearnsWithinSameTier() throws {
        let (defaults, suite) = fixtureDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DirectoryUsageStore(defaults: defaults)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func directory(_ path: String) throws -> FileItem {
            let url = root.appendingPathComponent(path, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return try XCTUnwrap(FileItem(url: url))
        }
        let contentOnly = try directory("random")
        let contains = try directory("backup-TaiE-PI-old")
        let prefix = try directory("TaiE-PI-archive")
        let coldExact = try directory("one/TaiE-PI")
        let frequent = try directory("two/TaiE-PI")
        for _ in 0..<20 { store.recordVisit(contentOnly.url); store.recordVisit(prefix.url) }
        for _ in 0..<4 { store.recordVisit(frequent.url) }
        let input = [contentOnly, contains, prefix, coldExact, frequent]
        XCTAssertEqual(store.snapshot().rank(input, keyword: "taie-pi"), [frequent, coldExact, prefix, contains, contentOnly])
        XCTAssertEqual(store.snapshot().candidateURLs(matching: "TAIE-PI", scope: root), [frequent.url, prefix.url])
        XCTAssertEqual(store.snapshot().candidateURLs(matching: "taie-pi", scope: root.appendingPathComponent("one")), [])
        XCTAssertEqual(store.snapshot().candidateURLs(matching: "taie-pi", scope: root.appendingPathComponent("tw")), [])
        XCTAssertEqual(store.snapshot().candidateURLs(matching: "", scope: root), [])
        XCTAssertEqual(store.snapshot().candidateURLs(matching: "taie-pi", scope: root, limit: 1), [frequent.url])
        XCTAssertEqual(DirectoryUsageSnapshot.nameTier("TaiE-PI.md", keyword: "taiE-pi"), 3)
        XCTAssertEqual(DirectoryUsageSnapshot.nameTier("TaiE-PI", keyword: "taiE-pi", isFolder: true), 4)
    }

    @MainActor
    func testPersistenceBoundExpiryAndPrivacyControls() {
        let (defaults, suite) = fixtureDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let key = "visits"
        let store = DirectoryUsageStore(defaults: defaults, key: key, maxEntries: 2, expiration: 40 * 86_400,
                                        persistenceDelay: 60, now: { now })
        let a = folder("/Users/fixture/project")
        let b = folder("/Users/fixture/rare")
        let c = folder("/Users/fixture/new")
        for _ in 0..<10 { store.recordVisit(a) }
        store.recordVisit(b)
        now.addTimeInterval(14 * 86_400)
        store.recordVisit(c)
        store.recordVisit(folder("/Volumes/remote"), isRemote: true)
        store.recordVisit(folder("/Users/fixture/.Trash/private"))
        store.recordVisit(URL(string: "https://example.invalid/private")!)
        store.recordVisit(folder("/"))
        let snap = store.snapshot()
        XCTAssertEqual(Set(snap.entries.map(\.path)), Set([a.path, c.path]))
        XCTAssertEqual(snap.score(for: a), 5, accuracy: 0.01)
        XCTAssertNil(defaults.data(forKey: key), "Navigation bursts should not synchronously write history")
        store.flush()
        let restored = DirectoryUsageStore(defaults: defaults, key: key, maxEntries: 2, expiration: 40 * 86_400, now: { now })
        XCTAssertEqual(restored.snapshot().entries, snap.entries)
        now.addTimeInterval(41 * 86_400)
        XCTAssertTrue(restored.snapshot().entries.isEmpty)
        restored.recordVisit(c)
        restored.setEnabled(false)
        restored.recordVisit(a)
        XCTAssertTrue(restored.snapshot().entries.isEmpty)
        XCTAssertNil(defaults.data(forKey: key))
        restored.setEnabled(true)
        XCTAssertTrue(restored.snapshot().entries.isEmpty)
        restored.recordVisit(c)
        restored.clear()
        XCTAssertNil(defaults.data(forKey: key))
        XCTAssertTrue(restored.snapshot().entries.isEmpty)
        store.clear()
    }

    @MainActor
    func testRealPaneSuccessfulNavigationNotRefreshRestoreOrFailure() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let a = root.appendingPathComponent("A", isDirectory: true)
        let b = root.appendingPathComponent("B", isDirectory: true)
        let invalid = root.appendingPathComponent("missing", isDirectory: true)
        for url in [a, b] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data([1]).write(to: url.appendingPathComponent("fixture.txt"))
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let (defaults, suite) = fixtureDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixed = Date()
        let store = DirectoryUsageStore(defaults: defaults, now: { fixed })
        let pane = FilePaneViewController(paneIndex: 0, initialURL: a, folderSizesEnabled: { false }, directoryUsage: store)
        defer { pane.setUpdatesPaused(true); store.clear() }
        pane.view.frame = .init(x: 0, y: 0, width: 840, height: 480)
        pane.setBrowsingMode(.list, persist: false)
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        func wait(_ condition: () -> Bool) -> Bool {
            // DirectoryContents schedules on the main queue; under a busy CI
            // runner the first snapshot can arrive after several seconds.
            let deadline = Date().addingTimeInterval(8)
            while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return condition()
        }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }
        XCTAssertTrue(wait { list.numberOfRows == 1 })
        XCTAssertTrue(store.snapshot().entries.isEmpty, "Initial restored tab is not a visit")
        pane.navigate(to: b)
        XCTAssertTrue(wait { store.snapshot().score(for: b) == 1 })
        pane.refreshDirectory()
        pane.navigate(to: b)
        pane.setUpdatesPaused(true)
        pane.setUpdatesPaused(false)
        settle()
        XCTAssertEqual(store.snapshot().score(for: b), 1)
        pane.goBack()
        XCTAssertTrue(wait { store.snapshot().score(for: a) == 1 })
        pane.goForward()
        XCTAssertTrue(wait { store.snapshot().score(for: b) == 2 })
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let retry = try XCTUnwrap(descendants(pane.view).compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("chooseDirectory") })
        pane.navigate(to: invalid)
        XCTAssertTrue(wait { !retry.isHidden }, "Wait for the actual native directory error")
        XCTAssertEqual(store.snapshot().score(for: invalid), 0)
        try FileManager.default.createDirectory(at: invalid, withIntermediateDirectories: true)
        try Data([2]).write(to: invalid.appendingPathComponent("fixture.txt"))
        pane.refreshDirectory()
        XCTAssertTrue(wait { retry.isHidden && list.numberOfRows == 1 })
        XCTAssertEqual(store.snapshot().score(for: invalid), 0, "A failed navigation followed by background recovery is not a visit")
        pane.noteExplicitDirectoryOpen()
        XCTAssertTrue(wait { store.snapshot().score(for: invalid) == 1 }, "Explicit launcher reopen of loaded pane is a visit")
    }
}

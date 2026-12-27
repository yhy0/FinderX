import AppKit
import XCTest
@testable import FinderX

/// Runs the actual workspace host/controller in-process, against isolated
/// storage and directories. Never launches or quits Finder X or orders a
/// window on screen. It does not claim signed-app startup/permission E2E.
final class WorkspaceSessionEntryTests: XCTestCase {
    @MainActor
    private func fixture(_ body: (URL, UserDefaults) throws -> Void) throws {
        _ = NSApplication.shared
        let suite = "FinderXTests.WorkspaceSession.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderXWorkspaceSession-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        for name in ["Documents", "Desktop", "Downloads", "a", "b", "c", "d"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name, isDirectory: true),
                                                    withIntermediateDirectories: false)
        }
        try body(root, defaults)
    }

    private func save(_ session: PersistedTabSession, to defaults: UserDefaults) throws {
        defaults.set(try JSONEncoder().encode(session), forKey: AppStorageKeys.workspaceTabSession)
    }

    private func read(_ defaults: UserDefaults) throws -> PersistedTabSession {
        let data = try XCTUnwrap(defaults.data(forKey: AppStorageKeys.workspaceTabSession))
        return try JSONDecoder().decode(PersistedTabSession.self, from: data)
    }

    private func workspace(_ id: UUID, root: URL, title: String, active: Int = 0,
                           layout: WorkspaceLayout = .one) -> PersistedTabItem {
        PersistedTabItem(id: id, kind: .workspace, customTitle: title, colorTag: .blue, isPinned: false,
                         layoutRaw: layout.rawValue,
                         panePaths: ["a", "b", "c", "d"].map { root.appendingPathComponent($0).path },
                         activePaneIndex: active)
    }

    @MainActor
    private func makeHost(root: URL, defaults: UserDefaults) -> WorkspaceTabHostViewController {
        let host = WorkspaceTabHostViewController(sessionDefaults: defaults, sessionHomeDirectory: root)
        host.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        host.view.layoutSubtreeIfNeeded()
        // Initial zero-frame loading must defer layout, not skip the eventual
        // workspace viewport once AppKit supplies actual geometry.
        let content = host.activeWorkspaceGrid.view.bounds
        XCTAssertGreaterThan(content.width, 0)
        XCTAssertGreaterThan(content.height, 0)
        return host
    }

    @MainActor
    private func waitForSelection(_ file: URL, in pane: FilePaneViewController) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if pane.selectedFileItems().map({ $0.url.standardizedFileURL }) == [file.standardizedFileURL] { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        } while Date() < deadline
        return false
    }

    // workspace.session.lazy-preservation: reload/reopen after a sibling change.
    @MainActor
    func testInactiveWorkspaceRestoreSurvivesPersistenceAndDuplication() throws {
        try fixture { root, defaults in
            let first = UUID(), lazy = UUID()
            let second = workspace(lazy, root: root, title: "Inactive workspace", active: 2, layout: .three)
            try save(PersistedTabSession(tabs: [workspace(first, root: root, title: "Active workspace"), second],
                                        activeTabID: first), to: defaults)
            let host = makeHost(root: root, defaults: defaults)
            defer { host.stopBackgroundTasks() }
            XCTAssertEqual(host.activeTabDisplayTitle, "Active workspace")
            XCTAssertEqual(host.activeWorkspaceGrid.currentPanePaths, second.panePaths!)
            // Only the visible workspace should have been materialized.
            XCTAssertEqual(host.children.compactMap { $0 as? QuadGridViewController }.count, 1)
            host.togglePinTab(first)
            let stored = try XCTUnwrap(read(defaults).tabs.first { $0.id == lazy })
            XCTAssertEqual(stored.panePaths, second.panePaths)
            XCTAssertEqual(stored.activePaneIndex, 2)
            host.duplicateWorkspaceTab(lazy)
            XCTAssertEqual(host.activeWorkspaceGrid.activePaneIndex, 2)
            XCTAssertEqual(host.activeWorkspaceGrid.currentPanePaths, second.panePaths!)
            XCTAssertEqual(host.activeWorkspaceGrid.layout, .three)
            let afterDuplicate = try read(defaults)
            XCTAssertEqual(afterDuplicate.tabs.count, 3)
            XCTAssertEqual(afterDuplicate.tabs.first?.id, first)
            XCTAssertEqual(afterDuplicate.tabs.first?.isPinned, true)
            XCTAssertEqual(afterDuplicate.tabs.first { $0.id == lazy }?.panePaths, second.panePaths)
            host.stopBackgroundTasks()
            let restored = makeHost(root: root, defaults: defaults)
            defer { restored.stopBackgroundTasks() }
            XCTAssertEqual(restored.activeWorkspaceGrid.activePaneIndex, 2)
            XCTAssertEqual(restored.activeWorkspaceGrid.currentPanePaths, second.panePaths!)
        }
    }

    // workspace.session.folder-entry: real producer -> host -> FilePane -> directory observation -> selected native row.
    @MainActor
    func testFolderEntryDeduplicatesSelectsAndCloseRestoresWorkspace() throws {
        try fixture { root, defaults in
            let first = UUID()
            try save(PersistedTabSession(tabs: [workspace(first, root: root, title: "Workspace fixture")],
                                        activeTabID: first), to: defaults)
            let folder = root.appendingPathComponent("b", isDirectory: true)
            let a = folder.appendingPathComponent("first.txt"), b = folder.appendingPathComponent("second.txt")
            try Data("first".utf8).write(to: a)
            try Data("second".utf8).write(to: b)
            let host = makeHost(root: root, defaults: defaults)
            defer { host.stopBackgroundTasks() }
            host.openFolderTab(for: folder, selecting: [a])
            let pane = try XCTUnwrap(host.activeFolderTabPane)
            XCTAssertEqual(pane.currentDirectory, folder)
            XCTAssertTrue(waitForSelection(a, in: pane), "Actual FilePane should select first file")
            let tab = try XCTUnwrap(read(defaults).activeTabID)
            host.openFolderTab(for: folder, selecting: [b])
            XCTAssertTrue(host.activeFolderTabPane === pane)
            XCTAssertTrue(waitForSelection(b, in: pane), "Reopen must select the requested item")
            XCTAssertEqual(try read(defaults).activeTabID, tab)
            XCTAssertEqual(try read(defaults).tabs.count, 2)
            host.togglePinTab(tab)
            XCTAssertFalse(host.canCloseActiveTab)
            XCTAssertEqual(try read(defaults).tabs.first?.id, tab)
            host.togglePinTab(tab)
            XCTAssertTrue(host.closeActiveTabIfPossible())
            XCTAssertNil(host.activeFolderTabPane)
            XCTAssertEqual(host.activeTabDisplayTitle, "Workspace fixture")
            XCTAssertFalse(host.canCloseActiveTab, "Do not close the last workspace")
            XCTAssertEqual(try read(defaults).activeTabID, first)
            XCTAssertEqual(try read(defaults).tabs.count, 1)
        }
    }

    // workspace.session.invalid-restore: missing folder, unknown active ID,
    // duplicate tab identifiers, malformed bytes and a safe last-workspace recovery.
    @MainActor
    func testInvalidSessionRestoresSafeWorkspaceAndRecoversAfterCorruption() throws {
        try fixture { root, defaults in
            let folder = UUID()
            let invalid = PersistedTabItem(id: folder, kind: .folder, customTitle: nil,
                                           colorTag: .none, isPinned: false,
                                           directoryPath: root.appendingPathComponent("missing").path)
            defaults.set(WorkspaceLayout.one.rawValue, forKey: AppStorageKeys.workspaceLayout)
            try save(PersistedTabSession(tabs: [invalid, invalid], activeTabID: UUID()), to: defaults)
            let host = makeHost(root: root, defaults: defaults)
            defer { host.stopBackgroundTasks() }
            XCTAssertNil(host.activeFolderTabPane)
            host.persistSession()
            let repaired = try read(defaults)
            XCTAssertEqual(repaired.tabs.count, 2)
            XCTAssertEqual(repaired.tabs.first?.directoryPath, root.path)
            XCTAssertEqual(repaired.tabs.filter { $0.kind == .workspace }.count, 1)
            XCTAssertEqual(repaired.tabs.last?.id, repaired.activeTabID)
            // Exercise normal tab selection via its production context action,
            // without dispatching keyboard or mouse input to the user's desktop.
            let action = NSMenuItem()
            action.representedObject = folder
            XCTAssertTrue(NSApplication.shared.sendAction(NSSelectorFromString("menuSelectTabAction:"), to: host, from: action))
            XCTAssertEqual(host.activeFolderTabPane?.currentDirectory, root)
            XCTAssertTrue(host.closeActiveTabIfPossible())
            XCTAssertFalse(host.canCloseActiveTab)
            host.stopBackgroundTasks()
            defaults.set(Data("not JSON".utf8), forKey: AppStorageKeys.workspaceTabSession)
            let fresh = makeHost(root: root, defaults: defaults)
            defer { fresh.stopBackgroundTasks() }
            fresh.persistSession()
            let fallback = try read(defaults)
            XCTAssertEqual(fallback.tabs.count, 2)
            XCTAssertEqual(fallback.tabs.filter { $0.kind == .workspace }.count, 1)
            XCTAssertEqual(fresh.activeWorkspaceGrid.currentPanePaths.first, root.appendingPathComponent("Documents").path)
            XCTAssertNil(fresh.activeFolderTabPane)
        }
    }
}

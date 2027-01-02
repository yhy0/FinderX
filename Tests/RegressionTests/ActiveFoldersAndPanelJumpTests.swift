import XCTest
@testable import FinderX

final class ActiveFoldersAndPanelJumpTests: XCTestCase {

    // MARK: - Panel jump hotkey gating

    func testPanelJumpHotKeyHandlerRunsOnlyWithActiveTarget() {
        XCTAssertFalse(
            FileDialogCompanionService.shouldHandlePanelJumpHotKey(
                jumpEnabled: true,
                hasActiveTarget: false
            )
        )
        XCTAssertFalse(
            FileDialogCompanionService.shouldHandlePanelJumpHotKey(
                jumpEnabled: false,
                hasActiveTarget: true
            )
        )
        XCTAssertTrue(
            FileDialogCompanionService.shouldHandlePanelJumpHotKey(
                jumpEnabled: true,
                hasActiveTarget: true
            )
        )
    }

    func testDefaultPanelJumpHotKeyIsOptionCommandG() {
        let shortcut = ClipboardShortcut.defaultFileDialogJumpShortcut
        XCTAssertEqual(shortcut.displayKey, "G")
        XCTAssertTrue(shortcut.modifiers.contains(.option))
        XCTAssertTrue(shortcut.modifiers.contains(.command))
        XCTAssertFalse(shortcut.modifiers.contains(.shift))
        XCTAssertFalse(shortcut.modifiers.contains(.control))
        XCTAssertEqual(shortcut.displayString, "⌥⌘G")
    }

    // MARK: - Active Folders naming

    func testActiveFoldersDisambiguatesDuplicateNamesWithParent() {
        let urls = [
            URL(fileURLWithPath: "/Users/demo/Documents"),
            URL(fileURLWithPath: "/Users/demo/Projects/Documents"),
            URL(fileURLWithPath: "/Users/demo/Unique")
        ]
        let planned = ActiveFoldersService.plannedSymlinks(for: urls)
        let byDest = Dictionary(uniqueKeysWithValues: planned.map { ($0.destination.path, $0.name) })
        XCTAssertEqual(byDest["/Users/demo/Unique"], "Unique")
        XCTAssertEqual(byDest["/Users/demo/Documents"], "Documents (demo)")
        XCTAssertEqual(byDest["/Users/demo/Projects/Documents"], "Documents (Projects)")
    }

    func testActiveFoldersDeduplicatesIdenticalPaths() {
        let url = URL(fileURLWithPath: "/Users/demo/Documents")
        let planned = ActiveFoldersService.plannedSymlinks(for: [url, url, url])
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(planned[0].name, "Documents")
    }

    func testActiveFoldersSanitizesIllegalNameCharacters() {
        XCTAssertEqual(ActiveFoldersService.sanitizedLinkName("a/b:c"), "a-b-c")
        XCTAssertEqual(ActiveFoldersService.sanitizedLinkName("   "), "Folder")
    }

    // MARK: - Cleanup rules

    func testActiveFoldersNeverDeletesNonSymlinkContents() {
        let desired = ["Documents": "/Users/demo/Documents"]
        XCTAssertFalse(
            ActiveFoldersService.shouldRemoveExistingItem(
                name: "notes.txt",
                isSymlink: false,
                symlinkDestination: nil,
                desired: desired
            )
        )
        XCTAssertFalse(
            ActiveFoldersService.shouldRemoveExistingItem(
                name: ActiveFoldersService.markerFileName,
                isSymlink: false,
                symlinkDestination: nil,
                desired: desired
            )
        )
    }

    func testActiveFoldersRemovesStaleOrMismatchedSymlinksOnly() {
        let desired = ["Documents": "/Users/demo/Documents"]
        XCTAssertTrue(
            ActiveFoldersService.shouldRemoveExistingItem(
                name: "OldTab",
                isSymlink: true,
                symlinkDestination: "/tmp/old",
                desired: desired
            )
        )
        XCTAssertTrue(
            ActiveFoldersService.shouldRemoveExistingItem(
                name: "Documents",
                isSymlink: true,
                symlinkDestination: "/Users/demo/Other",
                desired: desired
            )
        )
        XCTAssertFalse(
            ActiveFoldersService.shouldRemoveExistingItem(
                name: "Documents",
                isSymlink: true,
                symlinkDestination: "/Users/demo/Documents",
                desired: desired
            )
        )
    }

    func testActiveFoldersFilesystemSyncCreatesSymlinksAndPreservesUserFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderX-ActiveFolders-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let userFile = root.appendingPathComponent("keep-me.txt")
        try Data("user".utf8).write(to: userFile)

        let destA = fm.temporaryDirectory.appendingPathComponent("FX-A-\(UUID().uuidString)", isDirectory: true)
        let destB = fm.temporaryDirectory.appendingPathComponent("FX-B-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: destA, withIntermediateDirectories: true)
        try fm.createDirectory(at: destB, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: destA)
            try? fm.removeItem(at: destB)
        }

        // Mirror applySync core using the public planners + the same rules.
        let planned = ActiveFoldersService.plannedSymlinks(for: [destA, destB])
        let desired = Dictionary(uniqueKeysWithValues: planned.map { ($0.name, $0.destination.path) })

        // Seed a stale symlink that should be removed.
        let stale = root.appendingPathComponent("Stale")
        try fm.createSymbolicLink(atPath: stale.path, withDestinationPath: "/tmp/stale-target")

        for item in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            let name = item.lastPathComponent
            let vals = try item.resourceValues(forKeys: [.isSymbolicLinkKey])
            let isSymlink = vals.isSymbolicLink == true
            let dest = isSymlink ? try? fm.destinationOfSymbolicLink(atPath: item.path) : nil
            if ActiveFoldersService.shouldRemoveExistingItem(
                name: name,
                isSymlink: isSymlink,
                symlinkDestination: dest,
                desired: desired
            ) {
                try fm.removeItem(at: item)
            }
        }
        for (name, destination) in planned {
            let linkURL = root.appendingPathComponent(name)
            if !fm.fileExists(atPath: linkURL.path) {
                try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: destination.path)
            }
        }

        XCTAssertTrue(fm.fileExists(atPath: userFile.path), "user files must survive sync")
        XCTAssertFalse(fm.fileExists(atPath: stale.path), "stale symlink must be removed")
        for (name, destination) in planned {
            let link = root.appendingPathComponent(name)
            let dest = try fm.destinationOfSymbolicLink(atPath: link.path)
            XCTAssertEqual((dest as NSString).standardizingPath, destination.path)
        }
    }
    func testFileDialogIntegrationDefaultsToEnabledOnFreshPreferences() throws {
        let name = "FinderX.FileDialogDefaults.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertTrue(settings.fileDialogJumpHotKeyEnabled)
        XCTAssertTrue(settings.activeFoldersEnabled)

        settings.fileDialogJumpHotKeyEnabled = false
        settings.activeFoldersEnabled = false
        let reopened = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertFalse(reopened.fileDialogJumpHotKeyEnabled)
        XCTAssertFalse(reopened.activeFoldersEnabled)
    }
}

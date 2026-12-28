import AppKit
import Foundation
import XCTest
@testable import FinderX

/// Narrow remaining workflow fixtures. All data is created under a unique
/// temporary directory; injected command runners never reach launchctl,
/// third-party apps, the user's Trash, Spotlight privacy, or real history.
final class MissingFileWorkflowAcceptanceTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("FinderX-MissingFileWorkflow-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @discardableResult
    private func file(_ relative: String, under root: URL, bytes: Int = 4096) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: bytes).write(to: url)
        return url
    }

    private var idleOwners: JunkCleanupScanner.RunningAppSnapshot {
        .init(bundleIDs: [], lowerNames: [], displayNameByToken: [:])
    }

    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor
    private func waitUntil(_ predicate: () -> Bool, seconds: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !predicate() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return predicate()
    }

    // workspace / cancel: preserve tab identity, selection and native focus
    // on a refused close; the unrelated Space confirmation veto is exercised
    // separately through its real native sheet.
    @MainActor
    func testWorkspaceCloseVetoPreservesActiveTabAndSelectedFile() throws {
        _ = NSApplication.shared
        let root = try fixture()
        let suite = "FinderX.WorkflowWorkspaceCancel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        for dir in ["Documents", "Desktop", "Downloads", "A"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let target = try file("A/selected.txt", under: root)
        let workspaceID = UUID()
        let saved = PersistedTabSession(tabs: [.init(id: workspaceID, kind: .workspace, customTitle: "Fixture",
            colorTag: .blue, isPinned: false, layoutRaw: WorkspaceLayout.one.rawValue,
            panePaths: Array(repeating: root.appendingPathComponent("A").path, count: 4), activePaneIndex: 0)], activeTabID: workspaceID)
        defaults.set(try JSONEncoder().encode(saved), forKey: AppStorageKeys.workspaceTabSession)
        let host = WorkspaceTabHostViewController(sessionDefaults: defaults, sessionHomeDirectory: root)
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 1100, height: 700))
        defer { host.stopBackgroundTasks(); window.orderOut(nil); window.close() }
        _ = host.view
        host.openFolderTab(for: target.deletingLastPathComponent(), selecting: [target])
        let pane = try XCTUnwrap(host.activeFolderTabPane)
        XCTAssertTrue(waitUntil { pane.selectedFileItems().map(\.url.standardizedFileURL) == [target.standardizedFileURL] })
        let outline = try XCTUnwrap(descendants(pane.view).compactMap { $0 as? NSOutlineView }.first)
        _ = window.makeFirstResponder(outline)
        let id = try XCTUnwrap(JSONDecoder().decode(PersistedTabSession.self,
            from: XCTUnwrap(defaults.data(forKey: AppStorageKeys.workspaceTabSession))).activeTabID)
        host.togglePinTab(id)
        let focused = window.firstResponder
        let before = try XCTUnwrap(defaults.data(forKey: AppStorageKeys.workspaceTabSession))
        XCTAssertFalse(host.closeActiveTabIfPossible())
        XCTAssertTrue(host.activeFolderTabPane === pane)
        XCTAssertEqual(pane.selectedFileItems().map(\.url.standardizedFileURL), [target.standardizedFileURL])
        XCTAssertTrue(window.firstResponder === focused)
        XCTAssertEqual(defaults.data(forKey: AppStorageKeys.workspaceTabSession), before)
        host.togglePinTab(id)
        XCTAssertTrue(host.closeActiveTabIfPossible())
        XCTAssertNil(host.activeFolderTabPane)
        XCTAssertEqual(host.activeTabDisplayTitle, "Fixture")
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    #if DEBUG
    @MainActor
    func testSpaceNativeConfirmationVetoesCloseUntilCancelled() throws {
        _ = NSApplication.shared
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try file("copy-a.bin", under: root, bytes: 64 * 1024)
        let b = try file("copy-b.bin", under: root, bytes: 64 * 1024)
        let controller = SpaceCleanupTabViewController(initialURL: root, duplicatePolicy: .init(home: root))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 1100, height: 700))
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
            controller.stopAllScans(); window.orderOut(nil); window.close()
        }
        controller.setTabActive(true)
        _ = controller.view
        controller.focusEntry(.init(url: a, isDirectory: false, isPackage: false,
                                    modified: Date(), identity: try FileIdentity(a), bytes: 64 * 1024))
        let start = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }.first {
            $0.title == L("开始分析空间", "Start Space Analysis") && !$0.isHiddenOrHasHiddenAncestor
        })
        start.performClick(nil)
        XCTAssertTrue(waitUntil({ !controller.spaceAnalysis.isScanning && !controller.spaceAnalysis.isLoadingCachedReport }, seconds: 12))
        XCTAssertEqual(controller.spaceAnalysis.duplicateReport?.groups.count, 1)
        let index = try XCTUnwrap(DirectorySpaceReport.Category.allCases.firstIndex(of: .duplicates))
        controller.setCategoryForTableLayoutFixture(index)
        controller.view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSTableView }.first {
            !$0.isHiddenOrHasHiddenAncestor && $0.tableColumn(withIdentifier: .init("check")) != nil
        })
        let column = table.column(withIdentifier: .init("check"))
        XCTAssertGreaterThanOrEqual(column, 0)
        table.scrollRowToVisible(0)
        table.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(table.view(atColumn: column, row: 0, makeIfNecessary: true))
        let check = try XCTUnwrap(cell.subviews.first as? NSButton)
        check.performClick(nil)
        let trash = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }.first {
            !$0.isHiddenOrHasHiddenAncestor && $0.title.hasPrefix(L("移到废纸篓", "Move to Trash"))
        })
        XCTAssertTrue(controller.prepareForClose())
        trash.performClick(nil)
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertFalse(controller.prepareForClose(), "Workspace close preflight must refuse an outstanding native confirmation")
        window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        XCTAssertTrue(waitUntil { controller.prepareForClose() && window.attachedSheet == nil })
        XCTAssertTrue(trash.isEnabled, "Cancel keeps the original review selection available")
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
        XCTAssertEqual(controller.spaceAnalysis.duplicateReport?.groups.first?.files.count, 2)
    }
    #endif

    // recents_tags_volumes / recovery: failed query -> retry same virtual
    // mode and predicate -> navigate back to a real directory and select file.
    @MainActor
    func testVirtualQueryRetryRestoresTagAndOrdinaryDirectoryAndVolumeReading() throws {
        _ = NSApplication.shared
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try file("visible.txt", under: root)
        var predicates: [String] = []
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root, virtualQueryStarter: { q in
            predicates.append(q.predicate?.predicateFormat ?? "")
            return false // no user-home Spotlight query
        })
        defer { pane.setUpdatesPaused(true) }
        pane.view.frame = .init(x: 0, y: 0, width: 840, height: 480)
        pane.setBrowsingMode(.list, persist: false)
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(descendants(pane.view).compactMap { $0 as? NSOutlineView }.first)
        func recover() {
            pane.navigate(to: root, selecting: [target])
            XCTAssertTrue(waitUntil { pane.selectedFileItems().map(\.url.standardizedFileURL) == [target.standardizedFileURL] })
            XCTAssertEqual(list.numberOfRows, 1)
        }
        recover()
        pane.showRecents()
        XCTAssertEqual(list.numberOfRows, 0)
        pane.refreshDirectory()
        XCTAssertEqual(predicates.count, 2)
        XCTAssertTrue(predicates[0].contains("kMDItemLastUsedDate"))
        XCTAssertTrue(predicates[1].contains("kMDItemLastUsedDate"))
        recover()
        let tag = FinderTag(name: "FinderX Fixture Tag", colorIndex: 0)
        pane.showFinderTag(tag)
        pane.refreshDirectory()
        XCTAssertEqual(predicates.count, 4)
        XCTAssertEqual(predicates[2], predicates[3], "Retry must preserve the tag predicate")
        XCTAssertTrue(predicates[3].contains(tag.name))
        XCTAssertTrue(pane.selectedFileItems().isEmpty)
        recover()

        // No real volume unmount. The production capacity state machine must
        // discard its stale in-flight response and accept a remount refresh.
        var volume = VolumeCapacityRefreshState()
        let old = try XCTUnwrap(volume.begin(for: root, active: true, now: 0))
        volume.invalidate(clear: true)
        XCTAssertFalse(volume.complete(old, capacity: .init(totalBytes: 100, availableBytes: 50), now: 1))
        let fresh = try XCTUnwrap(volume.begin(for: root, active: true, now: 2))
        let capacity = VolumeCapacityInfo(totalBytes: 200, availableBytes: 120)
        XCTAssertTrue(volume.complete(fresh, capacity: capacity, now: 3))
        XCTAssertEqual(volume.capacity, capacity)
    }

    // cleanup_uninstall / cancel: user unchecks one target, cancels the
    // native batch confirmation without files changing, cancels a scan,
    // and can still review the same plan.
    #if DEBUG
    @MainActor
    func testNativeJunkPlanAndWholeScanCancellationPreserveFilesAndSelection() throws {
        _ = NSApplication.shared
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try file("a/cache.bin", under: root), b = try file("b/cache.bin", under: root)
        let view = JunkCleanupView(frame: .init(x: 0, y: 0, width: 1100, height: 700))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
            view.stopScan(); window.orderOut(nil); window.close()
        }
        func item(_ url: URL) -> JunkItem {
            let dir = url.deletingLastPathComponent()
            return .init(id: dir.path, category: .developerCaches, name: dir.lastPathComponent, detail: "Fixture",
                url: dir, bytes: 4096, fileCount: 1, safety: .review, defaultSelected: false,
                emptiesContentsDirectly: true, modified: nil, isDirectory: true)
        }
        let items = [item(a),item(b)]
        view.testScopedOwnerSnapshot = idleOwners
        view.installCLIPreviewFixture(items)
        view.layoutSubtreeIfNeeded()
        let outline = view.testCLIOutline
        func checkbox(_ id: String) throws -> NSButton {
            let row = try XCTUnwrap((0..<outline.numberOfRows).first { view.testCLIRowID($0) == id })
            let cell = try XCTUnwrap(outline.view(atColumn: 0, row: row, makeIfNecessary: true))
            return try XCTUnwrap(cell.subviews.first as? NSButton)
        }
        try checkbox(items[0].id).performClick(nil)
        try checkbox(items[1].id).performClick(nil)
        XCTAssertEqual(view.testCLISelectedIDs, Set(items.map(\.id)))
        try checkbox(items[1].id).performClick(nil)
        XCTAssertEqual(view.testCLISelectedIDs, [items[0].id])
        // The emptyDirectoryContents fixture always requests confirmation,
        // independent of the user's ordinary Trash-confirmation preference.
        view.testResponsiveCleanButton.performClick(nil)
        let confirmation = try XCTUnwrap(window.attachedSheet)
        window.endSheet(confirmation, returnCode: .alertSecondButtonReturn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(view.isCleaning)
        XCTAssertEqual(view.testCLISelectedIDs, [items[0].id])
        XCTAssertEqual(try Data(contentsOf: a), Data(repeating: 0x42, count: 4096))
        XCTAssertEqual(try Data(contentsOf: b), Data(repeating: 0x42, count: 4096))
        view.testBeginScanningLayoutFixture()
        XCTAssertTrue(view.isScanning)
        view.stopScan()
        XCTAssertFalse(view.isScanning)
        XCTAssertFalse(view.isCleaning)
        XCTAssertEqual(view.testCLISelectedIDs, [items[0].id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
    }
    #endif

    // cleanup_uninstall / recovery: isolated whitelist and history survive a
    // stale candidate failure and retry. Only synthetic receipt records.
    func testCleanupRetryKeepsWhitelistAndCompletedReceiptOnDisk() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "FinderX.WorkflowCleanupRecovery." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        let cache = root.appendingPathComponent("Caches", isDirectory: true)
        let kept = try file("protected-cache/keep.bin", under: cache, bytes: 512 * 1024)
        let candidate = try file("candidate-cache/payload.bin", under: cache, bytes: 512 * 1024)
        settings.addIgnoredJunkPath(kept.deletingLastPathComponent().path)
        let historyURL = root.appendingPathComponent("receipts.json")
        let history = JunkCleanupHistoryStore(fileURL: historyURL)
        history.recordCleanup(freedBytes: 8192, itemCount: 1, categoryBreakdown: [.appCaches:8192])
        let oldReceipt = try XCTUnwrap(history.loadRecords().first)
        func scan() -> JunkScanReport {
            JunkCleanupScanner.scanSync(cacheDirectory: cache, oldFileDays: 30,
                ignoredPaths: Set(settings.ignoredJunkPaths), runningApps: idleOwners,
                control: FileOperationCancellation(), progress: { _,_ in }, progressFraction: nil)
        }
        let original = try XCTUnwrap(scan().categories.flatMap(\.items).first)
        XCTAssertEqual(original.url.standardizedFileURL.path, candidate.deletingLastPathComponent().standardizedFileURL.path)
        let moved = root.appendingPathComponent("old-candidate")
        try FileManager.default.moveItem(at: original.url, to: moved)
        _ = try file("candidate-cache/payload.bin", under: cache, bytes: 768 * 1024)
        guard case .skipped = JunkCleanupScanner.validateBeforeCleanup(item: original, runningApps: idleOwners,
            activeProcessCommands: ["fixture"], home: root.path) else {
            return XCTFail("Stale result must be rejected before recovery")
        }
        let recovered = try XCTUnwrap(scan().categories.flatMap(\.items).first)
        guard case .ok = JunkCleanupScanner.validateBeforeCleanup(item: recovered, runningApps: idleOwners,
            activeProcessCommands: ["fixture"], home: root.path) else {
            return XCTFail("Fresh retry should verify the new fixture identity")
        }
        XCTAssertEqual(scan().categories.flatMap(\.items).count, 1)
        XCTAssertEqual(settings.ignoredJunkPaths, [kept.deletingLastPathComponent().standardizedFileURL.path])
        let reopened = JunkCleanupHistoryStore(fileURL: historyURL)
        XCTAssertEqual(reopened.loadRecords().map(\.id), [oldReceipt.id])
        XCTAssertEqual(reopened.loadRecords().first?.freedBytes, 8192)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: candidate.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("payload.bin").path))
    }

    // startup_maintenance / normal: successful enable + disable using
    // stateful injected launchctl, readback is authoritative.
    func testStartupEnableAndDisableVerifyConfigurationAndLoadedReadback() throws {
        var enabled = false, isLoaded = false, commands: [String] = []
        let domain = "gui/501", label = "com.fixture.job", path = "/Fixture.plist"
        let runner: StartupItemsScanner.CommandRunner = { executable, args, _ in
            XCTAssertEqual(executable, "/bin/launchctl")
            commands.append(args[0])
            switch args[0] {
            case "print":
                return isLoaded ? .init(exitCode: 0, stdout: "job = {}", stderr: "")
                    : .init(exitCode: 113, stdout: "", stderr: "Could not find service fixture in domain")
            case "enable": enabled = true
            case "bootstrap": isLoaded = true
            case "disable": enabled = false
            case "bootout": isLoaded = false
            case "print-disabled":
                return .init(exitCode: 0, stdout: "\"\(label)\" => \(enabled ? "enabled" : "disabled")", stderr: "")
            default: XCTFail("Unexpected command \(args)")
            }
            return .init(exitCode: 0, stdout: "", stderr: "")
        }
        let on = try StartupItemsScanner.performToggle(domain: domain, label: label, plist: path, enabled: true, runner: runner)
        XCTAssertTrue(on.configuredEnabled)
        XCTAssertEqual(on.loadState, .loaded)
        XCTAssertNil(on.warning)
        let off = try StartupItemsScanner.performToggle(domain: domain, label: label, plist: path, enabled: false, runner: runner)
        XCTAssertFalse(off.configuredEnabled)
        XCTAssertEqual(off.loadState, .absent)
        XCTAssertNil(off.warning)
        XCTAssertTrue(commands.contains("enable")); XCTAssertTrue(commands.contains("bootstrap"))
        XCTAssertTrue(commands.contains("disable")); XCTAssertTrue(commands.contains("bootout"))
        XCTAssertEqual(commands.last, "print")
    }

    // archive / cancel: real encrypted fixture, canceled inspection and
    // production staged extraction, no publication or original change.
    func testArchiveInspectionAndStagedExtractionCancellationPublishNothing() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = root.appendingPathComponent("payload", isDirectory: true)
        for i in 0..<96 { _ = try file("payload/file-\(i).bin", under: root, bytes: 256 * 1024) }
        let archive = root.appendingPathComponent("fixture.zip")
        let password = "Synthetic-only-password"
        try LibArchiveEngine.createEncryptedZip(sources: [payload], root: root, explicitEntries: nil,
            archiveURL: archive, level: .balanced, flags: [], password: password, progress: Progress(), onBytes: { _ in })
        let original = try Data(contentsOf: archive)
        let inspection = Progress(); inspection.isCancellable = true; inspection.cancel()
        XCTAssertThrowsError(try LibArchiveEngine.inspect(archiveURL: archive, candidatePasswords: [password], progress: inspection)) {
            XCTAssertEqual(($0 as NSError).code, CocoaError.userCancelled.rawValue)
        }
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let existing = try file("existing.txt", under: destination, bytes: 4096)
        let request = ArchiveRequest(action: .extract, sources: [archive], directory: destination,
            settings: ArchiveSettings.defaults(for: .extract), archiveName: "",
            candidatePasswords: [password])
        let finished = expectation(description: "Canceled archive returns once")
        var progress: Progress?
        progress = FileOperations.runArchive(request, onActivity: { _ in progress?.cancel() }, completion: { result in
            switch result {
            case .failure(let error): XCTAssertEqual((error as NSError).code, CocoaError.userCancelled.rawValue)
            case .success: XCTFail("Canceled staged extraction must not publish")
            }
            finished.fulfill()
        })
        // Cancel immediately as well: deterministic even on fast hardware;
        // the queued activity handler also cancels if the worker has begun.
        progress?.cancel()
        wait(for: [finished], timeout: 15)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [existing.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: existing), Data(repeating: 0x42, count: 4096))
        XCTAssertEqual(try Data(contentsOf: archive), original)
    }

    // finder_integration / visual: native app menu structure and localized
    // permission mapping, without actual Finder extension activation.
    @MainActor
    func testFinderNativeMenuAndPermissionGuidanceAreVisibleAndActionable() throws {
        _ = NSApplication.shared
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try file("source.txt", under: root)
        let item = try XCTUnwrap(FileItem(url: target))
        let handler = FinderContextMenuActions(directory: root) { _,_ in nil }
        let menu = ContextMenuBuilder.buildMenu(for: [item], handler: handler, openInFinderX: {})
        let reveal = try XCTUnwrap(menu.items.first { $0.title == L("在 Finder X 中定位", "Reveal in Finder X") })
        XCTAssertFalse(reveal.isHidden)
        XCTAssertFalse(reveal.title.isEmpty)
        XCTAssertNotNil(reveal.action)
        XCTAssertNotNil(reveal.target)
        XCTAssertTrue(menu.items.contains { $0.title == L("压缩…", "Compress…") && !$0.isHidden })
        XCTAssertTrue(menu.items.contains(where: \.isSeparatorItem))
        let background = ContextMenuBuilder.buildMenu(for: [], handler: handler, openInFinderX: {})
        XCTAssertTrue(background.items.contains { $0.title == L("在 Finder X 中打开", "Open in Finder X") && !$0.isHidden })
        XCTAssertFalse(PermissionKind.finderSync.displayName.isEmpty)
        XCTAssertEqual(PermissionKind.finderSync.featureSummary, L("访达右键集成菜单项", "Finder right-click menu items"))
        XCTAssertNotNil(PermissionKind.accessibility.settingsURL)
        XCTAssertNotNil(PermissionKind.automation.settingsURL)
    }

    // index_guard / cancel: scan cancellation + native privacy handoff UI
    // closed without changing native Spotlight settings or user defaults.
    @MainActor
    func testIndexGuardCancellationLeavesFixtureAndPrivacyHandoffManual() throws {
        _ = NSApplication.shared
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("package.json"))
        let cache = try file("node_modules/kept.bin", under: root)
        let token = FileOperationCancellation(); token.cancel()
        let canceled = DeveloperIndexGuardScanner.scan(roots: [root], control: token)
        XCTAssertTrue(canceled.truncated)
        XCTAssertEqual(canceled.scannedEntries, 0)
        XCTAssertTrue(canceled.candidates.isEmpty)
        let fresh = DeveloperIndexGuardScanner.scan(roots: [root])
        XCTAssertTrue(fresh.candidates.contains { $0.validatedURL()?.path == cache.deletingLastPathComponent().path })
        #if DEBUG
        let panel = DeveloperIndexGuardWindowController.layoutAuditFixture()
        let window = try XCTUnwrap(panel.window)
        let content = try XCTUnwrap(window.contentView)
        window.contentView?.layoutSubtreeIfNeeded()
        let buttons = descendants(content).compactMap { $0 as? NSButton }
        let openPrivacy = try XCTUnwrap(buttons.first { $0.title == L("搜索隐私设置…", "Search Privacy…") })
        XCTAssertNotNil(openPrivacy.action)
        XCTAssertTrue(descendants(content).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue.contains(L("搜索隐私", "Search Privacy"))
        })
        // Dismiss our own offscreen fixture; the system button is never
        // performed, so no actual System Settings/TCC changes can occur.
        window.orderOut(nil); window.close()
        XCTAssertFalse(window.isVisible)
        #endif
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(try Data(contentsOf: cache), Data(repeating: 0x42, count: 4096))
    }
}

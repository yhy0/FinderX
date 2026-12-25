import AppKit
import Foundation
import XCTest
@testable import FinderX

final class DeveloperIndexGuardTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("FinderX-IndexGuard-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func directory(_ name: String, under root: URL) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func file(_ name: String, under root: URL) throws {
        try Data("fixture".utf8).write(to: root.appendingPathComponent(name))
    }

    func testOnlyConfirmedVisibleBuildCachesAndNoTraversalOfArtifacts() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let js = try directory("web", under: root); try file("package.json", under: js)
        let modules = try directory("node_modules", under: js)
        let nested = try directory("package/nested", under: modules); try file("package.json", under: nested)
        _ = try directory("node_modules", under: nested)
        // The FinderX scan must prune the cache itself, not enumerate its contents.
        for i in 0..<1_000 { try file("dependency-\(i).js", under: nested) }
        let rust = try directory("rust", under: root); try file("Cargo.toml", under: rust)
        let target = try directory("target", under: rust)
        let python = try directory("python", under: root); try file("pyproject.toml", under: python)
        let pycache = try directory("src/sub/__pycache__", under: python)
        let unrelated = try directory("other", under: root)
        _ = try directory("target", under: unrelated); _ = try directory("node_modules", under: unrelated)
        _ = try directory("__pycache__", under: unrelated); _ = try directory("build", under: js)
        _ = try directory("dist", under: js); _ = try directory(".git/objects", under: js)
        _ = try directory(".build", under: js); _ = try directory(".next/cache", under: js)
        _ = try directory("cache.noindex", under: js)
        let outside = try fixture(); defer { try? FileManager.default.removeItem(at: outside) }
        try file("package.json", under: outside); _ = try directory("node_modules", under: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("external"), withDestinationURL: outside)

        let result = DeveloperIndexGuardScanner.scan(roots: [root])
        XCTAssertFalse(result.truncated)
        XCTAssertEqual(Set(result.candidates.map(\.path)), Set([modules.path, target.path, pycache.path]))
        XCTAssertTrue(result.candidates.allSatisfy { $0.validatedURL() != nil })
        XCTAssertLessThan(result.scannedEntries, 100)
        XCTAssertFalse(result.candidates.contains { $0.path.contains("/external/") })
    }

    func testStaleCandidateAndSymlinkReplacementNeverExported() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try file("package.json", under: root); let candidate = try directory("node_modules", under: root)
        let first = try XCTUnwrap(DeveloperIndexGuardScanner.scan(roots: [root]).candidates.first)
        XCTAssertEqual(first.validatedURL()?.path, candidate.path)
        let saved = root.appendingPathComponent("moved-away")
        try FileManager.default.moveItem(at: candidate, to: saved)
        _ = try directory("node_modules", under: root)
        XCTAssertNil(first.validatedURL())
        let second = try XCTUnwrap(DeveloperIndexGuardScanner.scan(roots: [root]).candidates.first)
        try FileManager.default.removeItem(at: candidate)
        try FileManager.default.createSymbolicLink(at: candidate, withDestinationURL: saved)
        XCTAssertNil(second.validatedURL())
        XCTAssertTrue(DeveloperIndexGuardScanner.scan(roots: [root]).candidates.isEmpty)
    }

    func testDefaultEnabledScopedSettingsAndBoundedScanner() throws {
        let name = "FinderX.IndexGuardFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertTrue(settings.developerIndexGuardEnabled); XCTAssertTrue(settings.developerIndexGuardRoots.isEmpty)
        XCTAssertEqual(AppSettingsKey.developerIndexGuardEnabled.domain, .indexGuard)
        settings.developerIndexGuardEnabled = false
        XCTAssertFalse(settings.developerIndexGuardEnabled)
        settings.developerIndexGuardRoots = (0..<99).map { "/synthetic/\($0)" }
        XCTAssertEqual(settings.developerIndexGuardRoots.count, DeveloperIndexGuardScanner.maximumRoots)
        XCTAssertNil(DeveloperIndexGuardScanner.validRoot(FileManager.default.homeDirectoryForCurrentUser))
        XCTAssertNil(DeveloperIndexGuardScanner.validRoot(URL(fileURLWithPath: "/")))
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        for i in 0..<20 { _ = try directory("dir\(i)", under: root) }
        XCTAssertTrue(DeveloperIndexGuardScanner.scan(roots: [root], limit: 2).truncated)
        let control = FileOperationCancellation(); control.cancel()
        let canceled = DeveloperIndexGuardScanner.scan(roots: [root], control: control)
        XCTAssertTrue(canceled.truncated); XCTAssertEqual(canceled.scannedEntries, 0)
    }

    func testDiscoverySkipsDependencyProjectAndFindsRealAncestor() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try directory("workspace", under: root)
        try file("package.json", under: project)
        let dep = try directory("node_modules/dependency", under: project)
        try file("package.json", under: dep)
        XCTAssertEqual(DeveloperIndexGuardScanner.discoverProject(near: dep)?.path, project.path)
        XCTAssertNil(DeveloperIndexGuardScanner.validRoot(dep))
        let noProject = try directory("not-project", under: root)
        XCTAssertNil(DeveloperIndexGuardScanner.discoverProject(near: noProject))
    }
    @MainActor
    func testNativeScopedWatcherDeliversNewDirectoryEvent() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_INDEX_WATCH_TEST"] == "1" else {
            throw XCTSkip("Opt-in actual FSEvents integration fixture")
        }
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let changed = expectation(description: "Scoped FSEvents delivery")
        changed.assertForOverFulfill = false
        let watcher = DeveloperIndexRootWatcher(paths: [root.path]) { paths in
            if paths.contains(where: { URL(fileURLWithPath: $0).standardizedFileURL.path == root.path ||
                DeveloperIndexGuardScanner.isDescendant(URL(fileURLWithPath: $0).standardizedFileURL.path, of: root.path) }) {
                changed.fulfill()
            }
        }
        defer { watcher.stop() }
        XCTAssertTrue(watcher.isActive)
        try await Task.sleep(nanoseconds: 200_000_000)
        _ = try directory("node_modules", under: root)
        await fulfillment(of: [changed], timeout: 13)
        watcher.stop()
        XCTAssertFalse(watcher.isActive)
    }

    @MainActor
    func testWindowAndNativeFolderDragSourceCanBeConstructedOffscreen() throws {
        let panel = DeveloperIndexGuardWindowController.shared
        let window = try XCTUnwrap(panel.window)
        XCTAssertFalse(window.isVisible)
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(content.bounds.width, 500)

        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try file("package.json", under: root)
        _ = try directory("node_modules", under: root)
        let candidate = try XCTUnwrap(DeveloperIndexGuardScanner.scan(roots: [root]).candidates.first)
        let url = try XCTUnwrap(candidate.validatedURL()) as NSURL
        // Named pasteboard only; never read/write the user's clipboard.
        let pb = NSPasteboard(name: .init("FinderX.IndexGuardFixture.\(UUID())"))
        defer { pb.releaseGlobally() }
        XCTAssertTrue(url.writableTypes(for: pb).contains(.fileURL))
    }

    func testExplicitCustomHiddenFolderDoesNotBecomeAutomaticRoot() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let claude = try directory(".claude", under: root)
        let codex = try directory(".codex", under: root)
        XCTAssertNil(DeveloperIndexGuardScanner.validRoot(claude))
        XCTAssertNil(DeveloperIndexGuardScanner.validRoot(codex))
        let first = try XCTUnwrap(DeveloperIndexCustomDirectory(claude))
        XCTAssertEqual(first.validatedURL()?.path, claude.path)
        let merged = DeveloperIndexCustomDirectory.merging([claude, codex, claude], into: [])
        XCTAssertEqual(merged.accepted, 3)
        XCTAssertEqual(merged.entries.map(\.path), [claude.path, codex.path])
        XCTAssertNil(DeveloperIndexCustomDirectory(FileManager.default.homeDirectoryForCurrentUser))
        XCTAssertNil(DeveloperIndexCustomDirectory(URL(fileURLWithPath: "/")))
    }

    func testCustomEntryStaleIdentityAndSymlinkRequireExplicitReselection() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let hidden = try directory(".codex", under: root)
        let initial = try XCTUnwrap(DeveloperIndexCustomDirectory(hidden))
        let moved = root.appendingPathComponent("old")
        try FileManager.default.moveItem(at: hidden, to: moved)
        _ = try directory(".codex", under: root)
        XCTAssertNil(initial.validatedURL())
        let refreshed = DeveloperIndexCustomDirectory.merging([hidden], into: [initial]).entries
        XCTAssertEqual(refreshed.count, 1)
        XCTAssertNotEqual(refreshed[0].identity, initial.identity)
        XCTAssertNotNil(refreshed[0].validatedURL())
        try FileManager.default.removeItem(at: hidden)
        try FileManager.default.createSymbolicLink(at: hidden, withDestinationURL: moved)
        XCTAssertNil(refreshed[0].validatedURL())
        XCTAssertNil(DeveloperIndexCustomDirectory(hidden))
    }

    func testCustomEntriesPersistIndependentlyOfDiscoveryAndEnforceLimit() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "FinderX.CustomIndexFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertTrue(settings.developerIndexGuardCustomDirectories.isEmpty)
        let entries = try (0..<70).map { try XCTUnwrap(DeveloperIndexCustomDirectory(directory("custom-\($0)", under: root))) }
        let merged = DeveloperIndexCustomDirectory.merging(entries.map(\.url), into: [])
        XCTAssertEqual(merged.entries.count, 64)
        XCTAssertEqual(merged.accepted, 64)
        settings.developerIndexGuardCustomDirectories = entries + [entries[0]]
        settings.developerIndexGuardEnabled = false
        XCTAssertEqual(settings.developerIndexGuardCustomDirectories, Array(entries.prefix(64)))
        XCTAssertTrue(settings.developerIndexGuardRoots.isEmpty)
        let reopened = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertEqual(reopened.developerIndexGuardCustomDirectories, Array(entries.prefix(64)))
        XCTAssertFalse(reopened.developerIndexGuardEnabled)
    }

    @MainActor
    func testCustomModeControlsConstructOffscreen() throws {
        let content = try XCTUnwrap(DeveloperIndexGuardWindowController.shared.window?.contentView)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let mode = try XCTUnwrap(descendants(content).compactMap { $0 as? NSSegmentedControl }.first(where: { $0.segmentCount == 3 }))
        XCTAssertEqual(mode.segmentCount, 3)
        content.layoutSubtreeIfNeeded()
        XCTAssertTrue(descendants(content).contains { ($0 as? NSTableView)?.tableColumns.contains(where: { $0.identifier.rawValue == "indexCount" }) == true })
    }

    func testMultiLanguageBuildCandidatesRequireRealLayoutAndPruneDependencies() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try directory("app", under: root)
        try file("pyproject.toml", under: project)
        try file("pom.xml", under: project)
        try file("build.gradle.kts", under: project)
        let maven = try directory("target", under: project)
        _ = try directory("classes", under: maven)
        let gradle = try directory("build", under: project)
        _ = try directory("generated", under: gradle)
        let venv = try directory("venv", under: project)
        let hidden = try directory(".venv", under: project)
        let namedEnv = try directory("env", under: project)
        for env in [venv, hidden, namedEnv] {
            try file("pyvenv.cfg", under: env)
            _ = try directory("bin", under: env)
            let lib = try directory("lib/python/site-packages", under: env)
            for i in 0..<500 { try file("package-\(i).py", under: lib) }
        }
        let unrelated = try directory("unrelated", under: root)
        _ = try directory("build/classes", under: unrelated)
        _ = try directory("target/classes", under: unrelated)
        _ = try directory("venv/lib", under: unrelated)
        _ = try directory("vendor", under: project)
        let go = try directory("go-app", under: root)
        try file("go.mod", under: go)
        let vendor = try directory("vendor", under: go)
        try file("modules.txt", under: vendor)
        let result = DeveloperIndexGuardScanner.scan(roots: [root])
        XCTAssertEqual(Set(result.candidates.map(\.path)), Set([maven.path, gradle.path, venv.path, hidden.path, namedEnv.path]))
        XCTAssertEqual(result.candidates.filter { $0.kind == .pythonEnvironment }.count, 3)
        XCTAssertNil(DeveloperIndexGuardScanner.validRoot(namedEnv.appendingPathComponent("lib/python/site-packages")))
        XCTAssertEqual(DeveloperIndexGuardScanner.discoverProject(near: namedEnv.appendingPathComponent("lib/python/site-packages"))?.path, project.path)
        XCTAssertTrue(result.candidates.allSatisfy { $0.validatedURL() != nil })
        XCTAssertLessThan(result.scannedEntries, 50)
    }

    func testSharedToolCacheInventoryIsBoundedAndVMDataCannotExport() throws {
        let home = try fixture(); defer { try? FileManager.default.removeItem(at: home) }
        let knownPaths = ["go/pkg/mod", "Library/Caches/go-build", "Library/Caches/pip", ".cache/uv",
                          ".npm/_cacache", ".cargo/registry", ".m2/repository", ".gradle/caches",
                          "Library/Developer/Xcode/DerivedData", "Library/Caches/Homebrew", "Library/Caches/lima"]
        for path in knownPaths {
            let cache = try directory(path, under: home)
            _ = try directory("large/dependency", under: cache)
        }
        let docker = try directory("Library/Containers/com.docker.docker/Data/vms", under: home)
        let group = try directory("Library/Group Containers/group.com.docker", under: home)
        let orb = try directory("Library/Group Containers/HUAQ24HBR6.dev.orbstack/data", under: home)
        let colima = try directory(".colima", under: home)
        let lima = try directory(".lima", under: home)
        let mount = try directory("OrbStack", under: home)
        _ = try directory(".docker", under: home)
        _ = try directory("go/src", under: home)
        _ = try directory("go/bin", under: home)
        let entries = DeveloperToolInventory.discover(home: home, environment: [:])
        XCTAssertEqual(entries.filter { $0.policy == .cache }.count, knownPaths.count)
        XCTAssertEqual(Set(entries.filter { $0.policy == .containerData }.map(\.path)), Set([docker, group, orb, colima, lima].map(\.path)))
        XCTAssertTrue(entries.filter { $0.policy == .containerData }.allSatisfy { $0.exclusionURL() == nil })
        XCTAssertTrue(entries.filter { $0.policy == .cache }.allSatisfy { $0.exclusionURL() != nil })
        XCTAssertFalse(entries.contains { $0.path == mount.path || $0.path.hasSuffix("/.docker") || $0.path.hasSuffix("/go/src") || $0.path.hasSuffix("/go/bin") })
    }

    func testConfiguredToolPathsAreReviewOnlyAndCannotEscapeHomeOrFollowLinks() throws {
        let home = try fixture(); defer { try? FileManager.default.removeItem(at: home) }
        let other = try fixture(); defer { try? FileManager.default.removeItem(at: other) }
        let documents = try directory("Documents", under: home)
        let custom = try directory("custom-go", under: home)
        let conf = try directory("Library/Application Support/go", under: home)
        try Data("GOMODCACHE=\(custom.path)\nGOPROXY=https://example.invalid\n".utf8).write(to: conf.appendingPathComponent("env"))
        let link = home.appendingPathComponent("symlink")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        let entries = DeveloperToolInventory.discover(home: home, environment: [
            "PIP_CACHE_DIR": documents.path, "UV_CACHE_DIR": other.path, "GOCACHE": link.path,
            "GRADLE_USER_HOME": home.path
        ])
        XCTAssertEqual(Set(entries.map(\.path)), Set([documents.path, custom.path]))
        XCTAssertTrue(entries.allSatisfy { $0.policy == .configuredReview && $0.exclusionURL() == nil })
        let initial = try XCTUnwrap(entries.first { $0.path == custom.path })
        try FileManager.default.moveItem(at: custom, to: home.appendingPathComponent("old"))
        _ = try directory("custom-go", under: home)
        XCTAssertNil(initial.validatedURL())
        let disabled = DeveloperToolInventory.discover(home: home, environment: ["GOENV": "off"])
        XCTAssertFalse(disabled.contains { $0.path == custom.path })
    }

    func testLiveQueryAndInventoryPositiveControl() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_INDEX_QUERY_TEST"] == "1" else {
            throw XCTSkip("Opt-in read-only Spotlight positive control on indexed checkout")
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let count = try XCTUnwrap(DeveloperIndexQuery.count(at: root, timeout: 5))
        XCTAssertGreaterThan(count, 0, "Check this run has an indexed positive control, not an empty metadata store")
        let quick = DeveloperIndexQuery.probe(at: root, timeout: 0, sampleTimeout: 3)
        switch quick {
        case .count(let value): XCTAssertGreaterThan(value, 0)
        case .present: break
        case .unknown: XCTFail("A bounded first-hit probe should find an indexed control")
        }
        let t = ProcessInfo.processInfo.systemUptime
        let tools = DeveloperToolInventory.discover()
        let elapsed = ProcessInfo.processInfo.systemUptime - t
        XCTAssertTrue(tools.allSatisfy { $0.validatedURL() != nil })
        XCTAssertTrue(tools.filter { $0.policy != .cache }.allSatisfy { $0.exclusionURL() == nil })
        print("Index positive control: \(count); shared tool discovery: \(tools.count) paths in \(elapsed * 1000)ms")
        if let go = tools.first(where: { $0.path.hasSuffix("/go/pkg/mod") }) {
            let hits = DeveloperIndexQuery.count(at: go.directory.url, timeout: 5)
            print("Go module cache observed hits: \(hits.map(String.init) ?? "unavailable")")
        }
        if let pnpm = tools.first(where: { $0.path.hasSuffix("/Library/pnpm/store") }) {
            print("pnpm store bounded probe: \(DeveloperIndexQuery.probe(at: pnpm.directory.url))")
        }
    }

    func testReminderFingerprintsIgnoreRecreatedIdentityAndExcludeCustomOrRemovedRoots() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try file("package.json", under: root)
        let modules = try directory("node_modules", under: root)
        let first = try XCTUnwrap(DeveloperIndexGuardScanner.scan(roots: [root]).candidates.first)
        let key = DeveloperIndexReminderPolicy.fingerprint(first)
        XCTAssertEqual(key.count, 64)
        XCTAssertEqual(DeveloperIndexReminderPolicy.unseen([first, first], roots: [root.path], customPaths: [], history: []), [key])
        XCTAssertTrue(DeveloperIndexReminderPolicy.unseen([first], roots: [], customPaths: [], history: []).isEmpty)
        XCTAssertTrue(DeveloperIndexReminderPolicy.unseen([first], roots: [root.path], customPaths: [modules.path], history: []).isEmpty)
        try FileManager.default.moveItem(at: modules, to: root.appendingPathComponent("old-modules"))
        _ = try directory("node_modules", under: root)
        let recreated = try XCTUnwrap(DeveloperIndexGuardScanner.scan(roots: [root]).candidates.first)
        XCTAssertNotEqual(first.identity, recreated.identity)
        XCTAssertEqual(DeveloperIndexReminderPolicy.fingerprint(recreated), key)
        XCTAssertTrue(DeveloperIndexReminderPolicy.unseen([recreated], roots: [root.path], customPaths: [], history: [key]).isEmpty)
        let large = (0..<1100).map { String(format: "%064x", $0) }
        XCTAssertEqual(DeveloperIndexReminderPolicy.normalizedHistory(large).count, 1024)
        XCTAssertEqual(DeveloperIndexReminderPolicy.normalizedHistory([key, key, "invalid"]), [key])
    }

    @MainActor
    func testPassiveHUDNeverInterruptsVisibleOrFadingHUDOrProgress() {
        XCTAssertTrue(DynamicIslandHUD.permitsPassivePresentation(enabled: true, isPresenting: false,
                                                                  isPanelVisible: false, hasProgress: false))
        XCTAssertFalse(DynamicIslandHUD.permitsPassivePresentation(enabled: false, isPresenting: false,
                                                                   isPanelVisible: false, hasProgress: false))
        XCTAssertFalse(DynamicIslandHUD.permitsPassivePresentation(enabled: true, isPresenting: true,
                                                                   isPanelVisible: true, hasProgress: false))
        XCTAssertFalse(DynamicIslandHUD.permitsPassivePresentation(enabled: true, isPresenting: false,
                                                                   isPanelVisible: true, hasProgress: false))
        XCTAssertFalse(DynamicIslandHUD.permitsPassivePresentation(enabled: true, isPresenting: false,
                                                                   isPanelVisible: false, hasProgress: true))
        XCTAssertFalse(DynamicIslandHUD.canFinishProgress(activeID: "other-row", requestedID: "finished-row", allTransfersFinished: false))
        XCTAssertTrue(DynamicIslandHUD.canFinishProgress(activeID: "other-row", requestedID: "last-row", allTransfersFinished: true))
        XCTAssertTrue(DynamicIslandHUD.canFinishProgress(activeID: "same-row", requestedID: "same-row", allTransfersFinished: false))
    }

    @MainActor
    func testNavigationDiscoveryReminderDefersCoalescesAndPersistsAcrossServiceRestart() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try file("package.json", under: root)
        try file("Cargo.toml", under: root)
        try file("pyproject.toml", under: root)
        let modules = try directory("node_modules", under: root)
        _ = try directory("target", under: root)
        let suite = "FinderX.ReminderFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertTrue(settings.developerIndexGuardNotificationsEnabled)
        XCTAssertEqual(AppSettingsKey.developerIndexGuardNotificationsEnabled.domain, .indexGuard)
        var foreground = false
        var accepts = false
        var attempts = 0
        var delivered: [Int] = []
        let service = DeveloperIndexGuardService(settings: settings, isForeground: { foreground }, deliverReminder: { count in
            attempts += 1
            guard accepts else { return false }
            delivered.append(count)
            return true
        })
        defer { service.stop() }
        func waitFor(_ condition: @MainActor () -> Bool) async {
            let deadline = ProcessInfo.processInfo.systemUptime + 6
            while !condition() && ProcessInfo.processInfo.systemUptime < deadline {
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            XCTAssertTrue(condition(), "Expected discovery scan to complete")
        }
        service.noteVisitedDirectory(root)
        await waitFor { service.result.candidates.count == 2 && !service.isScanning }
        XCTAssertEqual(attempts, 0)
        XCTAssertTrue(settings.developerIndexGuardReminderHistory.isEmpty)
        foreground = true
        service.setReminderSessionActive(false)
        service.flushDiscoveryReminder()
        XCTAssertEqual(attempts, 0)
        service.setReminderSessionActive(true)
        XCTAssertEqual(attempts, 1) // Busy sink defers without acknowledging.
        XCTAssertTrue(settings.developerIndexGuardReminderHistory.isEmpty)
        accepts = true
        service.flushDiscoveryReminder()
        XCTAssertEqual(delivered, [2]) // One merged reminder rather than per directory.
        XCTAssertEqual(settings.developerIndexGuardReminderHistory.count, 2)
        service.flushDiscoveryReminder()
        XCTAssertEqual(delivered, [2])

        // Recreating node_modules is not a new candidate. A genuinely new path is.
        try FileManager.default.moveItem(at: modules, to: root.appendingPathComponent("old-modules"))
        _ = try directory("node_modules", under: root)
        _ = try directory("__pycache__", under: root)
        service.setManagerState(.other)
        service.scanNow()
        await waitFor { service.result.candidates.count == 3 && !service.isScanning }
        XCTAssertEqual(delivered, [2])
        service.setManagerState(.closed)
        XCTAssertEqual(delivered, [2, 1])
        XCTAssertEqual(settings.developerIndexGuardReminderHistory.count, 3)

        // Visible automatic list acknowledges discovery without covering it.
        service.setManagerState(.automatic)
        let child = try directory("src", under: root)
        _ = try directory("__pycache__", under: child)
        service.scanNow()
        await waitFor { service.result.candidates.count == 4 && !service.isScanning }
        XCTAssertEqual(delivered, [2, 1])
        XCTAssertEqual(settings.developerIndexGuardReminderHistory.count, 4)
        service.setManagerState(.closed)
        XCTAssertEqual(delivered, [2, 1])

        // Independent switch turns off alerts, but does not disable discovery.
        settings.developerIndexGuardNotificationsEnabled = false
        let child2 = try directory("tests", under: root)
        _ = try directory("__pycache__", under: child2)
        service.scanNow()
        await waitFor { service.result.candidates.count == 5 && !service.isScanning }
        XCTAssertEqual(delivered, [2, 1])
        settings.developerIndexGuardNotificationsEnabled = true
        service.refreshDiscoveryReminder()
        XCTAssertEqual(delivered, [2, 1, 1])
        let history = settings.developerIndexGuardReminderHistory
        XCTAssertEqual(history.count, 5)
        service.stop()

        let reopened = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        let restart = DeveloperIndexGuardService(settings: reopened, isForeground: { true }, deliverReminder: { count in
            delivered.append(count); return true
        })
        defer { restart.stop() }
        restart.noteVisitedDirectory(root)
        await waitFor { restart.result.candidates.count == 5 && !restart.isScanning }
        XCTAssertEqual(reopened.developerIndexGuardReminderHistory, history)
        XCTAssertEqual(delivered, [2, 1, 1])
    }

}

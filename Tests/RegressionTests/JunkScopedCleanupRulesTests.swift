import AppKit
import XCTest
@testable import FinderX

final class JunkScopedCleanupRulesTests: XCTestCase {
    private func inFixture(_ body: (String) throws -> Void) throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("finderx-scoped-junk-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: path) }
        try body(path.resolvingSymlinksInPath().path)
    }

    private func directory(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    func testMessagingCacheLeavesExcludeUserContentAndSymlinkEscape() throws {
        try inFixture { home in
            let profile = home + "/Library/Containers/com.tencent.xinWeChat/Data/Documents/app_data/radium/web/profiles/p1"
            let wecom = home + "/Library/Containers/com.tencent.WeWorkMac/Data/Documents/cefcache/p2"
            for leaf in ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage",
                         "Service Worker/ScriptCache", "IndexedDB", "Local Storage", "Cookies", "Bookmarks"] {
                try directory(profile + "/" + leaf); try directory(wecom + "/" + leaf)
            }
            let outside = home + "/protected"; try directory(outside)
            let aliasProfile = profile.replacingOccurrences(of: "p1", with: "link")
            try FileManager.default.createSymbolicLink(atPath: aliasProfile, withDestinationPath: outside)
            try directory(outside + "/Cache")
            let secondProfile = URL(fileURLWithPath: profile).deletingLastPathComponent().path + "/p3/Cache"
            try directory(secondProfile)
            let cacheLeaves: [String] = ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage"]
            var expected: Set<String> = [secondProfile]
            for leaf in cacheLeaves {
                expected.insert(profile + "/" + leaf)
                expected.insert(wecom + "/" + leaf)
            }
            let candidates = JunkScopedCleanupRules.cacheLeaves(home: home, control: FileOperationCancellation())
            XCTAssertEqual(Set(candidates.map(\.path)), expected)
            XCTAssertEqual(Set(candidates.map(\.name)).count, expected.count, "Repeated profile caches have distinct human labels")
            XCTAssertTrue(candidates.allSatisfy { !$0.occupancyOnly && !$0.owners.isEmpty })
            for path in expected { XCTAssertTrue(JunkScopedCleanupRules.cleanableCacheLeaf(path, home: home)) }
            for path in [profile, profile + "/IndexedDB", profile + "/Service Worker/ScriptCache",
                         profile + "/Local Storage", profile + "/Cookies", aliasProfile + "/Cache"] {
                XCTAssertFalse(JunkScopedCleanupRules.cleanableCacheLeaf(path, home: home), path)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: outside + "/Cache"))
        }
    }

    func testSharedContainerOwnerVerificationAndSensitivePathBoundary() throws {
        try inFixture { home in
            let groupRoot = home + "/Library/Group Containers/"
            let okay = groupRoot + "group.com.example.ordinary/Library/Caches"
            let unknown = groupRoot + "group.com.example.unknown/Caches"
            let sensitive = groupRoot + "group.com.example.password/Caches"
            let apple = groupRoot + "group.com.apple.shared/Caches"
            for path in [okay, unknown, sensitive, apple] { try directory(path) }
            let c = JunkScopedCleanupRules.cacheLeaves(home: home, control: FileOperationCancellation())
            XCTAssertTrue(c.first(where: { $0.path == okay })!.occupancyOnly)
            XCTAssertTrue(c.first(where: { $0.path == unknown })!.occupancyOnly)
            XCTAssertTrue(c.first(where: { $0.path == sensitive })!.occupancyOnly)
            XCTAssertNil(c.first(where: { $0.path == apple }))
            XCTAssertFalse(JunkScopedCleanupRules.cleanableCacheLeaf(okay, home: home))
            XCTAssertFalse(JunkScopedCleanupRules.cleanableCacheLeaf(unknown, home: home))
            XCTAssertFalse(JunkScopedCleanupRules.cleanableCacheLeaf(sensitive, home: home))
        }
    }

    func testLsofAndUnknownOccupancyFailClosed() {
        let path = "/synthetic/cache"
        let control = FileOperationCancellation()
        let idle: JunkCLICommandRunner.Run = { _, args, _, _, _ in
            XCTAssertEqual(args, ["-t", "+D", path])
            return .init(exitCode: 1, output: "")
        }
        XCTAssertTrue(JunkScopedCleanupRules.ownerIsIdle(path, control: control, run: idle))
        for result in [JunkCLICommandRunner.Result(exitCode: 0, output: "123"),
                       .init(exitCode: 1, output: "permission warning"),
                       .init(exitCode: -1, output: ""), .init(exitCode: -2, output: "")] {
            XCTAssertFalse(JunkScopedCleanupRules.ownerIsIdle(path, run: { _,_,_,_,_ in result }))
        }
        control.cancel()
        XCTAssertFalse(JunkScopedCleanupRules.ownerIsIdle(path, control: control, run: idle))
        XCTAssertNil(JunkScopedCleanupRules.allocatedBytes(path, control: control, run: { _,_,_,_,_ in .init(exitCode: 0, output: "1024\tcache") }))
        XCTAssertNil(JunkScopedCleanupRules.allocatedBytes(path, control: FileOperationCancellation(),
                                                           run: { _,_,_,_,_ in .init(exitCode: 1, output: "1024\tcache") }))
    }

    func testEmptySharedCacheAllocationDoesNotSpawnDU() throws {
        try inFixture { home in
            let root = home + "/Library/Group Containers/group.com.example.test/Caches"
            try directory(root)
            var calls = 0
            let run: JunkCLICommandRunner.Run = { _, _, _, _, _ in
                calls += 1
                return .init(exitCode: 0, output: "12\tfixture")
            }
            let empty = JunkScopedCleanupRules.allocatedBytes(root, control: FileOperationCancellation(), run: run)
            XCTAssertNotNil(empty)
            XCTAssertEqual(calls, 0, "Empty cache placeholder should not launch du")
            try Data([1]).write(to: URL(fileURLWithPath: root + "/content"))
            XCTAssertEqual(JunkScopedCleanupRules.allocatedBytes(root, control: FileOperationCancellation(), run: run), 12 * 1024)
            XCTAssertEqual(calls, 1, "Nonempty directories still use bounded du")
        }
    }

    func testVersionInventoryNeverAssumesMissingOrNewlyChangedActiveVersionIsStale() throws {
        try inFixture { home in
            let root = home + "/versions"
            for version in ["1.0.0", "1.1.0", "1.9.0", "1.10.0", "not-a-version"] {
                try directory(root + "/" + version)
            }
            let link = home + "/active"
            XCTAssertEqual(JunkScopedCleanupRules.verifiedRetiredVersions(root: root, activeLink: nil, home: home), [])
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: root + "/1.0.0")
            XCTAssertEqual(JunkScopedCleanupRules.verifiedRetiredVersions(root: root, activeLink: link, home: home),
                           [root + "/1.1.0", root + "/1.9.0"])
            try FileManager.default.removeItem(atPath: link)
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: root + "/1.9.0")
            XCTAssertEqual(JunkScopedCleanupRules.verifiedRetiredVersions(root: root, activeLink: link, home: home),
                           [root + "/1.0.0", root + "/1.1.0"])
            try FileManager.default.removeItem(atPath: link)
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: root + "/2.0.0")
            XCTAssertEqual(JunkScopedCleanupRules.verifiedRetiredVersions(root: root, activeLink: link, home: home), [])
        }
        for leaf in ["staging", "daemon-releases", "marketplace-staging", "Crashpad/pending"] {
            XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/test/Library/Application Support/Codex/" + leaf))
        }
        XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/test/Library/Developer/CoreSimulator/Devices"))
    }

    func testOwnerCachePathRejectsArbitraryHomeDirectoryAndSymlinkRedirect() throws {
        try inFixture { home in
            let root = home + "/.cache/uv"
            try directory(root)
            try directory(home + "/Documents/uv")
            XCTAssertEqual(JunkCLIPreviewService.safeOwnerCachePath(root, tool: .uvCachePrune, home: home, environment: [:]), root)
            XCTAssertNil(JunkCLIPreviewService.safeOwnerCachePath(home + "/Documents/uv", tool: .uvCachePrune, home: home, environment: ["XDG_CACHE_HOME": home + "/Documents"]))
            XCTAssertNil(JunkCLIPreviewService.safeOwnerCachePath(root + "\nother", tool: .uvCachePrune, home: home, environment: [:]))
            try FileManager.default.removeItem(atPath: root)
            try FileManager.default.createSymbolicLink(atPath: root, withDestinationPath: home + "/Documents/uv")
            XCTAssertNil(JunkCLIPreviewService.safeOwnerCachePath(root, tool: .uvCachePrune, home: home, environment: [:]))
        }
    }

    func testUVPreviewRevalidatesPhysicalScopeAndOwnerAndNeverCountsOccupancyAsReclaim() throws {
        try inFixture { home in
            let path = home + "/.cache/uv"; try directory(path)
            // Mock du reports a nonempty store; keep the physical fixture
            // consistent with the empty-directory scan fast path.
            try Data(repeating: 0x42, count: 1024 * 1024).write(to: URL(fileURLWithPath: path + "/cached-package"))
            let binary = "/usr/bin/true"
            let control = FileOperationCancellation()
            var commands: [[String]] = []
            var expectedPath = path
            var isBusy = false
            let run: JunkCLICommandRunner.Run = { executable, args, env, _, _ in
                commands.append(args)
                if executable == "/usr/bin/du" { return .init(exitCode: 0, output: "1024\t" + path) }
                if executable == "/usr/sbin/lsof" { return .init(exitCode: isBusy ? 0 : 1, output: isBusy ? "123" : "") }
                if args == ["cache", "dir"] { return .init(exitCode: 0, output: expectedPath) }
                if args == ["cache", "prune"] {
                    XCTAssertEqual(env["UV_CACHE_DIR"], path)
                    return .init(exitCode: 0, output: "done")
                }
                XCTFail("Unexpected command \(args)")
                return .init(exitCode: 1, output: "")
            }
            let preview = JunkCLIPreviewService.inspect(.uvCachePrune, binary: binary, control: control,
                                                        homeDirectory: home, run: run)
            XCTAssertEqual(preview.kind, .upperBound)
            XCTAssertEqual(preview.size, 1024 * 1024)
            XCTAssertEqual(preview.estimatedBytes, 0)
            XCTAssertFalse(commands.contains(["cache", "prune"]))
            isBusy = true
            XCTAssertFalse(JunkCLIPreviewService.execute(.uvCachePrune, binary: binary, expected: preview,
                control: control, homeDirectory: home, currentProcessCommands: { ["other"] }, run: run).success)
            isBusy = false
            XCTAssertFalse(JunkCLIPreviewService.execute(.uvCachePrune, binary: binary, expected: preview,
                control: control, homeDirectory: home, currentProcessCommands: { ["uv cache prune"] }, run: run).success)
            XCTAssertFalse(commands.contains(["cache", "prune"]))
            XCTAssertTrue(JunkCLIPreviewService.execute(.uvCachePrune, binary: binary, expected: preview,
                control: control, homeDirectory: home, currentProcessCommands: { ["other"] }, run: run).success)
            XCTAssertEqual(commands.filter { $0 == ["cache", "prune"] }.count, 1)
            commands.removeAll()
            let moved = home + "/.cache/old"; try FileManager.default.moveItem(atPath: path, toPath: moved); try directory(path)
            XCTAssertFalse(JunkCLIPreviewService.execute(.uvCachePrune, binary: binary, expected: preview,
                control: control, homeDirectory: home, currentProcessCommands: { ["other"] }, run: run).success)
            XCTAssertFalse(commands.contains(["cache", "prune"]))
            expectedPath = home + "/Documents"
            XCTAssertFalse(JunkCLIPreviewService.inspect(.uvCachePrune, binary: binary, control: control,
                homeDirectory: home, run: run).canExecute)
        }
    }

    func testSimulatorAvailabilityIsExplicitAndBootedUnknownAreNeverEligible() {
        let unavailable = UUID().uuidString, available = UUID().uuidString, booted = UUID().uuidString
        let json = """
        {"devices":{"runtime":[
          {"udid":"\(unavailable)","isAvailable":false,"state":"Shutdown"},
          {"udid":"\(available)","isAvailable":true,"state":"Shutdown"},
          {"udid":"\(booted)","isAvailable":false,"state":"Booted"}
        ]}}
        """
        XCTAssertEqual(JunkScopedCleanupRules.unavailableSimulators(json: json), [unavailable.lowercased()])
        XCTAssertNil(JunkScopedCleanupRules.unavailableSimulators(json: "{invalid"))
        XCTAssertNil(JunkScopedCleanupRules.unavailableSimulators(json: "{\"devices\":{\"runtime\":[{\"udid\":\"\(unavailable)\"}]}}"))
    }
    func testCodexDaemonKeepSetExcludesCurrentAndPendingAndRefusesInvalidMarker() throws {
        try inFixture { home in
            let installer = home + "/.codex/packages/app-server-daemon"
            let releases = installer + "/releases"
            for name in ["1.0.0", "2.0.0", "3.0.0"] { try directory(releases + "/" + name) }
            try FileManager.default.createSymbolicLink(atPath: installer + "/current", withDestinationPath: releases + "/2.0.0")
            let marker = installer + "/auto-update-version"
            try "3.0.0".write(toFile: marker, atomically: true, encoding: .utf8)
            XCTAssertEqual(JunkScopedCleanupRules.retiredCodexDaemonReleases(home: home), [releases + "/1.0.0"])
            try "../outside".write(toFile: marker, atomically: true, encoding: .utf8)
            XCTAssertTrue(JunkScopedCleanupRules.retiredCodexDaemonReleases(home: home).isEmpty)
            XCTAssertTrue(JunkCleanupScanner.isProtectedPath(releases))
        }
    }

    func testReadOnlyOldFilesSizeIgnoresNewWrongExtensionAndSymlinks() throws {
        try inFixture { home in
            let root = home + "/logs"; try directory(root)
            let data = Data(repeating: 0x42, count: 65536)
            let old = root + "/old.log"
            let now = Date()
            for name in ["old.log", "fresh.log", "old.txt"] {
                let path = root + "/" + name
                try data.write(to: URL(fileURLWithPath: path))
                if name != "fresh.log" {
                    try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-10 * 86400)], ofItemAtPath: path)
                }
            }
            try FileManager.default.createSymbolicLink(atPath: root + "/link.log", withDestinationPath: old)
            let expected = JunkScopedCleanupRules.allocatedBytes(old, control: FileOperationCancellation())
            let rule = JunkScopedCleanupRules.OldFileRule(days: 7, suffixes: ["log"], maxDepth: 2)
            XCTAssertEqual(JunkScopedCleanupRules.allocatedOldFiles(root, rule: rule, control: FileOperationCancellation(), now: now), expected)
            let cancel = FileOperationCancellation(); cancel.cancel()
            XCTAssertNil(JunkScopedCleanupRules.allocatedOldFiles(root, rule: rule, control: cancel))
        }
    }

    /// Real, read-only inventory through the exact scoped rules and owner
    /// previews. Never enumerate message records, open profiles, or call a
    /// mutating operation; print only category totals/status, not user paths.
    func testLiveReadOnlyScopedCacheInventory() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SCOPED_CLEANUP_LIVE"] == "1" else {
            throw XCTSkip("Opt-in local cache allocation and owner discovery")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let control = FileOperationCancellation()
        let leaves = JunkScopedCleanupRules.cacheLeaves(home: home, control: control)
        let running = JunkCleanupScanner.RunningAppSnapshot.capture()
        let commands = JunkCleanupScanner.captureActiveProcessCommands()
        for (label, owners) in [("wechat", JunkScopedCleanupRules.wechatOwners),
                                ("wecom", JunkScopedCleanupRules.wecomOwners),
                                ("obsidian", JunkScopedCleanupRules.obsidianOwners)] {
            let scoped = leaves.filter { $0.owners == owners }
            var measured: Int64 = 0
            var unknown = 0
            for leaf in scoped {
                XCTAssertTrue(JunkScopedCleanupRules.cleanableCacheLeaf(leaf.path, home: home))
                if let bytes = JunkScopedCleanupRules.allocatedBytes(leaf.path, control: control) {
                    measured += bytes
                } else { unknown += 1 }
            }
            let active = running.matchingRunningAppDisplayName(forTokens: owners, activeProcessCommands: commands) != nil
            print("SCOPED_CLEANUP_LIVE \(label) roots=\(scoped.count) allocation=\(measured) unknown=\(unknown) running=\(active)")
        }
        let tools: [(String, JunkCLICleanupTool)] = [
            ("uv", .uvCachePrune), ("bun", .bunCacheRemove), ("go", .goBuildCacheClean),
            ("corepack", .corepackCacheClean)
        ]
        for (name, tool) in tools {
            guard let binary = JunkCleanupScanner.resolveCLIBinary(name) else {
                print("SCOPED_CLEANUP_LIVE \(name) unavailable=noTool"); continue
            }
            let preview = JunkCLIPreviewService.inspect(tool, binary: binary, control: control)
            XCTAssertEqual(preview.estimatedBytes, 0, "Tool allocation is not confirmed reclaimed space")
            if preview.canExecute {
                XCTAssertNotNil(preview.context)
                XCTAssertFalse(preview.command.isEmpty)
            }
            print("SCOPED_CLEANUP_LIVE \(name) kind=\(preview.kind) allocation=\(preview.size.map(String.init) ?? "unknown") canExecute=\(preview.canExecute)")
        }
        XCTAssertFalse(control.isCancelled)
    }

    #if DEBUG
    @MainActor
    func testNativeReadOnlyRowsCannotBeSelectedButRemainVisibleWithSize() throws {
        _ = NSApplication.shared
        let view = JunkCleanupView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        let host = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = view
        defer { host.close() }
        let size: Int64 = 4096
        let occupied = JunkItem(id: "occupied", category: .developerCaches, name: "Stored payload",
            detail: "Allocation only", url: URL(fileURLWithPath: "/fixture/payload"), bytes: 0,
            fileCount: 1, safety: .review, defaultSelected: false,
            emptiesContentsDirectly: false, modified: nil, isDirectory: true,
            isPreviewOnly: true, previewSpecificBytes: size)
        let leaf = JunkItem(id: "leaf", category: .developerCaches, name: "Verified leaf",
            detail: "Cache leaf", url: URL(fileURLWithPath: "/fixture/Cache"), bytes: 1024,
            fileCount: 1, safety: .review, defaultSelected: false,
            emptiesContentsDirectly: false, modified: nil, isDirectory: true, isScopedCacheLeaf: true)
        let summary = JunkCategorySummary(category: .developerCaches, items: [occupied, leaf])
        XCTAssertEqual(summary.totalBytes, leaf.bytes)
        view.installCLIPreviewFixture([occupied, leaf])
        view.layoutSubtreeIfNeeded()
        let outline = view.testCLIOutline
        func button(_ id: String) throws -> NSButton {
            let row = try XCTUnwrap((0..<outline.numberOfRows).first(where: { view.testCLIRowID($0) == id }))
            let cell = try XCTUnwrap(outline.view(atColumn: 0, row: row, makeIfNecessary: true))
            return try XCTUnwrap(cell.subviews.first as? NSButton)
        }
        let readOnly = try button(occupied.id)
        XCTAssertTrue(readOnly.isHidden); XCTAssertFalse(readOnly.isEnabled)
        XCTAssertFalse(view.testCLICleanEnabled)
        readOnly.performClick(nil)
        XCTAssertTrue(view.testCLISelectedIDs.isEmpty)
        try button(leaf.id).performClick(nil)
        XCTAssertEqual(view.testCLISelectedIDs, [leaf.id])
        XCTAssertTrue(view.testCLICleanEnabled)
    }
    #endif

}

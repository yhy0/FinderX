import AppKit
import XCTest
@testable import FinderX

final class JunkCLICleanupPreviewTests: XCTestCase {
    typealias CommandResult = JunkCLICommandRunner.Result

    func testBrewDryRunParsesActualRowsAndTotalsIncludingZeroSize() {
        let sample = """
        Warning: Skipping example: most recent version not installed
        Would remove: /opt/homebrew/Cellar/python@3.14/3.14.7 (1,136 files, 20.9MB)
        Would remove (empty directory): /opt/homebrew/share/pear/htdocs
        ==> This operation would free approximately 20.9MB of disk space.
        """
        let preview = JunkCLIPreviewService.parseBrewCleanup(sample)
        XCTAssertEqual(preview.entries.count, 2)
        XCTAssertEqual(preview.entries[0].label, "/opt/homebrew/Cellar/python@3.14/3.14.7")
        XCTAssertEqual(preview.entries[0].bytes, 20_900_000)
        XCTAssertEqual(preview.entries[1].bytes, 0)
        XCTAssertEqual(preview.total, 20_900_000)
        XCTAssertEqual(JunkCLIPreviewService.bytes("1.5GiB"), 1_610_612_736)
        XCTAssertNil(JunkCLIPreviewService.bytes("unknown"))
        XCTAssertNil(JunkCLIPreviewService.bytes("99999EB"))
        XCTAssertEqual(JunkCLIPreviewService.reclaimedBytes("Deleted Images:\nTotal reclaimed space: 12.0MB"), 12_000_000)
        XCTAssertEqual(JunkCLIPreviewService.reclaimedBytes("==> This operation has freed approximately 20.9MB of disk space."), 20_900_000)
        XCTAssertNil(JunkCLIPreviewService.reclaimedBytes("succeeded"))
    }

    func testBrewOperationsAreIndependentAndRevalidateExactPreviewBeforeMutation() {
        let control = FileOperationCancellation()
        let binary = "/fixture/brew"
        let dry = "Would remove: /fixture/Cellar/foo/1 (1.2MB)\n==> This operation would free approximately 1.2MB of disk space."
        var calls: [[String]] = []
        var currentDry = dry
        let runner: JunkCLICommandRunner.Run = { _, args, _, _, _ in
            calls.append(args)
            if args == ["cleanup","--prune=30","--dry-run"] { return .init(exitCode: 0, output: currentDry) }
            if args == ["cleanup","--prune=30"] { return .init(exitCode: 0, output: "This operation has freed approximately 1.2MB of disk space.") }
            if args == ["autoremove","--dry-run"] { return .init(exitCode: 0, output: "") }
            XCTFail("Unexpected command \(args)")
            return .init(exitCode: 1, output: "")
        }
        let cleanup = JunkCLIPreviewService.inspect(.homebrewCleanup, binary: binary, control: control, run: runner)
        XCTAssertTrue(cleanup.canExecute)
        XCTAssertEqual(cleanup.estimatedBytes, 1_200_000)
        XCTAssertEqual(calls, [["cleanup","--prune=30","--dry-run"]])
        let autoremove = JunkCLIPreviewService.inspect(.homebrewAutoremove, binary: binary, control: control, run: runner)
        XCTAssertEqual(autoremove.kind, .empty)
        XCTAssertFalse(autoremove.canExecute)
        XCTAssertEqual(JunkCLIPreviewService.parseBrewAutoremove("==> Would autoremove 2 unneeded formulae:\nfoo\nbar"), ["foo","bar"])
        XCTAssertNil(JunkCLIPreviewService.parseBrewAutoremove("==> Would autoremove 2 unneeded formulae:\nfoo"))
        calls.removeAll()
        currentDry = dry.replacingOccurrences(of: "/foo/1", with: "/new/2")
        let stale = JunkCLIPreviewService.execute(.homebrewCleanup, binary: binary, expected: cleanup, control: control, run: runner)
        XCTAssertFalse(stale.success)
        XCTAssertEqual(calls, [["cleanup","--prune=30","--dry-run"]], "No destructive call on changed preview")
        calls.removeAll()
        currentDry = dry
        let result = JunkCLIPreviewService.execute(.homebrewCleanup, binary: binary, expected: cleanup, control: control, run: runner)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.reportedBytes, 1_200_000)
        XCTAssertEqual(calls, [["cleanup","--prune=30","--dry-run"],["cleanup","--prune=30"]])
        XCTAssertFalse(calls.contains(["autoremove"]))
    }

    func testDockerRejectsPodmanAliasAndRemoteEndpointWithoutEngineQuery() throws {
        let control = FileOperationCancellation()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let podman = root.appendingPathComponent("podman")
        try Data().write(to: podman)
        let docker = root.appendingPathComponent("docker")
        try FileManager.default.createSymbolicLink(at: docker, withDestinationURL: podman)
        var called = false
        let rejected = JunkCLIPreviewService.inspect(.dockerImagePrune, binary: docker.path, control: control, run: { _, _, _, _, _ in
            called = true; return .init(exitCode: 1, output: "")
        })
        XCTAssertEqual(rejected.kind, .unavailable)
        XCTAssertFalse(called)
        var calls: [[String]] = []
        let remote = JunkCLIPreviewService.inspect(.dockerImagePrune, binary: "/fixture/docker", control: control, run: { _, args, _, _, _ in
            calls.append(args)
            if args == ["context","show"] { return .init(exitCode: 0, output: "production") }
            if args.starts(with: ["context","inspect"]) { return .init(exitCode: 0, output: "ssh://remote") }
            XCTFail("Unexpected engine query"); return .init(exitCode: 1, output: "")
        })
        XCTAssertEqual(remote.kind, .unavailable)
        XCTAssertLessThanOrEqual(calls.count, 2)
    }

    func testDockerLocalPreviewPinsContextAndNeverCountsSharedSizeAsReclaim() {
        let control = FileOperationCancellation()
        var calls: [[String]] = []
        let output = """
        {"ID":"sha256:aaa","Repository":"<none>","Tag":"<none>","Size":"12MB"}
        {"ID":"sha256:aaa","Repository":"<none>","Tag":"<none>","Size":"12MB"}
        {"ID":"sha256:bbb","Repository":"<none>","Tag":"<none>","Size":"3MB"}
        """
        let runner: JunkCLICommandRunner.Run = { _, args, env, _, _ in
            calls.append(args)
            if args == ["context","show"] { return .init(exitCode: 0, output: "desktop-linux") }
            if args.starts(with: ["context","inspect"]) { return .init(exitCode: 0, output: "unix:///fixture/docker.sock") }
            XCTAssertEqual(env["DOCKER_CONTEXT"], "desktop-linux")
            XCTAssertEqual(env["BUILDX_BUILDER"], "desktop-linux")
            if args.starts(with: ["--context","desktop-linux","info"]) { return .init(exitCode: 0, output: "28.0") }
            if args.starts(with: ["--context","desktop-linux","image","ls"]) { return .init(exitCode: 0, output: output) }
            if args == ["--context","desktop-linux","image","prune","-f"] { return .init(exitCode: 0, output: "Total reclaimed space: 0B") }
            XCTFail("Unexpected command \(args)"); return .init(exitCode: 1, output: "")
        }
        let preview = JunkCLIPreviewService.inspect(.dockerImagePrune, binary: "/fixture/docker", control: control, run: runner)
        XCTAssertEqual(preview.kind, .upperBound)
        XCTAssertTrue(preview.canExecute)
        XCTAssertEqual(preview.entries.count, 2)
        XCTAssertEqual(preview.size, 15_000_000)
        XCTAssertEqual(preview.estimatedBytes, 0, "Shared image layers cannot inflate the reclaim estimate")
        XCTAssertFalse(calls.contains(where: { $0.contains("prune") }))
        let result = JunkCLIPreviewService.execute(.dockerImagePrune, binary: "/fixture/docker", expected: preview, control: control, run: runner)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.reportedBytes, 0)
        XCTAssertEqual(calls.last, ["--context","desktop-linux","image","prune","-f"])
        let build = """
        {"ID":"abc","Description":"ordinary cache","Reclaimable":true,"Shared":false,"Size":"2000000","Type":"regular"}
        {"ID":"def","Description":"active cache","Reclaimable":false,"Shared":false,"Size":"2000000","Type":"regular"}
        {"ID":"ghi","Description":"internal cache","Reclaimable":true,"Shared":true,"Size":"1000","Type":"internal"}
        """
        XCTAssertEqual(JunkCLIPreviewService.dockerEntries(build, build: true)?.count, 1)
        XCTAssertNil(JunkCLIPreviewService.dockerEntries("not valid JSON", build: true))
    }

    func testPodmanUniqueLayerSizesExcludeReferencedImagesAndVerifyMachine() {
        let images = """
        [{"Id":"abcdef0123456789","Dangling":true,"Containers":0,"Size":8000000000},
         {"Id":"fedcba9876543210","Dangling":true,"Containers":1,"Size":9000000000}]
        """
        let df = """
        <none> <none> abcdef012345 6 weeks 8GB 7.9GB 0.1GB 0
        <none> <none> fedcba987654 6 weeks 9GB 8GB 1GB 1
        """
        let entries = JunkCLIPreviewService.podmanDanglingEntries(images: images, diskUsage: df)
        XCTAssertEqual(entries?.count, 1)
        XCTAssertEqual(entries?.first?.bytes, 100_000_000)
        XCTAssertNil(JunkCLIPreviewService.podmanDanglingEntries(images: "malformed", diskUsage: df))
        var calls: [[String]] = []
        let control = FileOperationCancellation()
        let runner: JunkCLICommandRunner.Run = { _, args, env, _, _ in
            calls.append(args)
            if args == ["system","connection","list","--format","json"] {
                return .init(exitCode: 0, output: #"[{"Name":"local-machine","Default":true,"IsMachine":true,"URI":"ssh://core@127.0.0.1:12345/run/podman.sock","Identity":"/fixture/key"}]"#)
            }
            if args == ["machine","inspect","local-machine"] {
                return .init(exitCode: 0, output: #"[{"Name":"local-machine","State":"running","SSHConfig":{"Port":12345,"IdentityPath":"/fixture/key"}}]"#)
            }
            if args.starts(with: ["--connection","local-machine","images"]) { return .init(exitCode: 0, output: images) }
            if args == ["--connection","local-machine","system","df","-v"] { return .init(exitCode: 0, output: df) }
            if args == ["--connection","local-machine","image","prune","-f"] {
                XCTAssertEqual(env["CONTAINER_CONNECTION"], "local-machine")
                return .init(exitCode: 0, output: "OK")
            }
            XCTFail("Unsafe or unexpected Podman command"); return .init(exitCode: 1, output: "")
        }
        let p = JunkCLIPreviewService.inspect(.podmanImagePrune, binary: "/fixture/podman", control: control, run: runner)
        XCTAssertEqual(p.kind, .guestEstimate)
        XCTAssertEqual(p.estimatedBytes, 0, "VM layers must not inflate the host allocation estimate")
        XCTAssertEqual(p.guestEstimatedBytes, 100_000_000)
        XCTAssertFalse(calls.contains { $0.contains("prune") })
        let result = JunkCLIPreviewService.execute(.podmanImagePrune, binary: "/fixture/podman", expected: p, control: control, run: runner)
        XCTAssertTrue(result.success)
        XCTAssertEqual(calls.last, ["--connection","local-machine","image","prune","-f"])
    }

    func testPodmanChangedConnectionOrStoppedContainerInvalidatesPreviewWithoutPruning() {
        let control = FileOperationCancellation()
        var machine = "local-machine"
        var attachedContainerCount = 0
        var calls: [[String]] = []
        let runner: JunkCLICommandRunner.Run = { _, args, _, _, _ in
            calls.append(args)
            if args == ["system","connection","list","--format","json"] {
                return .init(exitCode: 0, output: """
                [{"Name":"\(machine)","Default":true,"IsMachine":true,"URI":"ssh://core@127.0.0.1:12345/run/podman.sock","Identity":"/fixture/key"}]
                """)
            }
            if args == ["machine","inspect",machine] {
                return .init(exitCode: 0, output: """
                [{"Name":"\(machine)","State":"running","SSHConfig":{"Port":12345,"IdentityPath":"/fixture/key"}}]
                """)
            }
            if args.starts(with: ["--connection",machine,"images"]) {
                return .init(exitCode: 0, output: """
                [{"Id":"abcdef0123456789","Dangling":true,"Containers":\(attachedContainerCount),"Size":8000000000}]
                """)
            }
            if args == ["--connection",machine,"system","df","-v"] {
                return .init(exitCode: 0, output: "<none> <none> abcdef012345 6 weeks 8GB 7.9GB 0.1GB \(attachedContainerCount)")
            }
            XCTFail("No real or simulated prune command is authorized after state changes: \(args)")
            return .init(exitCode: 1, output: "")
        }
        let preview = JunkCLIPreviewService.inspect(.podmanImagePrune, binary: "/fixture/podman", control: control, run: runner)
        XCTAssertTrue(preview.canExecute)
        machine = "different-machine"
        calls.removeAll()
        let changedConnection = JunkCLIPreviewService.execute(.podmanImagePrune, binary: "/fixture/podman", expected: preview, control: control, run: runner)
        XCTAssertFalse(changedConnection.success)
        XCTAssertFalse(calls.contains { $0.contains("prune") })
        machine = "local-machine"
        attachedContainerCount = 1
        calls.removeAll()
        let referencedByStoppedContainer = JunkCLIPreviewService.execute(.podmanImagePrune, binary: "/fixture/podman", expected: preview, control: control, run: runner)
        XCTAssertFalse(referencedByStoppedContainer.success)
        XCTAssertFalse(calls.contains { $0.contains("prune") })
    }

    func testLocalStorePathAndCancellationDoNotPermitArbitraryTarget() {
        XCTAssertEqual(JunkCLIPreviewService.safeStorePath("/Users/test/Library/pnpm/store/v11", home: "/Users/test"), "/Users/test/Library/pnpm/store/v11")
        XCTAssertNil(JunkCLIPreviewService.safeStorePath("/Users/test", home: "/Users/test"))
        XCTAssertNil(JunkCLIPreviewService.safeStorePath("/Users/test/Library/pnpm/store/../../Documents", home: "/Users/test"))
        XCTAssertNil(JunkCLIPreviewService.safeStorePath("/Volumes/Remote/pnpm/store", home: "/Users/test"))
        let control = FileOperationCancellation()
        control.cancel()
        var called = false
        let preview = JunkCLIPreviewService.inspect(.pnpmStorePrune, binary: "/fixture/pnpm", control: control, run: { _,_,_,_,_ in
            called = true; return .init(exitCode: 1, output: "")
        })
        XCTAssertFalse(called)
        XCTAssertFalse(preview.canExecute)
    }

    func testRunnerCancelsOnlyOwnedChildPromptly() {
        let control = FileOperationCancellation()
        DispatchQueue.global().asyncAfter(deadline: .now()+0.15) { control.cancel() }
        let start = ProcessInfo.processInfo.systemUptime
        // Synthetic child only; no real package manager or filesystem write.
        let result = JunkCLICommandRunner.run("/bin/sleep", ["8"], [:], 10, control)
        XCTAssertEqual(result.exitCode, -2)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2.0)
    }

    #if DEBUG
    @MainActor
    func testNativeOutlineSeparatesSelectableOperationsFromPreviewRowsAndUnavailableTools() throws {
        _ = NSApplication.shared
        let view = JunkCleanupView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        let host = NSPanel(contentRect: view.frame, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = view
        defer { host.close() }
        let path = URL(fileURLWithPath: "/fixture/brew")
        func item(_ id: String, _ tool: JunkCLICleanupTool, _ kind: JunkCLIPreview.Kind, _ amount: Int64?) -> JunkItem {
            let entry = JunkCLIPreview.Entry("/opt/homebrew/Cellar/python@3.14/3.14.7", bytes: amount)
            let preview = JunkCLIPreview(kind: kind, size: amount, entries: (kind == .estimate || kind == .guestEstimate) ? [entry] : [],
                explanation: "Synthetic owner preview", scope: "fixture", context: nil, command: ["cleanup"], fingerprint: ["fixture"])
            let children = preview.entries.map { _ in
                JunkItem(id: id + "::detail", category: .developerCaches, name: entry.label, detail: "Read only",
                         url: path, bytes: amount ?? 0, fileCount: 0, safety: .review, defaultSelected: false,
                         emptiesContentsDirectly: false, modified: nil, isPreviewOnly: true, previewSpecificBytes: amount)
            }
            return JunkItem(id: id, category: .developerCaches, name: id, detail: preview.statusText, url: path,
                            bytes: preview.estimatedBytes, fileCount: 1, safety: .review, defaultSelected: false,
                            emptiesContentsDirectly: false, modified: nil, isExpandable: !children.isEmpty,
                            children: children, cleanupStrategy: .runCLICleanup(tool: tool), cliPreview: preview)
        }
        let a = item(L("Homebrew 旧版本与缓存", "Homebrew Old Versions & Cache"), .homebrewCleanup, .estimate, 20_900_000)
        let b = item(L("pnpm 存储修剪", "pnpm Store Prune"), .pnpmStorePrune, .upperBound, 17_438_474_240)
        let c = item(L("Docker 构建缓存清理 (>7天)", "Docker Build Cache Prune (>7d)"), .dockerBuilderPrune, .unavailable, nil)
        let guest = item(L("Podman 悬空镜像", "Podman Dangling Images"), .podmanImagePrune, .guestEstimate, 13_583_719_972)
        XCTAssertEqual(guest.bytes, 0)
        view.installCLIPreviewFixture([a,b,c,guest])
        view.layoutSubtreeIfNeeded()
        let outline = view.testCLIOutline
        func row(_ id: String) throws -> Int {
            try XCTUnwrap((0..<outline.numberOfRows).first(where: { view.testCLIRowID($0) == id }))
        }
        func button(_ id: String) throws -> NSButton {
            let cell = try XCTUnwrap(outline.view(atColumn: 0, row: row(id), makeIfNecessary: true))
            return try XCTUnwrap(cell.subviews.first as? NSButton)
        }
        XCTAssertFalse(view.testCLICleanEnabled)
        XCTAssertFalse(try button(c.id).isEnabled)
        try button(a.id).performClick(nil)
        XCTAssertEqual(view.testCLISelectedIDs, [a.id])
        XCTAssertTrue(view.testCLICleanEnabled)
        try button(b.id).performClick(nil)
        XCTAssertEqual(view.testCLISelectedIDs, [a.id,b.id])
        outline.expandItem(outline.item(atRow: try row(a.id)))
        let detail = try button(a.id+"::detail")
        XCTAssertTrue(detail.isHidden)
        XCTAssertFalse(detail.isEnabled)
        if let dir = ProcessInfo.processInfo.environment["FINDERX_CLI_PREVIEW_CAPTURE_DIR"],
           CGPreflightScreenCaptureAccess(), let screen = NSScreen.main, screen.frame.origin == .zero {
            host.ignoresMouseEvents = true
            host.hidesOnDeactivate = false
            host.level = .statusBar
            host.collectionBehavior = [.canJoinAllSpaces,.stationary]
            host.setFrameOrigin(NSPoint(x: screen.frame.midX-host.frame.width/2, y: screen.frame.midY-host.frame.height/2))
            host.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            let crop = host.frame.integral
            if screen.frame.contains(crop) {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x","-R","\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))",dir+"/cleanup-cli-preview.png"]
                try task.run(); task.waitUntilExit(); XCTAssertEqual(task.terminationStatus,0)
            }
            host.orderOut(nil)
        }
        try button(a.id).performClick(nil)
        XCTAssertEqual(view.testCLISelectedIDs, [b.id], "Each owner operation remains independently selectable")
        try button(b.id).performClick(nil)
        XCTAssertFalse(view.testCLICleanEnabled)
        XCTAssertTrue(view.testCLISelectedIDs.isEmpty)
        try button(guest.id).performClick(nil)
        XCTAssertEqual(view.testCLISelectedIDs, [guest.id])
        XCTAssertTrue(view.testCLICleanEnabled, "Guest estimate must remain selectable despite zero host estimate")
        try button(guest.id).performClick(nil)
        XCTAssertFalse(view.testCLICleanEnabled)
    }
    #endif

    func testLiveReadOnlyCLIInventory() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_CLI_PREVIEW_LIVE"] == "1" else { throw XCTSkip("Opt-in read-only package-tool inventory") }
        let control = FileOperationCancellation()
        let tools: [(String,JunkCLICleanupTool)] = [
            ("brew",.homebrewCleanup),("brew",.homebrewAutoremove),("docker",.dockerBuilderPrune),
            ("docker",.dockerImagePrune),("docker",.podmanImagePrune),("pnpm",.pnpmStorePrune)
        ]
        for (name,tool) in tools {
            guard let binary = JunkCleanupScanner.resolveCLIBinary(name) else { continue }
            let preview = JunkCLIPreviewService.inspect(tool, binary: binary, control: control)
            print("CLI_PREVIEW_LIVE \(tool.rawValue) kind=\(preview.kind) size=\(preview.size.map(String.init) ?? "unknown") entries=\(preview.entries.count) canExecute=\(preview.canExecute)")
            if URL(fileURLWithPath: binary).resolvingSymlinksInPath().lastPathComponent == "podman", tool != .podmanImagePrune {
                XCTAssertEqual(preview.kind, .unavailable)
                XCTAssertFalse(preview.canExecute)
            }
            if preview.kind == .upperBound || preview.kind == .guestEstimate { XCTAssertEqual(preview.estimatedBytes,0) }
        }
    }
}

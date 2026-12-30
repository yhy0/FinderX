import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Explicit opt-in workload measurements for registered feature boundaries
/// previously lacking a representative performance sample. The providers
/// use disposable fixtures; no system trash, actual paste, AX window move,
/// login-item changes, hardware writes, or lock actions are performed.
final class FeaturePerformanceBoundaryTests: XCTestCase {
    private func enabled() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_COVERAGE_PERF"] == "1" else {
            throw XCTSkip("Opt-in isolated feature-boundary performance")
        }
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-CoveragePerf-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root.resolvingSymlinksInPath().standardizedFileURL
    }

    private func timed<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let start = CACurrentMediaTime()
        let value = try work()
        print(String(format: "FEATURE_PERF %@ %.3f ms", name, (CACurrentMediaTime() - start) * 1000))
        return value
    }

    private func distribution(_ name: String, _ values: [Double]) {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return }
        let p50 = sorted[(sorted.count - 1) / 2]
        let p95 = sorted[min(sorted.count-1, Int(ceil(Double(sorted.count)*0.95))-1)]
        print(String(format: "FEATURE_PERF %@ n=%d p50=%.3fms p95=%.3fms max=%.3fms", name, sorted.count, p50, p95, sorted.last!))
    }

    func testBatchTrashReceiptAndRestorePerformance() throws {
        try enabled()
        let fm = FileManager.default
        let root = try fixture()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let trash = root.appendingPathComponent("fixture-trash", isDirectory: true)
        for dir in [source, trash] { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
        let expected = Data(repeating: 0x5A, count: 8192)
        let urls = (0..<400).map { source.appendingPathComponent("fixture-\($0).bin") }
        for url in urls { try expected.write(to: url) }
        let targets = try timed("delete prepare 400 immutable identities") { try urls.map { try FileRemovalTarget(url: $0) } }
        let report = timed("delete move 400 files with verified receipts") {
            FileOperations.remove(targets, mode: .trash, trash: { original in
                let destination = trash.appendingPathComponent(original.lastPathComponent)
                try fm.moveItem(at: original, to: destination)
                return destination
            }, notify: { _ in })
        }
        XCTAssertTrue(report.isComplete)
        XCTAssertEqual(report.trashChanges.count, urls.count)
        XCTAssertTrue(urls.allSatisfy { !fm.fileExists(atPath: $0.path) })
        try timed("delete restore 400 exact receipts") {
            for change in report.trashChanges {
                try change.validate()
                _ = try FileTransfer.move(change.current, identity: change.identity, to: change.original,
                                          control: FileOperationCancellation(), warning: { _ in }, progress: { _,_,_ in })
            }
        }
        for url in urls { XCTAssertEqual(try Data(contentsOf: url), expected) }
        let cancel = FileOperationCancellation()
        cancel.cancel()
        let newer = try urls.map { try FileRemovalTarget(url: $0) }
        let cancelled = timed("delete cancel before 400 operations") {
            FileOperations.remove(newer, mode: .permanent, control: cancel, permanent: { _ in XCTFail("cancelled fixture mutated") }, notify: { _ in XCTFail("cancelled notification") })
        }
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertEqual(cancelled.unattempted.count, 400)
    }

    func testEncryptedArchiveCreateInspectAndExtractPerformance() throws {
        try enabled()
        let fm = FileManager.default
        let root = try fixture()
        defer { try? fm.removeItem(at: root) }
        let payload = root.appendingPathComponent("payload", isDirectory: true)
        let output = root.appendingPathComponent("output", isDirectory: true)
        for dir in [payload, output] { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
        let bytes = Data((0..<32768).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ ($0 >> 8)) })
        for i in 0..<240 { try bytes.write(to: payload.appendingPathComponent("file-\(i).bin")) }
        let archive = root.appendingPathComponent("fixture.zip")
        try timed("archive encrypted ZIP creation 240 files 7.5MiB") {
            try LibArchiveEngine.createEncryptedZip(sources: [payload], root: root, explicitEntries: nil,
                archiveURL: archive, level: .balanced, flags: [], password: "isolated-fixture-password", progress: Progress(), onBytes: { _ in })
        }
        let inspection = try timed("archive inspect 240 entries") {
            try LibArchiveEngine.inspect(archiveURL: archive, candidatePasswords: ["isolated-fixture-password"])
        }
        XCTAssertTrue(inspection.hasEncryptedEntries)
        XCTAssertEqual(inspection.entries.filter { $0.path.hasSuffix(".bin") }.count, 240)
        let selected = root.appendingPathComponent("single.bin")
        _ = try timed("archive extract one selected entry") {
            try LibArchiveEngine.extractItem(archiveURL: archive, entryPath: "payload/file-120.bin", isDirectory: false, to: selected, candidatePasswords: ["isolated-fixture-password"])
        }
        XCTAssertEqual(try Data(contentsOf: selected), bytes)
        _ = try timed("archive full extraction 240 files") {
            try LibArchiveEngine.extract(archiveURL: archive, to: output, candidatePasswords: ["isolated-fixture-password"])
        }
        for i in 0..<240 { XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent("payload/file-\(i).bin")), bytes) }
    }

    @MainActor
    func testNativeRecentsTagsFailureAndDirectoryRecoveryPerformance() throws {
        try enabled()
        _ = NSApplication.shared
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for i in 0..<500 { try Data("fixture".utf8).write(to: root.appendingPathComponent("item-\(i).txt")) }
        var starts = 0
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root, virtualQueryStarter: { _ in starts += 1; return false },
                                        folderSizesEnabled: { false })
        defer { pane.setUpdatesPaused(true) }
        pane.view.frame = CGRect(x: 0, y: 0, width: 900, height: 500)
        pane.setBrowsingMode(.list, persist: false)
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        func waitForRows() -> Bool {
            let until = Date().addingTimeInterval(4)
            while list.numberOfRows != 500, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            return list.numberOfRows == 500
        }
        XCTAssertTrue(waitForRows())
        var switchTimes: [Double] = [], reloadTimes: [Double] = []
        for i in 0..<16 {
            list.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
            let begin = CACurrentMediaTime()
            if i.isMultiple(of: 2) { pane.showRecents() }
            else { pane.showFinderTag(FinderTag(name: "Synthetic tag", colorIndex: 0)) }
            switchTimes.append((CACurrentMediaTime()-begin)*1000)
            XCTAssertTrue(pane.selectedFileItems().isEmpty)
            XCTAssertEqual(list.numberOfRows, 0)
            let recovery = CACurrentMediaTime()
            pane.navigate(to: root)
            XCTAssertTrue(waitForRows())
            reloadTimes.append((CACurrentMediaTime()-recovery)*1000)
        }
        XCTAssertEqual(starts, 16)
        distribution("recents/tag failure entry 500 prior rows (no real index query)", switchTimes)
        distribution("recents/tag native directory recovery 500 rows", reloadTimes)
        let capacity = try timed("volume real read-only capacity") { try XCTUnwrap(VolumeCapacityInfo.read(for: root)) }
        XCTAssertGreaterThan(capacity.totalBytes, 0)
    }

    func testInteractionPolicyPerformanceWithoutSystemSideEffects() throws {
        try enabled()
        let screen = CGRect(x: -1400, y: 0, width: 1400, height: 900)
        let visible = CGRect(x: -1400, y: 62, width: 1400, height: 818)
        var hover: [Double] = [], paste: [Double] = [], tiling: [Double] = []
        let left = LinkedWindowTiling.Tile(id: 1, frame: CGRect(x: 0, y: 0, width: 600, height: 800), minimum: CGSize(width: 120, height: 80))
        let right = LinkedWindowTiling.Tile(id: 2, frame: CGRect(x: 600, y: 0, width: 600, height: 800), minimum: CGSize(width: 120, height: 80))
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 600, y: 400), tiles: [left, right]))
        for i in 0..<2000 {
            let anchor = CGRect(x: CGFloat(-1300 + (i % 20)*55), y: 2, width: 50, height: 50)
            let hoverStart = CACurrentMediaTime()
            let frame = DockHoverLayout.panelFrame(anchor: anchor, screenFrame: screen, visible: visible, size: CGSize(width: 300, height: 250))
            hover.append((CACurrentMediaTime()-hoverStart)*1000)
            XCTAssertTrue(visible.contains(frame))
            let pasteStart = CACurrentMediaTime()
            let decision = ClipboardDirectPastePolicy.decide(generationMatches: true, clipboardMatches: true, targetExists: true, intentMatches: true, isFrontmost: true, windowMatches: true, timedOut: i.isMultiple(of: 2))
            paste.append((CACurrentMediaTime()-pasteStart)*1000)
            XCTAssertEqual(decision, i.isMultiple(of: 2) ? .cancel : .deliver)
            let tileStart = CACurrentMediaTime()
            let width = CGFloat(400 + i % 400)
            let plan = session.plan(observed: CGRect(x: 0, y: 0, width: width, height: 800))
            tiling.append((CACurrentMediaTime()-tileStart)*1000)
            XCTAssertEqual(plan?.frames[2]?.maxX, 1200)
        }
        distribution("native Dock hover geometry MODEL (not AX or real window)", hover)
        distribution("direct paste decision MODEL (not actual paste)", paste)
        distribution("linked window seam planning MODEL (not actual window movement)", tiling)
    }

    func testScopedJunkScanAndCancellationPerformance() throws {
        try enabled()
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = try WorkflowFixtures.caches(in: root, count: 48)
        let before = try FileManager.default.contentsOfDirectory(atPath: cache.path).sorted()
        let report = timed("junk 48 eligible isolated cache leaves") { WorkflowFixtures.measureCaches(cache) }
        XCTAssertEqual(report.totalItems, 48)
        XCTAssertEqual(report.skippedRunningApps, ["Busy"])
        let cancelled = FileOperationCancellation()
        cancelled.cancel()
        let stopped = timed("junk pre-cancelled scan") { WorkflowFixtures.measureCaches(cache, control: cancelled) }
        XCTAssertEqual(stopped.totalItems, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).sorted(), before)
    }

    @MainActor
    func testFinderContextMenuAssemblyPerformance() throws {
        try enabled()
        _ = NSApplication.shared
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("fixture.txt")
        try Data("fixture".utf8).write(to: url)
        let item = try XCTUnwrap(FileItem(url: url))
        let handler = FinderContextMenuActions(directory: root) { _, _ in nil }
        var values: [Double] = []
        for _ in 0..<20 {
            autoreleasepool {
                let start = CACurrentMediaTime()
                let menu = ContextMenuBuilder.buildMenu(for: [item], handler: handler) {}
                values.append((CACurrentMediaTime()-start)*1000)
                XCTAssertTrue(menu.items.contains { $0.title == L("压缩…", "Compress…") })
                XCTAssertTrue(menu.items.contains { $0.title == L("在 Finder X 中定位", "Reveal in Finder X") })
            }
        }
        distribution("Finder context menu assembly 20 native menus (no share/action)", values)
    }

    func testSafetyPoliciesAndStartupCommandBoundaryPerformance() throws {
        try enabled()
        var battery: [Double] = [], presence: [Double] = [], dialog: [Double] = [], startup: [Double] = []
        let config = PresenceConfig(lockOnAwayEnabled: true, wakeOnApproachEnabled: true, pauseMediaOnAway: true,
                                    manualLockGuardEnabled: true, wakeCooldownSeconds: 12)
        let dev = PresenceTrustedDevice(name: "Watch", peripheralUUID: UUID().uuidString)
        let nearTel = [PresenceTrustedDeviceTelemetry(device: dev, rawRSSI: -52, smoothedRSSI: -52, state: .near, lastSeen: nil, isTimedOut: false, evidence: .near, ageSeconds: 0.5)]
        let awayTel = [PresenceTrustedDeviceTelemetry(device: dev, rawRSSI: -88, smoothedRSSI: -88, state: .away, lastSeen: nil, isTimedOut: false, evidence: .weakConfirmed, ageSeconds: 1.0)]
        for i in 0..<1000 {
            let low = i.isMultiple(of: 2)
            var start = CACurrentMediaTime()
            let decision = BatteryGuardPolicy.evaluate(hasBattery: true, onBattery: true, capacity: low ? 18 : 45,
                keepAwakeEnabled: true, lowProtectionEnabled: true, lowProtectionThreshold: 20,
                chargeLimitEnabled: false, chargeLimitPercent: 80, currentlyInhibitingCharge: false)
            battery.append((CACurrentMediaTime()-start)*1000)
            XCTAssertEqual(decision.isLowBatteryProtectionActive, low)
            XCTAssertEqual(decision.shouldHoldSleepAssertion, !low)
            start = CACurrentMediaTime()
            var sm = AwayLockStateMachine()
            _ = sm.tick(AwayLockTickInput(now: 1, enabled: true, systemAsleep: false, displayAsleep: false, osScreenLocked: false, scanHealthy: true, physicalHIDIdle: 0, config: config, telemetry: nearTel, lastNearConfirmedAt: [dev.id: 2]))
            _ = sm.tick(AwayLockTickInput(now: 5, enabled: true, systemAsleep: false, displayAsleep: false, osScreenLocked: false, scanHealthy: true, physicalHIDIdle: 0, config: config, telemetry: awayTel, lastNearConfirmedAt: [dev.id: 2]))
            let out = sm.tick(AwayLockTickInput(now: 30, enabled: true, systemAsleep: false, displayAsleep: false, osScreenLocked: false, scanHealthy: true, physicalHIDIdle: low ? 30 : 2, config: config, telemetry: awayTel, lastNearConfirmedAt: [dev.id: 2]))
            presence.append((CACurrentMediaTime()-start)*1000)
            XCTAssertEqual(out.effects, low ? [.lockScreen(pauseMedia: true, isSafetyRelock: false)] : [])
            start = CACurrentMediaTime()
            let path = FileDialogCompanionService.normalizeDialogPath("  \"/tmp/fixture-\(i)\"  ")
            dialog.append((CACurrentMediaTime()-start)*1000)
            XCTAssertEqual(path, "/tmp/fixture-\(i)")
        }
        for _ in 0..<10 {
            let start = CACurrentMediaTime()
            let result = StartupItemsScanner.runCommand("/bin/echo", arguments: ["fixture"], timeout: 2)
            startup.append((CACurrentMediaTime()-start)*1000)
            XCTAssertTrue(result.succeeded)
        }
        distribution("battery guard decision MODEL (no IOKit write)", battery)
        distribution("BLE presence lock authorization MODEL (no screen lock)", presence)
        distribution("platform file dialog path normalization MODEL (no AX input)", dialog)
        distribution("startup subprocess runner 10 harmless commands (no launchctl)", startup)
    }
}

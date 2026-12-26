import AppKit
import QuartzCore
import UniformTypeIdentifiers
import XCTest
@testable import FinderX

/// All roots, text, identities and radio observations in these workflows are
/// synthetic. The tests never enable a scanner, trigger a lock or paste data.
enum WorkflowFixtures {
    static func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-QA-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    static func caches(in parent: URL, count: Int) throws -> URL {
        let root = parent.appendingPathComponent("Caches", isDirectory: true)
        let names = (0..<count).map { "fixture-\($0)" } + ["ignored", "busy", "com.apple.example", "Google", "tiny"]
        let bytes = Data(repeating: 0x35, count: 288 * 1024)
        for name in names {
            let sub = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            try (name == "tiny" ? Data("keep".utf8) : bytes).write(to: sub.appendingPathComponent("sample.bin"))
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"),
                                                   withDestinationURL: root.appendingPathComponent("ignored"))
        return root
    }

    static func measureCaches(_ root: URL, control: FileOperationCancellation = .init()) -> JunkScanReport {
        let running = JunkCleanupScanner.RunningAppSnapshot(bundleIDs: [], lowerNames: ["busy"],
                                                            displayNameByToken: ["busy": "Busy"])
        return JunkCleanupScanner.scanSync(cacheDirectory: root, oldFileDays: 30,
            ignoredPaths: [root.appendingPathComponent("ignored").path], runningApps: running,
            control: control, progress: { _, _ in }, progressFraction: nil)
    }

    @discardableResult
    static func record(_ text: String, serial: Int, db: ClipboardDatabase) throws -> String {
        let value = ClipboardDatabase.CapturePayload(uniqueHash: "generated-\(serial)", kind: .text,
            pasteboardTypeRaw: NSPasteboard.PasteboardType.string.rawValue, rawData: Data(text.utf8),
            inlineText: text, previewText: String(text.prefix(100)), lineCount: 1,
            sourceAppName: "Fixture \(serial % 3)", sourceBundleID: "invalid.qa.\(serial % 3)",
            sourceAppPath: "", fileExtension: nil)
        return try XCTUnwrap(db.insertCapture(value)).eventID
    }

    static func observations(count: Int, now: Date) -> [PresenceDiscoveredDevice] {
        (0..<count).map { index -> PresenceDiscoveredDevice in
            let duplicate = index == 1 || index == count-1
            let name = duplicate ? "Desk phone" : "Device \(index)"
            return PresenceDiscoveredDevice(peripheralUUID: "test-\(index)", name: name,
                bluetoothAddress: nil, rssi: -40 - (index % 55), isAppleDevice: false, lastSeen: now,
                isTrusted: index == 0, nameSource: index % 5 == 4 && !duplicate ? .anonymous : .advertisement)
        }
    }
}

final class WorkflowCoverageTests: XCTestCase {
    func testCacheScanMeasuredSeparatelyFromSpaceAndNeverMutatesEntries() throws {
        let parent = try WorkflowFixtures.root()
        defer { try? FileManager.default.removeItem(at: parent) }
        let caches = try WorkflowFixtures.caches(in: parent, count: 8)
        let before = try FileManager.default.contentsOfDirectory(atPath: caches.path).sorted()
        let report = WorkflowFixtures.measureCaches(caches)
        let items = report.categories.flatMap(\.items)
        XCTAssertEqual(Set(items.map(\.name)), Set((0..<8).map { "fixture-\($0)" }))
        XCTAssertEqual(items.count, 8)
        XCTAssertTrue(items.allSatisfy { $0.fileCount == 1 && $0.bytes >= 256 * 1024 && $0.category == .appCaches })
        XCTAssertEqual(report.skippedRunningApps, ["Busy"])
        XCTAssertTrue(report.localSnapshots.isEmpty)
        XCTAssertEqual(report.recommendedBytes, report.totalBytes)
        let space = DirectorySpaceScanner.scan(caches, downloads: nil)
        XCTAssertEqual(space.state, .complete)
        XCTAssertEqual(space.files, 13)
        XCTAssertGreaterThan(space.bytes, report.totalBytes)
        let cancelled = FileOperationCancellation()
        cancelled.cancel()
        XCTAssertEqual(WorkflowFixtures.measureCaches(caches, control: cancelled).totalItems, 0)
        XCTAssertEqual(DirectorySpaceScanner.scan(caches, control: cancelled, downloads: nil).state, .partial)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: caches.path).sorted(), before)
        for name in before {
            let url = caches.appendingPathComponent(name).appendingPathComponent("sample.bin")
            let contents = try Data(contentsOf: url)
            XCTAssertEqual(contents, name == "tiny" ? Data("keep".utf8) : Data(repeating: 0x35, count: 288 * 1024))
        }
    }

    func testClipboardSearchTreatsSQLWildcardsAsTextAndPaginates() throws {
        let root = try WorkflowFixtures.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = ClipboardDatabase(storageDirectory: root)
        let percent = try WorkflowFixtures.record("进度 80% · 字符串!", serial: 0, db: db)
        let underscore = try WorkflowFixtures.record("report_2026", serial: 1, db: db)
        let path = try WorkflowFixtures.record("disk\\local O'Reilly", serial: 2, db: db)
        for i in 0..<105 { try WorkflowFixtures.record("REPort \(i) 测试记录", serial: 10 + i, db: db) }
        for (query, expected) in [("%",percent), ("!",percent), ("_",underscore), ("\\",path), ("O'Reilly",path), ("进度",percent)] {
            XCTAssertEqual(db.countItems(search: query), 1, query)
            XCTAssertEqual(db.fetchItems(search: query).map(\.eventID), [expected], query)
        }
        XCTAssertEqual(db.countItems(search: "  report  "), 106)
        XCTAssertEqual(db.countItems(search: "测试记录"), 105)
        XCTAssertEqual(db.countItems(search: "Fixture 2"), 36)
        XCTAssertTrue(db.togglePin(eventID: underscore))
        XCTAssertEqual(db.fetchItems(pinnedOnly: true, search: "Report").map(\.eventID), [underscore])
        XCTAssertTrue(db.updateCustomTitle(eventID: path, title: "季度计划"))
        XCTAssertEqual(db.fetchItems(search: "季度计划").map(\.eventID), [path])
        let first = db.fetchItems(limit: 80, search: "report")
        let next = db.fetchItems(limit: 80, offset: first.count, search: "report")
        XCTAssertEqual(first.count, 80)
        XCTAssertEqual(next.count, 26)
        XCTAssertEqual(Set((first + next).map(\.eventID)).count, 106)
    }

    func testSearchCalculatorSignPrecedenceConversionsAndBadInput() {
        let examples = [
            ("2+3*4","14"),("（9-3）×4÷2","12"),("-2^2","-4"),("(-2)^2","4"),
            ("2^3^2","512"),("2^-2 * 8","2"),("sqrt(81)+abs(-3)","12"),("17%5","2"),
            ("0xFF","255"),("0b11010","26"),("2GB in MB","2048"),("1.5h in min","90"),
            ("32F to C","0"),("3km in m","3000"),("1,024 + 1","1025")
        ]
        for (input, expected) in examples { XCTAssertEqual(InlineCalculator.evaluate(input)?.copyValue, expected, input) }
        for input in ["1/0","sqrt(-1)","1+","2%0","10^600","1kg in s","2026-","3+2 notes",
                      "notes.txt","-5","",String(repeating: "1+",count: 80)] {
            XCTAssertNil(InlineCalculator.evaluate(input), input)
        }
    }

    func testBluetoothSearchIdentityAndSignalReplayAcrossNoiseLossAndReentry() throws {
        let observations = WorkflowFixtures.observations(count: 256, now: Date(timeIntervalSince1970: 0))
        let choices = PresenceDiscoveredDevice.namedCandidates(from: observations)
        XCTAssertEqual(choices.count, 24)
        XCTAssertTrue(choices.allSatisfy(\.isNamed))
        XCTAssertTrue(try XCTUnwrap(choices.first).isTrusted)
        XCTAssertFalse(try XCTUnwrap(choices.first).canBind)
        let duplicate = choices.filter { $0.name == "Desk phone" }
        XCTAssertEqual(duplicate.count, 2)
        XCTAssertTrue(duplicate.allSatisfy { $0.isNameAmbiguous && !$0.canBind })
        XCTAssertEqual(choices.map(\.id), PresenceDiscoveredDevice.namedCandidates(from: observations.reversed()).map(\.id))
        let estimator = ProximityEstimator()
        let phone = PresenceTrustedDevice(name: "Phone", peripheralUUID: UUID().uuidString)
        let watch = PresenceTrustedDevice(name: "Watch", peripheralUUID: UUID().uuidString)
        var config = PresenceConfig(nearThresholdDBm: -60, awayThresholdDBm: -62)
        XCTAssertEqual(config.effectiveAwayThresholdDBm, -66)
        let devices = [phone, watch]
        func ingest(_ d: PresenceTrustedDevice, _ value: Int, _ time: Double) {
            estimator.ingest(deviceID: d.id, rawRSSI: value, timestamp: time, config: config)
        }
        for i in 0..<60 {
            let t = Double(i) * 0.5
            ingest(phone, [-58,-60,-56][i % 3], t)
            ingest(watch, -55, t)
        }
        let stable = estimator.evaluate(trustedDevices: devices, now: 29.5, config: config)
        XCTAssertEqual(stable.overall, .near)
        for value in [127,0,-111] { ingest(phone,value,30) }
        ingest(phone,-95,5)
        ingest(phone,-95,.nan)
        let ignored = estimator.evaluate(trustedDevices: devices, now: 30, config: config)
        XCTAssertEqual(ignored.telemetry[0].validPacketCount, 60)
        XCTAssertEqual(ignored.telemetry[0].smoothedRSSI, stable.telemetry[0].smoothedRSSI)
        for i in 60..<100 {
            ingest(phone, [-61,-63,-65][i % 3], Double(i)*0.5)
            ingest(watch, -55, Double(i)*0.5)
        }
        XCTAssertEqual(estimator.evaluate(trustedDevices: devices, now: 49.5, config: config).telemetry[0].state, .near)
        for i in 100..<160 {
            ingest(phone, -92, Double(i)*0.5)
            ingest(watch, -55, Double(i)*0.5)
        }
        let mixed = estimator.evaluate(trustedDevices: devices, now: 79.5, config: config)
        XCTAssertEqual(mixed.overall, .near)
        XCTAssertEqual(mixed.telemetry[0].evidence, .weakConfirmed)
        XCTAssertEqual(mixed.telemetry[1].state, .near)
        config.matchMode = .allTrustedNear
        XCTAssertEqual(estimator.evaluate(trustedDevices: devices, now: 79.5, config: config).overall, .away)
        let silent = estimator.evaluate(trustedDevices: [watch], now: 99, config: config)
        XCTAssertEqual(silent.overall, .unknown)
        XCTAssertEqual(silent.telemetry.first?.evidence, .signalGap)
        for i in 200...209 { ingest(watch, -54, Double(i)*0.5) }
        XCTAssertEqual(estimator.evaluate(trustedDevices: [watch], now: 104.5, config: config).overall, .near)
        estimator.pruneTracks(keeping: [watch.id])
        XCTAssertNil(estimator.evaluate(trustedDevices: devices, now: 105, config: config).telemetry[0].rawRSSI)
    }
}

#if DEBUG
extension WorkflowCoverageTests {
    @MainActor
    private func waitForDisplay(timeout: TimeInterval = 3, _ ready: () -> Bool) -> Bool {
        let deadline = CACurrentMediaTime() + timeout
        while !ready() && CACurrentMediaTime() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.012)) }
        }
        return ready()
    }

    @MainActor
    func testSearchSelectionScrollsIntoViewAndLocatesTheSameFile() throws {
        _ = NSApplication.shared
        let root = try WorkflowFixtures.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("项目", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        for i in 0..<280 {
            try Data("sample \(i)".utf8).write(to: nested.appendingPathComponent(String(format:"月报-%03d.txt", i)))
        }
        try Data().write(to: nested.appendingPathComponent("月报-280.jpg"))
        let found = DirectoryNameSearch.scan(in: root, keyword: "月报", types: [.plainText],
                                              limit: 500, control: FileOperationCancellation())
        XCTAssertEqual(found.matches.count, 280)
        XCTAssertEqual(found.unreadable, 0)
        XCTAssertFalse(found.hasMore)
        let limited = DirectoryNameSearch.scan(in: root, keyword: "月报", types: [], limit: 31, control: .init())
        XCTAssertEqual(limited.matches.count, 31)
        XCTAssertTrue(limited.hasMore)
        let entries = try found.matches.sorted { $0.path < $1.path }.map { try XCTUnwrap(FileItem(url: $0)) }
        let last = try XCTUnwrap(entries.last)
        let spotlight = SpotlightSearchPanel()
        spotlight.ignoresMouseEvents = true
        spotlight.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        defer { spotlight.orderOut(nil); spotlight.close() }
        spotlight.installSyntheticSearchResultsForBenchmark(entries)
        spotlight.contentView?.layoutSubtreeIfNeeded()
        for index in [150, 6, 245, 123, 0, 215, 72, 185] {
            let previous = spotlight.mountedSearchRowsForBenchmark
            spotlight.selectSyntheticResultForBenchmark(at: index)
            XCTAssertTrue(waitForDisplay { spotlight.visibleSelectedFileForBenchmark == entries[index].url })
            let current = spotlight.mountedSearchRowsForBenchmark
            XCTAssertGreaterThan(current.intersection(previous).count, 4)
            XCTAssertLessThan(current.count, 40)
        }
        spotlight.selectSyntheticResultForBenchmark(at: entries.count - 1)
        XCTAssertTrue(waitForDisplay { spotlight.visibleSelectedFileForBenchmark == last.url })
        XCTAssertLessThan(spotlight.mountedSearchResultCountForBenchmark, 40)
        let panel = NSPanel(contentRect: CGRect(x: -10000, y: -10000, width: 800, height: 460),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentViewController = pane
        panel.setContentSize(NSSize(width: 800, height: 460))
        panel.orderFrontRegardless()
        defer {
            pane.setUpdatesPaused(true)
            panel.contentViewController = nil
            panel.orderOut(nil)
            panel.close()
        }
        pane.setBrowsingMode(.list, persist: false)
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        func selected(_ url: URL) -> Bool {
            // Directory enumeration can return /private/var for a /var root.
            pane.selectedFileItems().map { $0.url.resolvingSymlinksInPath().path } == [url.resolvingSymlinksInPath().path]
        }
        pane.navigate(to: nested, selecting: [last.url])
        XCTAssertTrue(waitForDisplay { selected(last.url) })
        XCTAssertTrue(NSLocationInRange(list.selectedRow, list.rows(in: list.visibleRect)))
        // Locate a row at the opposite end, regardless of the user's sort order.
        let distantRow = list.selectedRow > list.numberOfRows / 2 ? 1 : list.numberOfRows - 2
        let distant = try XCTUnwrap(list.item(atRow: distantRow) as? FileNode).item.url
        XCTAssertFalse(NSLocationInRange(distantRow, list.rows(in: list.visibleRect)))
        // A stale navigation response must never overwrite the last destination.
        pane.navigate(to: root)
        pane.navigate(to: nested, selecting: [distant])
        XCTAssertTrue(waitForDisplay { selected(distant) })
        XCTAssertTrue(NSLocationInRange(list.selectedRow, list.rows(in: list.visibleRect)))
        let volume = try XCTUnwrap(VolumeCapacityInfo.read(for: root))
        XCTAssertGreaterThan(volume.totalBytes, 0)
        XCTAssertGreaterThanOrEqual(volume.availableBytes, 0)
        XCTAssertTrue((0...1).contains(volume.usedFraction))
    }

    @MainActor
    func testLiveClipboardLatestSearchWinsAndKeyboardRevealsTheSelectedCard() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1" else {
            throw XCTSkip("Opt-in synthetic native drawer")
        }
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderXClipboardExpandedFixture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = ClipboardDatabase(storageDirectory: root)
        for index in 0..<420 {
            try WorkflowFixtures.record("sample_\(index % 3) · 测试 \(index)", serial: index, db: db)
        }
        let drawer = ClipboardDrawerController.makePerformanceFixture(database: db)
        defer { drawer.performanceDispose() }
        drawer.show()
        XCTAssertTrue(waitForDisplay {
            let state = drawer.performanceState
            return state.windowVisible && !state.loading && !state.transitionActive && state.loaded == 80
        })
        for input in ["sample", "sample_1", "absent", "%", "sample_2"] { drawer.performanceSearch(input) }
        XCTAssertTrue(waitForDisplay {
            let state = drawer.performanceState
            return state.query == "sample_2" && state.total == 140 && state.loaded == 80 && !state.loading
        })
        let expected = db.fetchItems(limit: 140, search: "sample_2")
        for _ in 0..<20 { drawer.performanceKey(124, chars: "\u{F703}") }
        let target = try XCTUnwrap(drawer.performanceState.selectedIndex)
        XCTAssertGreaterThan(target, 10)
        let targetID = try XCTUnwrap(expected.indices.contains(target) ? expected[target].eventID : nil)
        XCTAssertTrue(waitForDisplay { drawer.visibleSelectedEventForBenchmark == targetID })
        XCTAssertGreaterThan(drawer.performanceState.scrollX, 0)
        for _ in 0..<20 { _ = drawer.performanceWheel(-125) }
        drawer.performanceScrollToEnd()
        XCTAssertTrue(waitForDisplay { drawer.performanceState.loaded == 140 })
        XCTAssertEqual(drawer.performanceState.selectedIndex, target)
        drawer.performanceSearch("nothing-matches-here")
        XCTAssertTrue(waitForDisplay { drawer.performanceState.total == 0 && !drawer.performanceState.loading })
        XCTAssertNil(drawer.visibleSelectedEventForBenchmark)
        drawer.performanceKey(53)
        XCTAssertTrue(waitForDisplay { drawer.performanceState.total == 420 && drawer.performanceState.query.isEmpty })
        XCTAssertLessThan(drawer.performanceState.liveCells, 50)
    }
}
#endif

#if DEBUG
import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Add these to the existing browser, file writer, Dock, pet and status panel
/// in the SAME process. Keep the two heavy scans on the production scheduler.
@MainActor
final class ConcurrentWorkflowLoad {
    private let directory: URL
    private let fixture: URL
    private let caches: URL
    private let drawer: ClipboardDrawerController
    private let spotlight = SpotlightSearchPanel()
    private let map = SpaceTreemapView(frame: CGRect(x: 0, y: 0, width: 410, height: 250))
    private let mapPanel: NSPanel
    private let estimator = DeviceSignalFilter()
    private let devices = ["Watch","Phone"].map { PresenceTrustedDevice(name: $0, peripheralUUID: UUID().uuidString) }
    private let observations = WorkflowFixtures.observations(count: 96, now: Date(timeIntervalSince1970: 0))
    private var stateMachine = AwayLockStateMachine()
    private var pendingScans = 0
    private var stopped = false
    private var searchFiles: [FileItem] = []
    private var clipboardRequest: (token: String, issued: Double)?
    private var lastScan = -1, lastSelection = -1, lastRadio = -1, lastSearch = -1, lastWheel = -1
    private var keys = 0, wheel = 0, located = 0, selectionChecks = 0, calculations = 0, discoveries = 0
    private var nearChecks = 0, weakChecks = 0, gapChecks = 0, packets = 0
    private var peakCards = 0, peakMap = 0, peakRows = 0
    private var maxScroll: CGFloat = 0
    private var cacheMS: [Double] = [], spaceMS: [Double] = [], nameMS: [Double] = [], clipboardMS: [Double] = []
    private var issues = Set<String>()

    init(directory: URL, screen: NSScreen) throws {
        self.directory = directory
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderXClipboardExpandedFixture-\(UUID())", isDirectory: true)
        fixture = base
        do {
            caches = try WorkflowFixtures.caches(in: base, count: 24)
            let db = ClipboardDatabase(storageDirectory: base.appendingPathComponent("history", isDirectory: true))
            for i in 0..<1200 {
                try WorkflowFixtures.record("token_\(i % 5) · 剪贴板示例 \(i)", serial: i, db: db)
            }
            drawer = ClipboardDrawerController.makePerformanceFixture(database: db)
        } catch {
            try? FileManager.default.removeItem(at: base)
            throw error
        }
        let frame = screen.visibleFrame
        mapPanel = NSPanel(contentRect: CGRect(x: frame.midX - 205, y: frame.midY, width: 410, height: 250),
                           styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        mapPanel.isReleasedWhenClosed = false
        mapPanel.ignoresMouseEvents = true
        mapPanel.contentView = map
        mapPanel.orderFrontRegardless()
        spotlight.ignoresMouseEvents = true
        spotlight.setFrameOrigin(NSPoint(x: frame.midX - 390, y: frame.maxY - 85))
        spotlight.orderFrontRegardless()
        drawer.show()
    }

    /// Start together, allow the I/O coordinator to serialize bulk scans and
    /// keep only one batch in flight. No backlog accumulates on a slow disk.
    private func scan(_ sequence: Int) {
        guard pendingScans == 0 else { return }
        let started = CACurrentMediaTime()
        pendingScans = 3
        DispatchQueue.global(qos: .utility).async { [weak self, caches] in
            let control = FileOperationCancellation()
            let report = HeavyScanCoordinator.shared.run(name: "QA caches", control: control) {
                WorkflowFixtures.measureCaches(caches, control: control)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { self.pendingScans -= 1 }
                self.cacheMS.append((CACurrentMediaTime() - started) * 1000)
                if report?.totalItems != 24 || report?.skippedRunningApps != ["Busy"] { self.issues.insert("cache filter") }
            }
        }
        DirectorySpaceScanner.start(in: directory, control: .init(), progress: { _ in }) { [weak self] report in
            guard let self else { return }
            defer { self.pendingScans -= 1 }
            self.spaceMS.append((CACurrentMediaTime() - started) * 1000)
            // The separate event writer creates the only additional file.
            if report.state != .complete || !(2400...2401).contains(report.files) || report.bytes <= 0 {
                self.issues.insert("directory totals")
            }
            let entries = Array(report.directFiles.prefix(64))
            self.map.update(entries: entries, selectedURLs: [])
            if let choice = entries.first { self.map.updateSelection([choice.url]) }
            self.peakMap = max(self.peakMap, self.map.renderedTileCount)
        }
        let token = String(format: "file-%02d", sequence % 24)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, directory] in
            let result = DirectoryNameSearch.scan(in: directory, keyword: token, types: [.plainText],
                                                  limit: 120, control: .init())
            let entries = result.matches.compactMap { FileItem(url: $0) }.sorted { $0.name < $1.name }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { self.pendingScans -= 1 }
                self.nameMS.append((CACurrentMediaTime() - started) * 1000)
                if entries.count != 100 || !entries.allSatisfy({ $0.name.hasPrefix(token) }) { self.issues.insert("filename lookup") }
                self.searchFiles = entries
                self.spotlight.installSyntheticSearchResultsForBenchmark(entries)
                self.spotlight.contentView?.layoutSubtreeIfNeeded()
            }
        }
    }

    private func observeSignals(_ step: Int) {
        // Replay independent half-second buckets at 20 Hz. The watch remains
        // near, while the phone leaves, goes silent, then returns.
        let now = Double(step) * 0.5
        let phase = step % 110
        let config = PresenceConfig()
        estimator.ingest(deviceID: devices[0].id, rawRSSI: -49 - step % 5, timestamp: now, config: config)
        packets += 1
        if phase < 50 || phase >= 92 {
            estimator.ingest(deviceID: devices[1].id, rawRSSI: (16..<50).contains(phase) ? -92 : -53,
                             timestamp: now, config: config)
            packets += 1
        }
        let reading = estimator.evaluate(trustedDevices: devices, now: now, config: config)
        let output = stateMachine.tick(AwayLockTickInput(
            now: now, enabled: true, systemAsleep: false, displayAsleep: false,
            osScreenLocked: false, scanHealthy: true, physicalHIDIdle: 0,
            config: config, telemetry: reading.telemetry,
            lastNearConfirmedAt: estimator.lastNearConfirmedTimestamps()
        ))
        if output.effects.contains(where: { if case .lockScreen = $0 { return true }; return false }) || reading.overall == .away {
            issues.insert("false departure")
        }
        if reading.overall == .near { nearChecks += 1 }
        if reading.telemetry.last?.evidence == .weakConfirmed { weakChecks += 1 }
        if reading.telemetry.last?.evidence == .lossConfirmed || reading.telemetry.last?.evidence == .deadband { gapChecks += 1 }
        if step % 5 == 0 {
            let choices = PresenceDiscoveredDevice.namedCandidates(from: observations)
            if choices.count != 24 || choices.first?.isTrusted != true || choices.contains(where: { !$0.isNamed }) {
                issues.insert("discovery")
            }
            discoveries += 1
        }
    }

    func tick(elapsed: Double, outline: NSOutlineView) {
        let second = Int(elapsed)
        if second != lastScan { lastScan = second; scan(second) }
        let radio = Int(elapsed * 20)
        if radio != lastRadio { lastRadio = radio; observeSignals(radio) }
        let selection = Int(elapsed * 5)
        if selection != lastSelection {
            lastSelection = selection
            if !searchFiles.isEmpty {
                let i = (selection * 29) % searchFiles.count
                spotlight.selectSyntheticResultForBenchmark(at: i)
                if spotlight.visibleSelectedFileForBenchmark == searchFiles[i].url { located += 1 }
                else { issues.insert("search selection") }
                peakRows = max(peakRows, spotlight.mountedSearchResultCountForBenchmark)
            }
            let visible = outline.rows(in: outline.visibleRect)
            if visible.length > 2 {
                let index = visible.location + visible.length / 2
                let expected = (outline.item(atRow: index) as? FileNode)?.item.url
                outline.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                let selected = (outline.item(atRow: outline.selectedRow) as? FileNode)?.item.url
                if expected == nil || selected != expected { issues.insert("outline location") }
                selectionChecks += 1
            }
            if InlineCalculator.evaluate("(\(selection)+4)*3")?.copyValue != String((selection+4)*3) {
                issues.insert("math")
            }
            calculations += 1
        }
        let state = drawer.performanceState
        peakCards = max(peakCards, state.liveCells)
        maxScroll = max(maxScroll, state.scrollX)
        if let request = clipboardRequest, !state.loading && state.query == request.token && state.total == 240 {
            clipboardMS.append((CACurrentMediaTime() - request.issued) * 1000)
            clipboardRequest = nil
        }
        if let request = clipboardRequest, CACurrentMediaTime() - request.issued > 2 {
            issues.insert("clipboard search did not settle")
        }
        let searchIndex = Int(elapsed / 1.25)
        if searchIndex != lastSearch, clipboardRequest == nil {
            lastSearch = searchIndex
            let token = "token_\(searchIndex % 5)"
            clipboardRequest = (token, CACurrentMediaTime())
            drawer.performanceSearch("superseded")
            drawer.performanceSearch(token)
        }
        let wheelStep = Int(elapsed * 16)
        if wheelStep != lastWheel, clipboardRequest == nil, state.loaded > 0 {
            lastWheel = wheelStep
            if wheelStep % 4 == 0 {
                drawer.performanceKey(124, chars: "\u{F703}", repeated: false)
                keys += 1
            } else if drawer.performanceWheel(wheelStep % 12 < 8 ? -125 : 60) { wheel += 1 }
        }
    }

    private func waitForScans() {
        let until = CACurrentMediaTime() + 10
        while pendingScans != 0 && CACurrentMediaTime() < until {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
    }

    func finish(desktopChanges: Int) {
        waitForScans()
        XCTAssertEqual(pendingScans, 0)
        XCTAssertTrue(issues.isEmpty, issues.sorted().joined(separator: ", "))
        for series in [cacheMS, spaceMS, nameMS, clipboardMS] { XCTAssertGreaterThan(series.count, 1) }
        for value in [located, calculations, discoveries, nearChecks, weakChecks, gapChecks, selectionChecks,
                      keys, wheel, peakMap, peakRows, peakCards] { XCTAssertGreaterThan(value, 0) }
        XCTAssertLessThanOrEqual(peakMap, 48)
        XCTAssertLessThan(peakCards, 50)
        XCTAssertLessThan(peakRows, 40)
        XCTAssertGreaterThan(maxScroll, 0)
        for (name, series) in [("cache", cacheMS), ("disk", spaceMS), ("filenames", nameMS), ("clipboard", clipboardMS)] {
            guard !series.isEmpty else { continue }
            let sorted = series.sorted()
            let p95 = sorted[Int(ceil(0.95 * Double(sorted.count))) - 1]
            print(String(format:"COMPOSITE_TASK %@ n=%d P95 %.2fms max %.2fms",name,series.count,p95,sorted.last ?? 0))
        }
        print("COMPOSITE_WORKFLOWS desktops=\(desktopChanges) fileSelections=\(selectionChecks) searchLocations=\(located) clipboardKeys=\(keys) wheel=\(wheel) calculations=\(calculations) BLElists=\(discoveries) packets=\(packets) near=\(nearChecks) weak=\(weakChecks) gaps=\(gapChecks) errors=\(issues.count)")
        print("COMPOSITE_LIMITS cards=\(peakCards) searchRows=\(peakRows) treemap=\(peakMap)")
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        waitForScans()
        drawer.performanceDispose()
        spotlight.orderOut(nil)
        spotlight.close()
        mapPanel.orderOut(nil)
        mapPanel.contentView = nil
        mapPanel.close()
        try? FileManager.default.removeItem(at: fixture)
    }
}
#endif

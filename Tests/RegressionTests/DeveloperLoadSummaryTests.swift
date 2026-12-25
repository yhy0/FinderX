import AppKit
import XCTest
@testable import FinderX

final class DeveloperLoadSummaryTests: XCTestCase {
    private func process(_ pid: Int32, _ path: String, cpu: Double = 10, memory: Int64 = 100, name: String = "") -> SystemProcessUsage {
        SystemProcessUsage(pid: pid, name: name, executablePath: path, cpuPercent: cpu, memoryBytes: memory)
    }

    func testObservedGroupUsesExecutableNotAppDisplayNameAndLeavesAmbiguousNamesUnclassified() {
        let p: [(String, DeveloperLoadSummary.Group)] = [
            ("/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/mds", .spotlight),
            ("mdworker_shared", .spotlight),
            ("com.apple.quicklook.ThumbnailsAgent", .quickLook),
            ("WindowServer", .windowServer),
            ("fileproviderd", .sync),
            ("backupd-helper", .backup),
            ("fseventsd", .fileEvents),
            ("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend", .compilers),
            ("SourceKitService", .compilers),
            ("/usr/local/bin/codex", .agents),
            ("com.docker.backend", .virtualization), ("OrbStack", .virtualization), ("colima", .virtualization),
            ("go", .compilers), ("gopls", .compilers), ("javac", .compilers), ("uv", .compilers),
            ("node", .unclassified), ("python3", .unclassified), ("Electron", .unclassified),
            ("/tmp/mds-wrapper", .unclassified), ("spotlight-helper-not-apple", .unclassified)
        ]
        for (path, expected) in p {
            XCTAssertEqual(DeveloperLoadSummary.Group.classify(process(100, path, name: "Codex")), expected, path)
        }
    }

    func testUnionDoesNotDoubleCountAndIncludesTopMemoryOutsideFullList() {
        let swift = process(1, "swift-frontend", cpu: 250, memory: 500)
        let spotlight = process(2, "mds", cpu: 0, memory: 1000)
        let unknown = process(3, "node")
        let summary = DeveloperLoadSummary(full: [swift, unknown], topCPU: [swift], topMemory: [spotlight, swift], totalCount: 900)
        XCTAssertEqual(summary.observedCount, 3)
        XCTAssertEqual(summary.totalCount, 900)
        XCTAssertEqual(summary.rows[DeveloperLoadSummary.Group.compilers.rawValue].cpuPercent, 250)
        XCTAssertEqual(summary.rows[DeveloperLoadSummary.Group.compilers.rawValue].rssBytes, 500)
        XCTAssertEqual(summary.rows[DeveloperLoadSummary.Group.spotlight.rawValue].count, 1)
        XCTAssertEqual(summary.rows[DeveloperLoadSummary.Group.unclassified.rawValue].count, 1)
        XCTAssertEqual(summary.rows[DeveloperLoadSummary.Group.quickLook.rawValue].count, 0)
    }

    func testEmptyAndInvalidSampleDoesNotImplyAllProcessesObserved() {
        let summary = DeveloperLoadSummary(full: [], topCPU: [], topMemory: [], totalCount: 15)
        XCTAssertEqual(summary.observedCount, 0)
        XCTAssertEqual(summary.totalCount, 15)
        XCTAssertTrue(summary.rows.allSatisfy { $0.count == 0 })
        let p = process(4, "mds", cpu: .nan, memory: -1)
        let malformed = DeveloperLoadSummary(full: [p], topCPU: [], topMemory: [], totalCount: 0)
        XCTAssertEqual(malformed.rows[0].rssBytes, 0)
        XCTAssertEqual(malformed.rows[0].cpuPercent, 0)
        XCTAssertEqual(malformed.totalCount, 1)
    }
    @MainActor
    func testNativeLoadViewFiltersAndClearsWithoutSampling() {
        let view = DeveloperLoadSummaryView(frame: NSRect(x: 0, y: 0, width: 620, height: 360))
        let summary = DeveloperLoadSummary(full: [process(1, "mds", cpu: 86), process(2, "swift-frontend", cpu: 210)],
                                           topCPU: [], topMemory: [], totalCount: 50)
        view.setSummary(summary)
        view.layoutSubtreeIfNeeded()
        let table = NSTableView()
        XCTAssertEqual(view.numberOfRows(in: table), DeveloperLoadSummary.Group.allCases.count)
        view.applySearchFilter("Spotlight")
        XCTAssertEqual(view.numberOfRows(in: table), 1)
        view.setSummary(nil)
        XCTAssertEqual(view.numberOfRows(in: table), 0)
    }

    @MainActor
    func testNativeHeaderSortingAndSnapshotRefresh() throws {
        let view = DeveloperLoadSummaryView(frame: NSRect(x: 0, y: 0, width: 620, height: 360))
        let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        let column: (String) throws -> NSTableColumn = { key in
            try XCTUnwrap(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(key)))
        }
        let groupColumn = try column("group")
        let cpuColumn = try column("cpu")
        let countColumn = try column("count")
        let rssColumn = try column("rss")
        let labels: () -> [String] = {
            (0..<view.numberOfRows(in: table)).compactMap {
                (view.tableView(table, viewFor: groupColumn, row: $0) as? NSTextField)?.stringValue
            }
        }
        let spotlight = DeveloperLoadSummary.Group.spotlight.title
        let compilers = DeveloperLoadSummary.Group.compilers.title
        let agents = DeveloperLoadSummary.Group.agents.title
        view.setSummary(DeveloperLoadSummary(full: [
            process(1, "mds", cpu: 0, memory: 1000),
            process(2, "mdworker", cpu: 0, memory: 1000),
            process(3, "swift-frontend", cpu: 90, memory: 100),
            process(4, "codex", cpu: 30, memory: 500)
        ], topCPU: [], topMemory: [], totalCount: 100))
        XCTAssertEqual(Array(labels().prefix(3)), [compilers, agents, spotlight])
        XCTAssertTrue(cpuColumn.title.hasSuffix("↓"))

        view.tableView(table, didClick: cpuColumn)
        XCTAssertEqual(Array(labels().prefix(3)), [spotlight, agents, compilers])
        XCTAssertTrue(cpuColumn.title.hasSuffix("↑"))

        view.tableView(table, didClick: countColumn)
        XCTAssertEqual(Array(labels().prefix(3)), [spotlight, compilers, agents])
        XCTAssertTrue(countColumn.title.hasSuffix("↓"))
        XCTAssertFalse(cpuColumn.title.hasSuffix("↑"))
        view.tableView(table, didClick: countColumn)
        XCTAssertEqual(Array(labels().prefix(3)), [compilers, agents, spotlight])

        view.tableView(table, didClick: rssColumn)
        XCTAssertEqual(Array(labels().prefix(3)), [spotlight, agents, compilers])
        view.tableView(table, didClick: rssColumn)
        XCTAssertEqual(Array(labels().prefix(3)), [compilers, agents, spotlight])
        XCTAssertTrue(rssColumn.title.hasSuffix("↑"))

        view.setSummary(DeveloperLoadSummary(full: [
            process(1, "mds", cpu: 0, memory: 100),
            process(3, "swift-frontend", cpu: 90, memory: 400),
            process(4, "codex", cpu: 30, memory: 200)
        ], topCPU: [], topMemory: [], totalCount: 100))
        XCTAssertEqual(Array(labels().prefix(3)), [spotlight, agents, compilers])
        XCTAssertTrue(rssColumn.title.hasSuffix("↑"))
        view.applySearchFilter("Spotlight")
        XCTAssertEqual(labels(), [spotlight])
        view.applySearchFilter("")
        XCTAssertEqual(Array(labels().prefix(3)), [spotlight, agents, compilers])

        view.tableView(table, didClick: groupColumn)
        let alphabetical = DeveloperLoadSummary.Group.allCases.map(\.title).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        XCTAssertEqual(labels(), alphabetical)
        XCTAssertTrue(groupColumn.title.hasSuffix("↑"))
        view.tableView(table, didClick: groupColumn)
        XCTAssertEqual(labels(), Array(alphabetical.reversed()))
        XCTAssertTrue(groupColumn.title.hasSuffix("↓"))
    }

    @MainActor
    func testNativeViewUsesFullHeightAndKeepsSampleExplanationInHeaderToolTips() throws {
        let view = DeveloperLoadSummaryView(frame: NSRect(x: 0, y: 0, width: 620, height: 360))
        let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        view.setSummary(DeveloperLoadSummary(full: [process(1, "mds")], topCPU: [], topMemory: [], totalCount: 100))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.subviews.count, 1)
        XCTAssertEqual(scroll.frame, view.bounds)
        XCTAssertEqual(table.rowHeight, max(26, AppSettings.shared.listRowHeight + 2))
        XCTAssertTrue(table.allowsColumnResizing)
        for column in table.tableColumns {
            XCTAssertTrue(column.resizingMask.contains(.userResizingMask))
            XCTAssertFalse(column.headerToolTip?.isEmpty ?? true)
        }
        let groupColumn = try XCTUnwrap(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("group")))
        XCTAssertTrue(groupColumn.headerToolTip?.contains("1/100") ?? false)
        view.setSummary(nil)
        XCTAssertFalse(groupColumn.headerToolTip?.contains("1/100") ?? true)
        XCTAssertEqual(table.numberOfRows, 0)
    }

}

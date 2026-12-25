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

}

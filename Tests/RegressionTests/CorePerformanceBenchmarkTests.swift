import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Replacement for the legacy standalone swiftc runner, now built against the actual
/// FinderX target so new dependencies cannot silently break the benchmark. All file
/// operations use a unique temporary directory; no real user paths or settings.
final class CorePerformanceBenchmarkTests: XCTestCase {
    @MainActor
    func testCoreFileManagementBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_CORE_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in synthetic core performance benchmark")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderX-CorePerf-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let initial = try XCTUnwrap(MotionLabResourceSample.read())
        var peak = initial.footprintMiB
        func record(_ label: String, _ ms: Double, target: Double? = nil) {
            if let sample = MotionLabResourceSample.read() { peak = max(peak, sample.footprintMiB) }
            let goal = target.map { String(format: " (goal < %.2f ms; %@)", $0, ms < $0 ? "met" : "investigate") } ?? ""
            print(String(format: "FinderX core benchmark %@ %.3f ms%@", label, ms, goal))
            // Performance goals are reported, not brittle correctness assertions on
            // arbitrary hardware. Automation can explicitly request strict checks.
            if ProcessInfo.processInfo.environment["FINDERX_BENCH_STRICT"] == "1", let target {
                XCTAssertLessThan(ms, target, label)
            }
        }
        func timed<T>(_ label: String, target: Double? = nil, _ action: () throws -> T) rethrows -> T {
            let started = CACurrentMediaTime(); let result = try action()
            record(label, (CACurrentMediaTime() - started) * 1000, target: target)
            return result
        }
        let data = Data("Finder X synthetic benchmark contents\n".utf8)
        let numberOfFiles = 2000, numberOfFolders = 50
        try timed("generate synthetic files") {
            for index in 0..<numberOfFolders {
                let dir = root.appendingPathComponent(String(format: "Folder_%03d", index), isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                if index < 10 {
                    for child in 0..<20 { try data.write(to: dir.appendingPathComponent("nested_\(child).txt")) }
                }
            }
            let extensions = ["txt", "md", "swift", "json", "csv", "log"]
            for index in 0..<numberOfFiles {
                try data.write(to: root.appendingPathComponent(String(format: "item_%04d.%@", index, extensions[index % extensions.count])))
            }
        }
        let items = try timed("enumerate + metadata 2050 entries", target: 250) { try DirectoryReader.items(at: root) }
        XCTAssertEqual(items.count, numberOfFiles + numberOfFolders)
        for column in FileSortColumn.allCases {
            let sorted = timed("sort \(column.rawValue) 2050 entries", target: 16) {
                FileItem.sort(items, by: column, ascending: true, foldersFirst: true)
            }
            XCTAssertEqual(sorted.count, items.count)
        }
        let filterBegin = CACurrentMediaTime()
        for step in 0..<20 {
            let query = step.isMultiple(of: 2) ? "item_01" : ".swift"
            let results = items.filter { $0.name.localizedCaseInsensitiveContains(query) }
            XCTAssertEqual(results.count, step.isMultiple(of: 2) ? 100 : 333)
        }
        record("keyword filter mean (20 passes)", (CACurrentMediaTime() - filterBegin) * 1000 / 20, target: 5)
        let source = root.appendingPathComponent("_ops_source", isDirectory: true)
        let copy = root.appendingPathComponent("_ops_copy", isDirectory: true)
        let move = root.appendingPathComponent("_ops_move", isDirectory: true)
        for dir in [source, copy, move] { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
        var renamed: [URL] = []
        try timed("50 create and rename") {
            for index in 0..<50 {
                let item = try FileOperations.createItem(template: .plainText, in: source, customName: "bench_\(index).txt")
                renamed.append(try FileOperations.rename(url: item, to: "renamed_\(index).txt"))
            }
        }
        let copied = try timed("50 exclusive file copies") { try FileOperations.transfer(urls: renamed, to: copy, copy: true) }
        XCTAssertEqual(copied.count, 50)
        let moved = try timed("50 exclusive file moves") { try FileOperations.transfer(urls: renamed, to: move, copy: false) }
        XCTAssertEqual(moved.count, 50)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: source.path).isEmpty)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: copy.path).count, 50)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: move.path).count, 50)

        let calculator = FolderSizeCalculator()
        let target = root.appendingPathComponent("Folder_000", isDirectory: true)
        let sizeBegin = CACurrentMediaTime()
        var measured: Int64?
        let calculated = expectation(description: "Temporary folder size")
        calculator.calculateSize(for: target) { _, bytes in measured = bytes; calculated.fulfill() }
        await fulfillment(of: [calculated], timeout: 5)
        record("folder size uncached", (CACurrentMediaTime() - sizeBegin) * 1000)
        XCTAssertEqual(measured, Int64(data.count * 20))
        let cached = timed("folder size cache hit", target: 1) { calculator.cachedSize(for: target) }
        XCTAssertEqual(cached, measured)
        let watched = root.appendingPathComponent("_watch", isDirectory: true)
        try fm.createDirectory(at: watched, withIntermediateDirectories: false)
        let changed = expectation(description: "Temporary directory changed")
        var event: CFTimeInterval?
        let watcher = DirectoryWatcher(url: watched) {
            if event == nil { event = CACurrentMediaTime(); changed.fulfill() }
        }
        defer { watcher.stop() }
        let eventStart = CACurrentMediaTime()
        try data.write(to: watched.appendingPathComponent("trigger.txt"))
        await fulfillment(of: [changed], timeout: 3)
        if let event { record("directory event (includes debounce)", (event - eventStart) * 1000, target: 500) }
        XCTAssertNotNil(event)
        let final = try XCTUnwrap(MotionLabResourceSample.read())
        let resources = try XCTUnwrap(MotionLabResourceReport.calculate(start: initial, end: final, sampledPeak: peak))
        print(String(format: "FinderX core benchmark resources: CPU %.1f%% one core, physical footprint %.1f→%.1f MiB, sampled peak %.1f MiB, RSS %.1f MiB", resources.cpuPercent, resources.initialFootprintMiB, resources.finalFootprintMiB, resources.peakFootprintMiB, resources.finalRSSMiB))
        if let path = ProcessInfo.processInfo.environment["FINDERX_BENCH_APP_BINARY"], !path.isEmpty {
            let attributes = try fm.attributesOfItem(atPath: path)
            let bytes = try XCTUnwrap(attributes[.size] as? NSNumber).doubleValue
            print(String(format: "FinderX explicitly supplied executable size %.2f MiB", bytes / 1_048_576))
        }
    }
}

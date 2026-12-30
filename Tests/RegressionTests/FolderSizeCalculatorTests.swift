import AppKit
import XCTest
@testable import FinderX

final class FolderSizeCalculatorTests: XCTestCase {
    func testSizeExpiresAndRejectsNewerDirectoryMetadata() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let calculator = FolderSizeCalculator(cacheLifetime: 30, uptime: { clock.now })
        let file = directory.appendingPathComponent("file")
        try Data(count: 10).write(to: file)
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newDate = oldDate.addingTimeInterval(10)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: directory.path)

        let first = await size(calculator, directory)
        XCTAssertEqual(first, 10)
        XCTAssertEqual(calculator.cachedSize(for: directory, modifiedAt: oldDate), 10)
        XCTAssertNil(calculator.cachedSize(for: directory, modifiedAt: oldDate.addingTimeInterval(-10)))
        _ = await size(calculator, directory)
        XCTAssertNil(calculator.cachedSize(for: directory, modifiedAt: newDate))

        try Data(count: 30).write(to: file)
        let second = await size(calculator, directory)
        XCTAssertEqual(second, 30)
        clock.now += 31
        XCTAssertNil(calculator.cachedSize(for: directory))
    }

    func testChildChangeInvalidatesParentSizeAndPreservesUnrelatedEntries() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let web = try makeDirectory(in: root)
        let other = try makeDirectory(in: root)
        let calculator = FolderSizeCalculator()
        try Data(count: 12).write(to: web.appendingPathComponent("source"))
        try Data(count: 8).write(to: other.appendingPathComponent("other"))
        let before = await size(calculator, web)
        _ = await size(calculator, root)
        _ = await size(calculator, other)
        XCTAssertEqual(before, 12)

        let dependencies = try makeDirectory(in: web)
        try Data(count: 200).write(to: dependencies.appendingPathComponent("dependency"))
        calculator.invalidate(containing: dependencies)
        XCTAssertNil(calculator.cachedSize(for: web))
        XCTAssertNil(calculator.cachedSize(for: root))
        XCTAssertEqual(calculator.cachedSize(for: other), 8)
        let after = await size(calculator, web)
        XCTAssertEqual(after, 212)

        calculator.invalidate(containing: root, includingDescendants: true)
        XCTAssertNil(calculator.cachedSize(for: web))
        XCTAssertNil(calculator.cachedSize(for: other))
    }

    func testScanInvalidatedDuringReadPublishesFreshSize() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let began = expectation(description: "Old scan started")
        let updated = expectation(description: "Fresh scan finished")
        let proceed = DispatchSemaphore(value: 0)
        var count = 0
        let calculator = FolderSizeCalculator(measure: { _ in
            count += 1
            if count == 1 {
                began.fulfill()
                _ = proceed.wait(timeout: .now() + 4)
                return 10
            }
            return 50
        })
        calculator.calculateSize(for: root) { _, bytes in
            XCTAssertEqual(bytes, 50)
            updated.fulfill()
        }
        await fulfillment(of: [began], timeout: 4)
        calculator.invalidate(containing: root)
        proceed.signal()
        await fulfillment(of: [updated], timeout: 4)
        XCTAssertEqual(calculator.cachedSize(for: root), 50)
    }

    @MainActor
    func testNativeNestedWritesInvalidateOnlyChangedBranchWhileTabIsAway() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let changed = try makeDirectory(in: root)
        let nested = try makeDirectory(in: changed)
        let sibling = try makeDirectory(in: root)
        let file = nested.appendingPathComponent("nested.bin")
        try Data(count: 10).write(to: file)
        try Data(count: 15).write(to: sibling.appendingPathComponent("stable.bin"))
        let calculator = FolderSizeCalculator()
        let owner = UUID()
        calculator.watchDirectory(root, owner: owner)
        defer { calculator.cancelAll(); calculator.stopWatches() }
        // macOS can deliver already coalesced creation events just after a
        // SinceNow stream starts. Get a quiet baseline before measuring.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let initial = await size(calculator, changed)
        let unchanged = await size(calculator, sibling)
        XCTAssertEqual(initial, 10)
        XCTAssertEqual(unchanged, 15)
        // The scope survives the same detach/reattach used by a Tab switch.
        calculator.releaseWatch(owner: owner)
        // In-place file growth does not modify the containing folder's mtime.
        let old = try nested.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 70)
        try handle.close()
        let deadline = Date().addingTimeInterval(5)
        while calculator.cachedSize(for: changed) != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertNil(calculator.cachedSize(for: changed))
        XCTAssertEqual(calculator.lastMeasurement(for: changed)?.bytes, 10)
        XCTAssertEqual(calculator.cachedSize(for: sibling), 15)
        let current = try URL(fileURLWithPath: nested.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        XCTAssertEqual(old, current)
        calculator.watchDirectory(root, owner: owner)
        let refreshed = await size(calculator, changed)
        XCTAssertEqual(refreshed, 70)
        XCTAssertEqual(calculator.cachedSize(for: sibling), 15)
    }

    func testExplicitCancellationDoesNotPublishOrCacheObsoleteResult() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let began = expectation(description: "Scan started")
        let obsolete = expectation(description: "Cancelled callback")
        obsolete.isInverted = true
        let gate = DispatchSemaphore(value: 0)
        let calculator = FolderSizeCalculator(measure: { _ in
            began.fulfill()
            _ = gate.wait(timeout: .now() + 3)
            return 99
        })
        calculator.calculateSize(for: root) { _, _ in obsolete.fulfill() }
        await fulfillment(of: [began], timeout: 3)
        calculator.cancelAll()
        gate.signal()
        await fulfillment(of: [obsolete], timeout: 0.4)
        XCTAssertNil(calculator.cachedMeasurement(for: root))
    }

    func testDetachedQueuedPathsDoNotDelayNewVisibleConsumer() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let lock = NSLock()
        var measured: [String] = []
        let gate = DispatchSemaphore(value: 0)
        let began = expectation(description: "Both workers occupied")
        began.expectedFulfillmentCount = 2
        let calculator = FolderSizeCalculator(maxConcurrentOperations: 2, measure: { url in
            lock.withLock { measured.append(url.lastPathComponent) }
            if url.lastPathComponent.hasPrefix("held") {
                began.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
            return 10
        })
        defer { gate.signal(); gate.signal(); calculator.cancelAll() }
        let oldPane = UUID(), newPane = UUID()
        let retained = root.appendingPathComponent("held-0")
        for index in 0..<2 {
            calculator.calculateSize(for: root.appendingPathComponent("held-\(index)"), subscriber: oldPane) { _, _ in }
        }
        await fulfillment(of: [began], timeout: 3)
        for index in 0..<8 {
            calculator.calculateSize(for: root.appendingPathComponent("detached-\(index)"), subscriber: oldPane) { _, _ in }
        }
        calculator.unsubscribe(oldPane)
        let foreground = expectation(description: "New visible path")
        calculator.calculateSize(for: root.appendingPathComponent("foreground"), subscriber: newPane) { _, bytes in
            XCTAssertEqual(bytes, 10)
            foreground.fulfill()
        }
        gate.signal(); gate.signal()
        await fulfillment(of: [foreground], timeout: 5)
        let completeBy = Date().addingTimeInterval(2)
        while calculator.cachedSize(for: retained) == nil, Date() < completeBy {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(lock.withLock { measured.contains { $0.hasPrefix("detached") } })
        XCTAssertEqual(calculator.cachedSize(for: retained), 10, "Already-started work still warms the shared cache")
    }

    func testPerPathDemandKeepsOtherPaneAndDirectConsumers() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let lock = NSLock()
        var measured: [String] = []
        let gate = DispatchSemaphore(value: 0)
        let began = expectation(description: "Worker occupied")
        let calculator = FolderSizeCalculator(maxConcurrentOperations: 1, measure: { url in
            lock.withLock { measured.append(url.lastPathComponent) }
            if url.lastPathComponent == "held" {
                began.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
            return 12
        })
        defer { gate.signal(); calculator.cancelAll() }
        let pane = UUID(), other = UUID()
        let held = root.appendingPathComponent("held")
        let visible = root.appendingPathComponent("visible")
        let shared = root.appendingPathComponent("shared")
        let direct = root.appendingPathComponent("direct")
        let gone = root.appendingPathComponent("gone")
        calculator.calculateSize(for: held, subscriber: pane) { _, _ in }
        await fulfillment(of: [began], timeout: 3)
        let delivered = expectation(description: "Remaining consumers")
        delivered.expectedFulfillmentCount = 3
        for url in [visible, shared, direct, gone] {
            calculator.calculateSize(for: url, subscriber: pane) { url, _ in
                XCTAssertEqual(url.standardizedFileURL.path, visible.standardizedFileURL.path)
                delivered.fulfill()
            }
        }
        calculator.calculateSize(for: shared, subscriber: other) { _, _ in delivered.fulfill() }
        calculator.calculateSize(for: direct) { _, _ in delivered.fulfill() }
        calculator.unsubscribe(pane, keepingPaths: [visible.standardizedFileURL.path])
        gate.signal()
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(Set(lock.withLock { measured }), Set(["held", "visible", "shared", "direct"]))
        XCTAssertEqual(lock.withLock { measured.count }, 4, "Shared path is walked once")
    }

    func testPendingInvalidationRetryStopsWhenLastSubscriberLeaves() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let lock = NSLock()
        var count = 0
        let gate = DispatchSemaphore(value: 0)
        let began = expectation(description: "First walk began")
        let calculator = FolderSizeCalculator(measure: { _ in
            let attempt = lock.withLock { count += 1; return count }
            if attempt == 1 {
                began.fulfill()
                _ = gate.wait(timeout: .now() + 5)
                return 20
            }
            return 40
        })
        defer { gate.signal(); calculator.cancelAll() }
        let old = UUID()
        let obsolete = expectation(description: "Detached callback")
        obsolete.isInverted = true
        calculator.calculateSize(for: root, subscriber: old) { _, _ in obsolete.fulfill() }
        await fulfillment(of: [began], timeout: 3)
        calculator.invalidate(containing: root)
        gate.signal()
        let limit = Date().addingTimeInterval(3)
        while calculator.lastMeasurement(for: root) == nil, Date() < limit {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(calculator.lastMeasurement(for: root)?.bytes, 20)
        XCTAssertNil(calculator.cachedSize(for: root))
        calculator.unsubscribe(old)
        await fulfillment(of: [obsolete], timeout: 1.0)
        XCTAssertEqual(lock.withLock { count }, 1, "A detached retry must never walk the directory")
        XCTAssertEqual(calculator.lastMeasurement(for: root)?.bytes, 20)
        let refreshed = await size(calculator, root)
        XCTAssertEqual(refreshed, 40)
        XCTAssertEqual(lock.withLock { count }, 2)
    }

    func testUnavailableDirectoryIsNotReportedAsExactZero() async throws {
        let root = try makeDirectory()
        try FileManager.default.removeItem(at: root)
        let calculator = FolderSizeCalculator()
        _ = await size(calculator, root)
        XCTAssertEqual(calculator.cachedMeasurement(for: root)?.state, .unavailable)
        XCTAssertNil(calculator.cachedSize(for: root))
    }

    @MainActor
    func testRealPanePauseResumeSharesScanAndNativeEventUpdatesSizeCell() throws {
        _ = NSApplication.shared
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeDirectory(in: root)
        let nested = try makeDirectory(in: folder)
        let file = nested.appendingPathComponent("fixture")
        try Data(count: 1024).write(to: file)
        let lock = NSLock()
        var measurements = 0
        let gate = DispatchSemaphore(value: 0)
        let calculator = FolderSizeCalculator(measure: { url in
            let attempt = lock.withLock { measurements += 1; return measurements }
            if attempt == 1 { _ = gate.wait(timeout: .now() + 7) }
            return DirectorySpaceScanner.scan(url, detailed: false).bytes
        })
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root, folderSizes: calculator, folderSizesEnabled: { true })
        let panel = NSPanel(contentRect: CGRect(x: -10000, y: -10000, width: 840, height: 480),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentViewController = pane
        panel.setContentSize(NSSize(width: 840, height: 480))
        panel.orderBack(nil)
        defer {
            gate.signal()
            pane.setUpdatesPaused(true)
            panel.orderOut(nil)
            panel.contentViewController = nil
            panel.close()
            calculator.cancelAll(); calculator.stopWatches()
        }
        pane.setBrowsingMode(.list, persist: false)
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        let column = list.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
        XCTAssertGreaterThanOrEqual(column, 0)
        guard column >= 0 else { return }
        func wait(_ seconds: TimeInterval = 5, until condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return condition()
        }
        func label() -> String? {
            guard list.numberOfRows == 1 else { return nil }
            return (list.view(atColumn: column, row: 0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
        }
        XCTAssertTrue(wait { label() != nil && lock.withLock { measurements == 1 } })
        let switchStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<5 {
            pane.setUpdatesPaused(true)
            pane.setUpdatesPaused(false)
            XCTAssertTrue(wait { label() != nil })
        }
        let switchTime = (ProcessInfo.processInfo.systemUptime - switchStart) * 1000
        XCTAssertEqual(lock.withLock { measurements }, 1, "Tab switches must not start another recursive scan")
        gate.signal()
        XCTAssertTrue(wait { label() == FileItem.formattedSize(1024) })
        XCTAssertEqual(lock.withLock { measurements }, 1)
        let handle = try FileHandle(forWritingTo: file)
        let eventStart = ProcessInfo.processInfo.systemUptime
        try handle.truncate(atOffset: 4096)
        try handle.close()
        XCTAssertTrue(wait(7) { label() == FileItem.formattedSize(4096) }, "A nested external write should update the real size cell")
        XCTAssertEqual(lock.withLock { measurements }, 2, "One changed branch needs one additional measurement")
        print(String(format:"Folder size: 5 real pane pause/resume cycles %.1fms, one scan; recursive FSEvent to visible 4KiB %.1fms",
                     switchTime, (ProcessInfo.processInfo.systemUptime - eventStart) * 1000))
    }

    @MainActor
    func testRealPaneOcclusionAndScrollStopDetachedSizeDemand() throws {
        _ = NSApplication.shared
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<40 {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("branch-\(index)"),
                                                    withIntermediateDirectories: false)
        }
        let lock = NSLock()
        var measured: [URL] = []
        let firstGate = DispatchSemaphore(value: 0), secondGate = DispatchSemaphore(value: 0)
        let calculator = FolderSizeCalculator(maxConcurrentOperations: 1, measure: { url in
            let attempt = lock.withLock { measured.append(url); return measured.count }
            if attempt == 1 { _ = firstGate.wait(timeout: .now() + 8) }
            if attempt == 2 { _ = secondGate.wait(timeout: .now() + 8) }
            return 1024
        })
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root, folderSizes: calculator, folderSizesEnabled: { true })
        let panel = NSPanel(contentRect: CGRect(x: -10000, y: -10000, width: 840, height: 360),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentViewController = pane
        panel.setContentSize(NSSize(width: 840, height: 360))
        panel.orderBack(nil)
        defer {
            firstGate.signal(); secondGate.signal()
            pane.setUpdatesPaused(true)
            panel.orderOut(nil); panel.contentViewController = nil; panel.close()
            calculator.cancelAll(); calculator.stopWatches()
        }
        pane.setBrowsingMode(.list, persist: false)
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        let column = list.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
        XCTAssertGreaterThanOrEqual(column, 0)
        guard column >= 0 else { return }
        func wait(_ seconds: TimeInterval = 5, until condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return condition()
        }
        func visiblePaths(requestCells: Bool = false) -> Set<String> {
            let range = list.rows(in: list.visibleRect)
            guard range.location != NSNotFound, range.location < min(NSMaxRange(range), list.numberOfRows) else { return [] }
            return Set((range.location..<min(NSMaxRange(range), list.numberOfRows)).compactMap { row in
                if requestCells { _ = list.view(atColumn: column, row: row, makeIfNecessary: true) }
                return (list.item(atRow: row) as? FileNode)?.item.url.standardizedFileURL.path
            })
        }
        XCTAssertTrue(wait { list.numberOfRows == 40 && visiblePaths(requestCells: true).count > 1 && lock.withLock { measured.count == 1 } })
        let first = try XCTUnwrap(lock.withLock { measured.first })
        let initial = visiblePaths(requestCells: true)
        XCTAssertTrue(initial.contains(first.standardizedFileURL.path))
        pane.setPresentationActive(false)
        firstGate.signal()
        XCTAssertTrue(wait { calculator.cachedSize(for: first) == 1024 })
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        XCTAssertEqual(lock.withLock { measured.count }, 1, "Occluded list must not execute other queued paths")

        list.scrollRowToVisible(39)
        list.layoutSubtreeIfNeeded()
        XCTAssertTrue(wait { !visiblePaths().isEmpty && visiblePaths().isDisjoint(with: initial) })
        let bottom = visiblePaths()
        pane.setPresentationActive(true)
        XCTAssertTrue(wait { _ = visiblePaths(requestCells: true); return lock.withLock { measured.count >= 2 } })
        let second = try XCTUnwrap(lock.withLock { measured.dropFirst().first })
        XCTAssertTrue(bottom.contains(second.standardizedFileURL.path), "Returning pane requests the new viewport")
        list.scrollRowToVisible(0)
        list.layoutSubtreeIfNeeded()
        XCTAssertTrue(wait { !visiblePaths().isEmpty && visiblePaths().isDisjoint(with: bottom) })
        // Allow coalesced viewport reconciliation while a bottom row is active.
        RunLoop.main.run(until: Date().addingTimeInterval(0.18))
        secondGate.signal()
        XCTAssertTrue(wait { _ = visiblePaths(requestCells: true); return lock.withLock { measured.count >= 3 } })
        XCTAssertTrue(lock.withLock { measured.dropFirst(2).allSatisfy { !bottom.contains($0.standardizedFileURL.path) } },
                      "Rows scrolled away while queued must not run")
        XCTAssertEqual(lock.withLock { measured.filter { $0 == first }.count }, 1, "Return to an unchanged path uses cache")
    }

    func testPartialScanIsCachedButNeverPresentedAsComplete() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<8 { try Data(count: 10).write(to: root.appendingPathComponent("file-\(index)")) }
        let calculator = FolderSizeCalculator(scanEntryLimit: 3)
        _ = await size(calculator, root)
        let result = try XCTUnwrap(calculator.cachedMeasurement(for: root))
        XCTAssertEqual(result.state, .partial)
        XCTAssertLessThan(result.bytes, 80)
        XCTAssertNil(calculator.cachedSize(for: root))
    }

    func testAllocatedSpaceAnalysisSeedsLogicalFolderSizesWithoutRescanning() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let branch = try makeDirectory(in: root)
        let nested = try makeDirectory(in: branch)
        let sparse = nested.appendingPathComponent("sparse.bin")
        try Data([1]).write(to: sparse)
        let sparseLength: UInt64 = 64 * 1024 * 1024
        let handle = try FileHandle(forWritingTo: sparse)
        try handle.truncate(atOffset: sparseLength)
        try handle.close()
        try Data(count: 31).write(to: root.appendingPathComponent("root.bin"))

        // Real file-list metadata retains subsecond timestamps. Seeding must
        // not replace those with the ranking's second-resolution display date.
        let modified = Date(timeIntervalSince1970: 1_700_000_000.25)
        for directory in [root, branch] {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: directory.path)
        }

        let cold = FolderSizeCalculator()
        let rootLogical = await size(cold, root)
        let branchLogical = await size(cold, branch)
        XCTAssertEqual(rootLogical, Int64(sparseLength) + 31)
        XCTAssertEqual(branchLogical, Int64(sparseLength))

        // This is the same report-to-cache handoff as PaneSpaceAnalysis's
        // completion; capture the revision before starting the scan.
        let warm = FolderSizeCalculator(measure: { _ in
            XCTFail("A completed compatible seed must not start another recursive walk")
            return -1
        })
        let revision = warm.seedRevision()
        let report = DirectorySpaceScanner.scan(root)
        XCTAssertEqual(report.state, .complete)
        XCTAssertLessThan(report.bytes, rootLogical, "Sparse data must keep allocated and logical sizes distinct")
        let rankedBranch = try XCTUnwrap(report.ranking(.children).entries.first(where: { $0.url.lastPathComponent == branch.lastPathComponent }))
        XCTAssertLessThan(try XCTUnwrap(rankedBranch.bytes), branchLogical)
        warm.seedCache(from: report, ifUnchangedSince: revision)

        let rootDate = try XCTUnwrap(root.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let branchDate = try XCTUnwrap(branch.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        XCTAssertEqual(warm.cachedSize(for: root, modifiedAt: rootDate), rootLogical)
        XCTAssertEqual(warm.cachedSize(for: branch, modifiedAt: branchDate), branchLogical)
        let warmedRoot = await size(warm, root, modifiedAt: rootDate)
        let warmedBranch = await size(warm, branch, modifiedAt: branchDate)
        XCTAssertEqual(warmedRoot, rootLogical)
        XCTAssertEqual(warmedBranch, branchLogical)
    }

    func testSpaceSeedRejectsExcludedTrashAndReportsAdjustedAfterRemoval() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = try makeDirectory(in: root)
        let trash = home.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        try Data(count: 17).write(to: trash.appendingPathComponent("fixture"))
        let branch = try makeDirectory(in: root)
        let file = branch.appendingPathComponent("ordinary")
        try Data(count: 23).write(to: file)

        // Only a synthetic home/volume policy; never real user Trash.
        let report = DirectorySpaceScanner.scan(root, trashExclusion: .init(home: home, volume: root))
        XCTAssertTrue(report.excludedTrash)
        let calculator = FolderSizeCalculator()
        calculator.seedCache(from: report, ifUnchangedSince: calculator.seedRevision())
        XCTAssertNil(calculator.cachedSize(for: root))
        XCTAssertNil(calculator.cachedSize(for: branch))
        let logicalBytes = await size(calculator, root)
        XCTAssertEqual(logicalBytes, 40, "The ordinary folder walk includes the synthetic Trash")

        var adjusted = DirectorySpaceScanner.scan(branch)
        // Simulate a post-scan report update without moving anything to Trash.
        adjusted.removeTrashed(paths: DirectorySpaceReport.canonicalRemovalPaths(for: [file]))
        let fresh = FolderSizeCalculator()
        fresh.seedCache(from: adjusted, ifUnchangedSince: fresh.seedRevision())
        XCTAssertNil(fresh.cachedSize(for: branch), "Allocated report deductions cannot update exact logical seeds")
    }

    func testOldSpaceAnalysisCannotOverwriteNewerMeasurement() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file")
        try Data(count: 10).write(to: file)
        let calculator = FolderSizeCalculator()
        let token = calculator.seedRevision()
        let old = DirectorySpaceScanner.scan(root)
        try Data(count: 80).write(to: file)
        calculator.invalidate(containing: file)
        calculator.seedCache(from: old, ifUnchangedSince: token)
        XCTAssertNil(calculator.cachedMeasurement(for: root))
        let current = await size(calculator, root)
        XCTAssertEqual(current, 80)
    }

    @MainActor
    func testNativeDirectFileWriteRefreshesRealListMetadata() throws {
        _ = NSApplication.shared
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file")
        try Data(count: 1024).write(to: file)
        let calculator = FolderSizeCalculator()
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root, folderSizes: calculator, folderSizesEnabled: { true })
        pane.view.frame = CGRect(x: 0, y: 0, width: 840, height: 480)
        pane.setBrowsingMode(.list, persist: false)
        pane.view.layoutSubtreeIfNeeded()
        defer { pane.setUpdatesPaused(true); calculator.cancelAll(); calculator.stopWatches() }
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        let column = list.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
        XCTAssertGreaterThanOrEqual(column, 0)
        guard column >= 0 else { return }
        func waitForSize(_ bytes: Int64) -> Bool {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if list.numberOfRows == 1,
                   let cell = list.view(atColumn: column, row: 0, makeIfNecessary: true) as? NSTableCellView,
                   cell.textField?.stringValue == FileItem.formattedSize(bytes) { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            return false
        }
        XCTAssertTrue(waitForSize(1024))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 8192)
        try handle.close()
        XCTAssertTrue(waitForSize(8192), "File in-place growth should update the direct list without a manual refresh")
    }

    @MainActor
    func testEnteringDirectoryKeepsFirstRowBelowFloatingHeaderWithoutOverlap() throws {
        _ = NSApplication.shared
        let parentDir = try makeDirectory()
        let childDir = try makeDirectory(in: parentDir)
        defer { try? FileManager.default.removeItem(at: parentDir) }
        for idx in 0..<25 {
            try Data(count: 64).write(to: parentDir.appendingPathComponent(String(format: "parent-%02d.txt", idx)))
        }
        for name in ["references", ".bsk-source", ".bsk.lock", "SKILL.md"] {
            try Data(count: 64).write(to: childDir.appendingPathComponent(name))
        }

        let pane = FilePaneViewController(paneIndex: 0, initialURL: parentDir, folderSizes: FolderSizeCalculator(), folderSizesEnabled: { true })
        pane.setBrowsingMode(.list, persist: false)
        let panel = NSPanel(
            contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.contentViewController = pane
        panel.layoutIfNeeded()
        defer { panel.orderOut(nil); panel.contentViewController = nil }

        func findScrollAndOutline(in root: NSView) -> (NSScrollView, NSOutlineView)? {
            if let sv = root as? NSScrollView, let ov = sv.documentView as? NSOutlineView {
                return (sv, ov)
            }
            for sub in root.subviews {
                if let found = findScrollAndOutline(in: sub) { return found }
            }
            return nil
        }

        let (scrollView, outlineView) = try XCTUnwrap(findScrollAndOutline(in: pane.view))
        func waitUntil(timeout: TimeInterval = 3.0, _ cond: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while !cond(), Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            return cond()
        }

        XCTAssertTrue(waitUntil { outlineView.numberOfRows >= 25 })
        // 进入子目录后验证：第 1 行必须稳稳位于悬浮路径栏与表头正下方，绝不能被 y=0 截断导致重叠
        pane.navigate(to: childDir)
        XCTAssertTrue(waitUntil { outlineView.numberOfRows >= 2 })
        panel.layoutIfNeeded()

        let clip = scrollView.contentView
        XCTAssertGreaterThan(clip.contentInsets.top, 42, "clipView 顶部内边距必须同时包含悬浮路径栏与表头高度")
        XCTAssertEqual(clip.bounds.origin.y, -clip.contentInsets.top, accuracy: 1.0, "进入子目录后列表原点必须对齐真实顶部 (-contentInsets.top)，禁止夹断为 0")
        let headerView: NSTableHeaderView = try XCTUnwrap(outlineView.headerView)
        let firstRowInPane = pane.view.convert(outlineView.rect(ofRow: 0), from: outlineView)
        let headerMinYInPane = pane.view.convert(headerView.bounds, from: headerView).minY
        XCTAssertLessThanOrEqual(firstRowInPane.maxY, headerMinYInPane + 1.0, "第 1 行顶边不可侵入表头或悬浮路径栏区域")
    }

    func testFolderSizeCachePerformance() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_FOLDER_SIZE_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in 10,000-file cache benchmark")
        }
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        for branch in 0..<10 {
            let dir = root.appendingPathComponent("branch-\(branch)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            for file in 0..<1000 {
                try Data(count: 32).write(to: dir.appendingPathComponent("file-\(file)"))
            }
        }
        let calculator = FolderSizeCalculator()
        let start = ProcessInfo.processInfo.systemUptime
        let cold = await size(calculator, root)
        let coldMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
        XCTAssertEqual(cold, 320_000)
        let hitStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<1000 { XCTAssertEqual(calculator.cachedSize(for: root), cold) }
        let hitMS = (ProcessInfo.processInfo.systemUptime - hitStart) * 1000 / 1000
        XCTAssertLessThan(hitMS, 1)
        print(String(format: "Folder size benchmark: 10,000 files cold %.2fms; 1,000 warm cache hits %.5fms mean; %.0fx cold/warm", coldMS, hitMS, coldMS / max(hitMS,0.000001)))
    }

    private func size(_ calculator: FolderSizeCalculator, _ url: URL, modifiedAt date: Date? = nil) async -> Int64 {
        await withCheckedContinuation { continuation in
            calculator.calculateSize(for: url, modifiedAt: date) { _, bytes in continuation.resume(returning: bytes) }
        }
    }

    private func makeDirectory(in parent: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let directory = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private final class TestClock {
        var now: TimeInterval = 100
    }
}

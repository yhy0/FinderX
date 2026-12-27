import AppKit
import Darwin
import Foundation
import XCTest
@testable import FinderX

final class DuplicateSpaceScannerTests: XCTestCase {
    private func fixture(_ body: (URL, DuplicateSpacePolicy) throws -> Void) throws {
        let physical = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        let temp = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
        free(physical)
        let dir = temp.appendingPathComponent("FinderXDuplicateFixture-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir, DuplicateSpacePolicy(home: dir))
    }

    @discardableResult
    private func file(_ name: String, in root: URL, data: Data = Data(repeating: 0x42, count: 64 * 1024)) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    func testDifferentNamesSameBytesButEqualSizeAndSampleCollisionNotDuplicates() throws {
        try fixture { root, policy in
            let content = Data(repeating: 0x42, count: 512 * 1024)
            let a = try file("one/photo.bin", in: root, data: content)
            let b = try file("two/other-name.bin", in: root, data: content)
            var other = content
            // Outside all three 64KiB sampling intervals.
            other[100_000] = 0x17
            _ = try file("three/photo.bin", in: root, data: other)
            _ = try file("four/unique.bin", in: root, data: Data(repeating: 3, count: 4096))
            let report = DuplicateSpaceScanner.scan(root, policy: policy)
            XCTAssertEqual(report.state, .complete)
            XCTAssertEqual(report.groups.count, 1)
            XCTAssertEqual(Set(try XCTUnwrap(report.groups.first).files.map(\.url)), Set([a, b]))
            XCTAssertEqual(report.logicalDuplicateBytes, Int64(content.count))
            XCTAssertGreaterThan(report.bytesRead, 0)
            XCTAssertFalse(DuplicateSpaceScanner.canSelect(Set([a, b]), in: report.groups))
            XCTAssertTrue(DuplicateSpaceScanner.canSelect([b], in: report.groups))
            XCTAssertTrue(DuplicateSpaceScanner.canSelect([], in: report.groups))
            XCTAssertFalse(DuplicateSpaceScanner.canSelect([root.appendingPathComponent("not-a-member")], in: report.groups))
        }
    }

    func testDenseDuplicateWorkloadOnlyReadsMatchingSizeBuckets() throws {
        try fixture { root, policy in
            // 512 files with unique sizes should cost metadata only.
            // 32 two-copy groups must go through sample/full/byte equality.
            for i in 0..<512 {
                _ = try file("unique/u-\(i).bin", in: root, data: Data(repeating: 0x31, count: 4096 + i))
            }
            var pairLogicalBytes: Int64 = 0
            for i in 0..<32 {
                let bytes = 65_536 + i
                let payload = Data(repeating: UInt8(i), count: bytes)
                _ = try file("copies-a/p-\(i).bin", in: root, data: payload)
                _ = try file("copies-b/q-\(i).bin", in: root, data: payload)
                pairLogicalBytes += Int64(bytes)
            }
            var options = DuplicateSpaceOptions()
            options.maxSeconds = 20
            let start = ProcessInfo.processInfo.systemUptime
            let report = DuplicateSpaceScanner.scan(root, policy: policy, options: options)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            XCTAssertEqual(report.state, .complete)
            XCTAssertEqual(report.candidates, 576)
            XCTAssertEqual(report.groups.count, 32)
            XCTAssertEqual(report.logicalDuplicateBytes, pairLogicalBytes)
            XCTAssertEqual(report.bytesRead, pairLogicalBytes * 6, "Unique sizes must never be opened for content hashing")
            print("DUPLICATE_DENSE_QA files=576 groups=32 readBytes=\(report.bytesRead) elapsedMs=\(Int(elapsed * 1000))")
        }
    }

    func testProtectHardLinksCloudHiddenGitPackageLibraryAndResourceFork() throws {
        try fixture { root, policy in
            let a = try file("a.bin", in: root)
            let b = try file("b.bin", in: root)
            let hard = try file("hard-a.bin", in: root)
            XCTAssertEqual(link(hard.path, root.appendingPathComponent("hard-b.bin").path), 0)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.bin"), withDestinationURL: a)
            for path in [".secret/x.bin", "CloudStorage/x.bin", "Dropbox/x.bin", "Library/x.bin",
                         "Bundle.app/Contents/x.bin", "working-repo/x.bin", "node_modules/x.bin"] {
                _ = try file(path, in: root)
            }
            _ = try file("working-repo/.git", in: root, data: Data("gitdir: .git".utf8))
            let forkFile = try file("fork.bin", in: root)
            let fork = Data(repeating: 0x31, count: 16)
            let set = fork.withUnsafeBytes { setxattr(forkFile.path, "com.apple.ResourceFork", $0.baseAddress, $0.count, 0, 0) }
            if set != 0 { throw XCTSkip("Resource forks not supported by this fixture volume") }
            let report = DuplicateSpaceScanner.scan(root, policy: policy)
            XCTAssertEqual(report.groups.count, 1)
            XCTAssertEqual(Set(try XCTUnwrap(report.groups.first).files.map(\.url)), Set([a, b]))
            XCTAssertGreaterThan(report.protected, 5)
            XCTAssertNil(policy.scope(for: root.appendingPathComponent("working-repo")))
            XCTAssertNil(policy.scope(for: root.appendingPathComponent("Library")))
            // Default volume scope maps only to this user's root.
            XCTAssertEqual(policy.scope(for: URL(fileURLWithPath: "/", isDirectory: true))?.path, root.path)
        }
    }

    func testCancellationPartialBudgetAndRescanDoNotExposeUnverifiedGroups() throws {
        try fixture { root, policy in
            _ = try file("a.bin", in: root)
            _ = try file("b.bin", in: root)
            let token = FileOperationCancellation()
            let cancelled = DuplicateSpaceScanner.scan(root, policy: policy, control: token) { progress in
                if progress.phase == .verifying { token.cancel() }
            }
            XCTAssertEqual(cancelled.state, .cancelled)
            XCTAssertTrue(cancelled.groups.isEmpty)
            var limits = DuplicateSpaceOptions()
            limits.maxReadBytes = 1024
            let partial = DuplicateSpaceScanner.scan(root, policy: policy, options: limits)
            XCTAssertEqual(partial.state, .partial)
            XCTAssertTrue(partial.groups.isEmpty)
            XCTAssertLessThanOrEqual(partial.bytesRead, limits.maxReadBytes)

            var entryLimit = DuplicateSpaceOptions()
            entryLimit.maxEntries = 1
            XCTAssertEqual(DuplicateSpaceScanner.scan(root, policy: policy, options: entryLimit).state, .partial)
            let redone = DuplicateSpaceScanner.scan(root, policy: policy)
            XCTAssertEqual(redone.groups.count, 1)
            XCTAssertEqual(redone.state, .complete)
        }
    }

    func testChangedDuringDiscoveryAndChangedBeforeCleanupAreSkipped() throws {
        try fixture { root, policy in
            let a = try file("a.bin", in: root)
            let b = try file("b.bin", in: root)
            let stale = try file("changed.bin", in: root)
            var changed = false
            let report = DuplicateSpaceScanner.scan(root, policy: policy) { progress in
                if progress.phase == .verifying && !changed {
                    changed = true
                    try? Data(repeating: 0x19, count: 64 * 1024).write(to: stale)
                }
            }
            XCTAssertEqual(report.groups.count, 1)
            XCTAssertEqual(Set(try XCTUnwrap(report.groups.first).files.map(\.url)), Set([a,b]))
            try Data(repeating: 1, count: 64 * 1024).write(to: a)
            let result = DuplicateSpaceScanner.trashSelected([b], report: report, policy: policy, trash: { _ in
                XCTFail("Changed retained copy must protect the selected item")
                return nil
            })
            XCTAssertTrue(result.moved.isEmpty)
            XCTAssertEqual(result.skipped, [b])
            XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
            // A symlinked ancestor inserted after a rescan is refused.
            let one = try file("sub/one.bin", in: root)
            let two = try file("sub/two.bin", in: root)
            let anotherReport = DuplicateSpaceScanner.scan(root.appendingPathComponent("sub"), policy: policy)
            try FileManager.default.moveItem(at: one.deletingLastPathComponent(), to: root.appendingPathComponent("moved"))
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("sub"), withDestinationURL: root.appendingPathComponent("moved"))
            let result2 = DuplicateSpaceScanner.trashSelected([two], report: anotherReport, policy: policy, trash: { _ in
                XCTFail("Symlink-substituted ancestor must be rejected")
                return nil
            })
            XCTAssertTrue(result2.moved.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("moved/two.bin").path))
        }
    }

    func testSelectionTrashReceiptAndRestoreNeverOverwrite() throws {
        try fixture { root, policy in
            let a = try file("a.bin", in: root)
            let b = try file("b.bin", in: root)
            let trash = root.appendingPathComponent(".Trash", isDirectory: true)
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            let report = DuplicateSpaceScanner.scan(root, policy: policy)
            XCTAssertEqual(report.groups.count, 1)
            var moved = 0
            let provider: (URL) throws -> URL? = { staged in
                moved += 1
                XCTAssertTrue(staged.deletingLastPathComponent().lastPathComponent.hasPrefix(".FinderX-duplicate-"))
                let destination = trash.appendingPathComponent(staged.lastPathComponent)
                try FileManager.default.moveItem(at: staged, to: destination)
                return destination
            }
            XCTAssertTrue(DuplicateSpaceScanner.trashSelected([a,b], report: report, policy: policy, trash: provider).rejectedSelection)
            XCTAssertEqual(moved, 0)
            let outcome = DuplicateSpaceScanner.trashSelected([b], report: report, policy: policy, trash: provider)
            XCTAssertEqual(outcome.moved, [b])
            XCTAssertEqual(outcome.receipts.count, 1)
            XCTAssertEqual(moved, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: b.path))
            try Data("replacement".utf8).write(to: b)
            let conflict = DuplicateSpaceScanner.restore(outcome.receipts, policy: policy)
            XCTAssertEqual(conflict.remaining.count, 1)
            XCTAssertEqual(try Data(contentsOf: b), Data("replacement".utf8))
            // No overwrite: once the unrelated replacement is safely moved
            // out of the way, the original fixture file may be restored.
            try FileManager.default.moveItem(at: b, to: root.appendingPathComponent("replacement"))
            let restored = DuplicateSpaceScanner.restore(conflict.remaining, policy: policy)
            XCTAssertEqual(restored.restored, [b])
            XCTAssertEqual(try Data(contentsOf: a), try Data(contentsOf: b))
        }
    }

    func testNoOpTrashProviderCannotTurnStagingCleanupIntoPermanentDeletion() throws {
        try fixture { root, policy in
            let a = try file("a.bin", in: root)
            let b = try file("b.bin", in: root)
            let report = DuplicateSpaceScanner.scan(root, policy: policy)
            let outcome = DuplicateSpaceScanner.trashSelected([b], report: report, policy: policy, trash: { staged in staged })
            XCTAssertTrue(outcome.moved.isEmpty)
            XCTAssertEqual(outcome.skipped, [b])
            XCTAssertEqual(try Data(contentsOf: a), try Data(contentsOf: b))
            let contents = try FileManager.default.contentsOfDirectory(atPath: root.path)
            XCTAssertFalse(contents.contains { $0.hasPrefix(".FinderX-duplicate-") })
        }
    }

    func testFailedRestoreLeavesStagedOriginalIntactAndReportsLocation() throws {
        try fixture { root, policy in
            _ = try file("a.bin", in: root)
            let target = try file("b.bin", in: root)
            let report = DuplicateSpaceScanner.scan(root, policy: policy)
            var backup: URL?
            let outcome = DuplicateSpaceScanner.trashSelected([target], report: report, policy: policy, trash: { staged in
                backup = staged
                // Simulate an external writer occupying the original while the
                // private stage is held. Failed cleanup must preserve BOTH.
                try Data("external change".utf8).write(to: target)
                throw CocoaError(.fileWriteUnknown)
            })
            XCTAssertTrue(outcome.moved.isEmpty)
            let original = try XCTUnwrap(backup)
            XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
            XCTAssertEqual(try Data(contentsOf: original), Data(repeating: 0x42, count: 64 * 1024))
            XCTAssertEqual(try Data(contentsOf: target), Data("external change".utf8))
            XCTAssertTrue(outcome.errors.contains { $0.contains(original.path) })
        }
    }

    func testCancelBeforeTrashNeverMovesFile() throws {
        try fixture { root, policy in
            _ = try file("a.bin", in: root)
            let b = try file("b.bin", in: root)
            let report = DuplicateSpaceScanner.scan(root, policy: policy)
            let token = FileOperationCancellation()
            token.cancel()
            let outcome = DuplicateSpaceScanner.trashSelected([b], report: report, policy: policy, control: token, trash: { _ in
                XCTFail("Cancelled operation cannot invoke the provider")
                return nil
            })
            XCTAssertTrue(outcome.cancelled)
            XCTAssertTrue(outcome.moved.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
        }
    }

    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor
    private func categoryBar(in controller: SpaceCleanupTabViewController) throws -> SpaceCategoryPillBar {
        let titles = DirectorySpaceReport.Category.allCases.map(\.title)
        return try XCTUnwrap(descendants(controller.view).compactMap { $0 as? SpaceCategoryPillBar }.first { bar in
            let views = descendants(bar)
            if let native = views.compactMap({ $0 as? NSSegmentedControl }).first {
                return native.segmentCount == titles.count &&
                    (0..<native.segmentCount).map { native.label(forSegment: $0) ?? "" } == titles
            }
            let buttons = views.compactMap { $0 as? NSButton }.sorted { $0.tag < $1.tag }
            return buttons.map(\.title) == titles
        }, "Find the production category bar, independently of its appearance renderer")
    }

    @MainActor
    private func selectCategory(_ category: DirectorySpaceReport.Category, in controller: SpaceCleanupTabViewController) throws {
        let bar = try categoryBar(in: controller)
        XCTAssertFalse(bar.isHiddenOrHasHiddenAncestor)
        let index = try XCTUnwrap(DirectorySpaceReport.Category.allCases.firstIndex(of: category))
        let views = descendants(bar)
        if let native = views.compactMap({ $0 as? NSSegmentedControl }).first {
            native.selectedSegment = index
            XCTAssertTrue(native.sendAction(native.action, to: native.target))
        } else {
            let button = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
                $0.tag == index && $0.title == category.title && !$0.isHiddenOrHasHiddenAncestor
            })
            XCTAssertTrue(button.isEnabled)
            button.performClick(nil)
        }
        XCTAssertEqual(bar.selectedIndex, index)
        controller.view.layoutSubtreeIfNeeded()
    }

    @MainActor
    private func startAnalysis(_ controller: SpaceCleanupTabViewController) throws {
        let button = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }.first {
            $0.title == L("开始分析空间", "Start Space Analysis") && !$0.isHiddenOrHasHiddenAncestor
        })
        button.performClick(nil)
        let deadline = Date().addingTimeInterval(12)
        while (controller.spaceAnalysis.isScanning || controller.spaceAnalysis.isLoadingCachedReport) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(controller.spaceAnalysis.isScanning)
        XCTAssertNotNil(controller.spaceAnalysis.report)
        XCTAssertNotNil(controller.spaceAnalysis.duplicateReport)
    }

    @MainActor
    func testSpaceAnalysisIntegratedDuplicateCategoryStartsOnlyWithAnalysis() throws {
        for material: AppBackgroundMaterial? in [nil, .frostedGlass, .solid] {
            try verifySpaceAnalysisIntegratedDuplicateCategoryStartsOnlyWithAnalysis(categoryMaterial: material)
        }
    }

    @MainActor
    private func verifySpaceAnalysisIntegratedDuplicateCategoryStartsOnlyWithAnalysis(categoryMaterial: AppBackgroundMaterial?) throws {
        _ = NSApplication.shared
        try fixture { root, policy in
            let item = try file("a.bin", in: root)
            _ = try file("b.bin", in: root)
            let controller = SpaceCleanupTabViewController(initialURL: root, duplicatePolicy: policy, categoryMaterialOverride: categoryMaterial)
            let owner = NSWindow(contentViewController: controller)
            owner.isReleasedWhenClosed = false
            defer { controller.stopAllScans(); owner.orderOut(nil); owner.close() }
            owner.setContentSize(NSSize(width: 1100, height: 700))
            controller.setTabActive(true)
            _ = controller.view
            controller.focusEntry(.init(url: item, isDirectory: false, isPackage: false,
                                        modified: Date(), identity: try FileIdentity(item), bytes: 65_536))
            owner.contentView?.layoutSubtreeIfNeeded()
            XCTAssertFalse(controller.spaceAnalysis.isScanning)
            XCTAssertEqual(controller.spaceAnalysis.duplicateScanCount, 0)
            XCTAssertNil(controller.spaceAnalysis.duplicateReport)
            XCTAssertFalse(descendants(controller.view).compactMap { $0 as? NSButton }.contains {
                $0.title == L("重复文件", "Duplicates") && !$0.isHiddenOrHasHiddenAncestor
            }, "No isolated duplicate scan header/button")
            try startAnalysis(controller)
            XCTAssertEqual(controller.spaceAnalysis.duplicateScanCount, 1)
            XCTAssertEqual(controller.spaceAnalysis.duplicateReport?.groups.count, 1)
            try selectCategory(.duplicates, in: controller)
            XCTAssertNil(owner.attachedSheet, "The category lives in the existing table, not a review window")
            let segment = try categoryBar(in: controller)
            for width: CGFloat in [640, 720, 760, 840, 1100] {
                owner.setContentSize(NSSize(width: width, height: 700))
                owner.contentView?.layoutSubtreeIfNeeded()
                controller.viewDidLayout()
                owner.contentView?.layoutSubtreeIfNeeded()
                let frame = segment.convert(segment.bounds, to: controller.view)
                XCTAssertGreaterThanOrEqual(frame.minX, -1, "category row @ \(width)")
                XCTAssertLessThanOrEqual(frame.maxX, controller.view.bounds.maxX + 1, "category row @ \(width)")
            }
            try selectCategory(.largeFiles, in: controller)
            try selectCategory(.duplicates, in: controller)
            XCTAssertEqual(controller.spaceAnalysis.duplicateScanCount, 1, "Category changes reuse verified results")
            XCTAssertNil(owner.attachedSheet)
        }
    }

    @MainActor
    func testIntegratedDuplicateCategoryScansRealFixtureAndDisallowsLastCopySelection() throws {
        for material: AppBackgroundMaterial? in [nil, .frostedGlass, .solid] {
            try verifyIntegratedDuplicateCategoryScansRealFixtureAndDisallowsLastCopySelection(categoryMaterial: material)
        }
    }

    @MainActor
    private func verifyIntegratedDuplicateCategoryScansRealFixtureAndDisallowsLastCopySelection(categoryMaterial: AppBackgroundMaterial?) throws {
        _ = NSApplication.shared
        try fixture { root, policy in
            let item = try file("Photos/" + String(repeating: "long-archive-", count: 12) + ".bin", in: root)
            _ = try file("Photos/b.bin", in: root)
            _ = try file("Archive/c.bin", in: root)
            _ = try file("video-one.mov", in: root.appendingPathComponent("Movies"), data: Data(repeating: 0x51, count: 128 * 1024))
            _ = try file("video-duplicate.mov", in: root, data: Data(repeating: 0x51, count: 128 * 1024))
            let controller = SpaceCleanupTabViewController(initialURL: root, duplicatePolicy: policy, categoryMaterialOverride: categoryMaterial)
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1100, height: 700))
            defer { controller.stopAllScans(); window.orderOut(nil); window.close() }
            controller.setTabActive(true)
            _ = controller.view
            controller.focusEntry(.init(url: item, isDirectory: false, isPackage: false,
                                        modified: Date(), identity: try FileIdentity(item), bytes: 65_536))
            try startAnalysis(controller)
            try selectCategory(.duplicates, in: controller)
            let table = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSTableView }.first {
                !$0.isHiddenOrHasHiddenAncestor && $0.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("check")) != nil
            })
            XCTAssertEqual(table.numberOfRows, 5)
            let sizeColumn = table.column(withIdentifier: NSUserInterfaceItemIdentifier("size"))
            let scroll = try XCTUnwrap(table.enclosingScrollView)
            for width: CGFloat in [640, 720, 840, 1100] {
                window.setContentSize(NSSize(width: width, height: 700))
                window.contentView?.layoutSubtreeIfNeeded()
                controller.viewDidLayout()
                window.contentView?.layoutSubtreeIfNeeded()
                XCTAssertGreaterThanOrEqual(table.tableColumns[sizeColumn].width, 92)
                let used = table.tableColumns.filter { !$0.isHidden }.map(\.width).reduce(0, +)
                XCTAssertLessThanOrEqual(used, scroll.contentSize.width + 1, "Trailing size column remains within viewport @ \(width)")
                XCTAssertFalse(scroll.hasHorizontalScroller)
            }
            let groupColumn = table.column(withIdentifier: NSUserInterfaceItemIdentifier("meta"))
            let groupText = try XCTUnwrap(table.view(atColumn: groupColumn, row: 0, makeIfNecessary: true) as? NSTextField)
            XCTAssertTrue(groupText.stringValue.contains(L("组", "Group")))
            let checkColumn = table.column(withIdentifier: NSUserInterfaceItemIdentifier("check"))
            XCTAssertGreaterThanOrEqual(checkColumn, 0)
            let trashButton = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }.first {
                $0.title == L("移到废纸篓", "Move to Trash") && !$0.isHiddenOrHasHiddenAncestor
            })
            XCTAssertFalse(trashButton.isEnabled)
            // Both groups retain a copy; actual native checkbox actions invoke
            // the shared table's production rowCheckToggled guard.
            let firstGroup = try XCTUnwrap(controller.spaceAnalysis.viewedDuplicateReport?.groups.first)
            let groupCount = firstGroup.files.count
            for row in 0..<groupCount {
                table.scrollRowToVisible(row)
                table.layoutSubtreeIfNeeded()
                let cell = try XCTUnwrap(table.view(atColumn: checkColumn, row: row, makeIfNecessary: true))
                let checkbox = try XCTUnwrap(cell.subviews.first as? NSButton)
                XCTAssertEqual(checkbox.state, .off)
                checkbox.performClick(nil)
                XCTAssertEqual(checkbox.state, row == groupCount - 1 ? .off : .on)
            }
            XCTAssertTrue(trashButton.isEnabled)
            if let output = ProcessInfo.processInfo.environment["FINDERX_DUPLICATE_CAPTURE_DIR"] {
                try captureDuplicateCategory(window, in: URL(fileURLWithPath: output))
            }
            let before = controller.spaceAnalysis.duplicateScanCount
            controller.openDirectory(root.appendingPathComponent("Photos"))
            let deadline = Date().addingTimeInterval(3)
            while controller.spaceAnalysis.isLoadingCachedReport && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(controller.spaceAnalysis.viewedDuplicateReport?.groups.count, 1)
            XCTAssertEqual(controller.spaceAnalysis.viewedDuplicateReport?.groups.first?.files.count, 2)
            XCTAssertEqual(controller.spaceAnalysis.duplicateScanCount, before)
            XCTAssertEqual(table.numberOfRows, 2)
            XCTAssertFalse(trashButton.isEnabled)
        }
    }

    @MainActor
    private func captureDuplicateCategory(_ window: NSWindow, in directory: URL) throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let frame = NSRect(x: screen.visibleFrame.midX - 550, y: screen.visibleFrame.midY - 350, width: 1100, height: 700)
        guard screen.visibleFrame.contains(frame) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let background = NSPanel(contentRect: frame.insetBy(dx: -12, dy: -12),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        background.isReleasedWhenClosed = false
        background.backgroundColor = NSColor(srgbRed: 0.28, green: 0.44, blue: 0.61, alpha: 1)
        background.isOpaque = true
        background.ignoresMouseEvents = true
        background.hasShadow = false
        background.level = .floating
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.ignoresMouseEvents = true
        window.setFrame(frame, display: true)
        defer { window.orderOut(nil); background.orderOut(nil); background.close(); window.ignoresMouseEvents = false }
        background.orderFrontRegardless()
        window.orderFrontRegardless()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            // Window-only capture: never read or include unrelated desktop windows.
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber),
                                 directory.appendingPathComponent("duplicate-category-\(name).png").path]
            try capture.run(); capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
        }
    }

    @MainActor
    func testIntegratedDuplicateTrashConfirmationRemainderAndRestore() throws {
        for material: AppBackgroundMaterial? in [nil, .frostedGlass, .solid] {
            try verifyIntegratedDuplicateTrashConfirmationRemainderAndRestore(categoryMaterial: material)
        }
    }

    @MainActor
    private func verifyIntegratedDuplicateTrashConfirmationRemainderAndRestore(categoryMaterial: AppBackgroundMaterial?) throws {
        _ = NSApplication.shared
        try fixture { root, policy in
            let a = try file("a.bin", in: root)
            let b = try file("b.bin", in: root)
            let c = try file("c.bin", in: root)
            let fakeTrash = root.appendingPathComponent(".Trash", isDirectory: true)
            try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
            let controller = SpaceCleanupTabViewController(initialURL: root, duplicatePolicy: policy,
                                                            duplicateTrashProvider: { staged in
                let destination = fakeTrash.appendingPathComponent(staged.lastPathComponent)
                try FileManager.default.moveItem(at: staged, to: destination)
                return destination
            }, categoryMaterialOverride: categoryMaterial)
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1100, height: 700))
            defer {
                if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
                controller.stopAllScans(); window.orderOut(nil); window.close()
            }
            controller.setTabActive(true)
            _ = controller.view
            controller.focusEntry(.init(url: a, isDirectory: false, isPackage: false,
                                        modified: Date(), identity: try FileIdentity(a), bytes: 65_536))
            try startAnalysis(controller)
            try selectCategory(.duplicates, in: controller)
            let table = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSTableView }.first {
                !$0.isHiddenOrHasHiddenAncestor && $0.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("check")) != nil
            })
            let first = try XCTUnwrap(controller.spaceAnalysis.viewedDuplicateReport?.groups.first?.files.first?.url)
            let checkColumn = table.column(withIdentifier: NSUserInterfaceItemIdentifier("check"))
            table.scrollRowToVisible(0)
            table.layoutSubtreeIfNeeded()
            let cell = try XCTUnwrap(table.view(atColumn: checkColumn, row: 0, makeIfNecessary: true))
            let checkbox = try XCTUnwrap(cell.subviews.first as? NSButton)
            checkbox.performClick(nil)
            let trash = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }.first {
                !$0.isHiddenOrHasHiddenAncestor && $0.title.hasPrefix(L("移到废纸篓", "Move to Trash"))
            })
            XCTAssertTrue(trash.isEnabled)
            trash.performClick(nil)
            let cancelled = try XCTUnwrap(window.attachedSheet)
            window.endSheet(cancelled, returnCode: .alertSecondButtonReturn)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
            XCTAssertTrue(trash.isEnabled)
            trash.performClick(nil)
            let confirmed = try XCTUnwrap(window.attachedSheet)
            window.endSheet(confirmed, returnCode: .alertFirstButtonReturn)
            let deadline = Date().addingTimeInterval(8)
            while (FileManager.default.fileExists(atPath: first.path) || controller.spaceAnalysis.viewedDuplicateReport?.groups.first?.files.count != 2) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
            XCTAssertEqual(controller.spaceAnalysis.viewedDuplicateReport?.groups.first?.files.count, 2)
            XCTAssertFalse(controller.spaceAnalysis.duplicateStale, "Own confirmed removals must not invalidate remaining verified groups")
            XCTAssertEqual([a,b,c].filter { FileManager.default.fileExists(atPath: $0.path) }.count, 2)
            let restore = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }.first {
                $0.title == L("还原", "Restore") && !$0.isHiddenOrHasHiddenAncestor
            })
            XCTAssertTrue(restore.isEnabled)
            restore.performClick(nil)
            let restoreDeadline = Date().addingTimeInterval(8)
            while (!FileManager.default.fileExists(atPath: first.path) || !controller.spaceAnalysis.duplicateStale) && Date() < restoreDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: c.path))
            XCTAssertTrue(controller.spaceAnalysis.duplicateStale, "Restoring a copy requires refreshed grouping")
            XCTAssertTrue(restore.isHiddenOrHasHiddenAncestor)
        }
    }

    @MainActor
    func testIntegratedDuplicateScopeCancellationAndRescan() throws {
        try fixture { root, policy in
            _ = try file("a.bin", in: root)
            _ = try file("b.bin", in: root)
            let coordinator = PaneSpaceAnalysis(includesDuplicates: true, duplicatePolicy: policy)
            coordinator.scan(root)
            coordinator.stop()
            XCTAssertFalse(coordinator.isScanning)
            XCTAssertNil(coordinator.duplicateReport)
            coordinator.scan(root)
            let deadline = Date().addingTimeInterval(12)
            while (coordinator.isScanning || coordinator.isLoadingCachedReport) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(coordinator.duplicateReport?.state, .complete)
            XCTAssertEqual(coordinator.duplicateReport?.groups.count, 1)
            coordinator.invalidate(containing: root)
            XCTAssertTrue(coordinator.duplicateStale)
            coordinator.leave(root, discard: true)
            XCTAssertNil(coordinator.duplicateReport)
            XCTAssertFalse(coordinator.isScanning)
        }
    }
}

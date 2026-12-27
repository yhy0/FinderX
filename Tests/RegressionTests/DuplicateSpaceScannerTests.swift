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
    func testIdleSpaceAnalysisHeaderOpensNativeReviewWithoutAutomaticRead() throws {
        _ = NSApplication.shared
        try fixture { root, _ in
            let item = try file("synthetic-file.bin", in: root)
            let controller = SpaceCleanupTabViewController(initialURL: root)
            let owner = NSWindow(contentViewController: controller)
            owner.isReleasedWhenClosed = false
            owner.setContentSize(NSSize(width: 1100, height: 700))
            defer {
                if let sheet = owner.attachedSheet { owner.endSheet(sheet) }
                owner.orderOut(nil)
                controller.stopAllScans()
                owner.close()
            }
            _ = controller.view
            controller.focusEntry(.init(url: item, isDirectory: false, isPackage: false,
                                        modified: Date(), identity: try FileIdentity(item), bytes: 65_536))
            owner.contentView?.layoutSubtreeIfNeeded()
            // Discover and click the production header control, rather than
            // constructing the review window directly.
            func find(_ view: NSView) -> NSButton? {
                if let button = view as? NSButton, button.title == L("重复文件", "Duplicates") {
                    return button
                }
                return view.subviews.lazy.compactMap(find).first
            }
            let button = try XCTUnwrap(find(controller.view))
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(button.isEnabled)
            for width: CGFloat in [640, 760, 840, 1100] {
                owner.setContentSize(NSSize(width: width, height: 700))
                owner.contentView?.layoutSubtreeIfNeeded()
                controller.viewDidLayout()
                owner.contentView?.layoutSubtreeIfNeeded()
                let frame = button.convert(button.bounds, to: controller.view)
                XCTAssertGreaterThanOrEqual(frame.minX, -1, "duplicate entry @ \(width)")
                XCTAssertLessThanOrEqual(frame.maxX, controller.view.bounds.maxX + 1, "duplicate entry @ \(width)")
                XCTAssertGreaterThanOrEqual(frame.width, 36)
                XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
                XCTAssertEqual(button.title, L("重复文件", "Duplicates"))
                guard let header = button.superview as? NSStackView else { XCTFail("Missing header"); continue }
                for sibling in header.arrangedSubviews where !sibling.isHidden {
                    let rect = sibling.convert(sibling.bounds, to: controller.view)
                    XCTAssertGreaterThanOrEqual(rect.minX, -1, "header row @ \(width)")
                    XCTAssertLessThanOrEqual(rect.maxX, controller.view.bounds.maxX + 1, "header row @ \(width)")
                }
            }
            XCTAssertFalse(controller.spaceAnalysis.isScanning)
            button.performClick(nil)
            let deadline = Date().addingTimeInterval(2)
            while owner.attachedSheet == nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            let sheet = try XCTUnwrap(owner.attachedSheet)
            XCTAssertEqual(sheet.title, L("重复文件", "Duplicate Files"))
            XCTAssertFalse(controller.spaceAnalysis.isScanning)
            // The sheet is opt-in: opening it alone does not walk user files.
            owner.endSheet(sheet)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    @MainActor
    func testNativeSheetScansRealFixtureAndDisallowsLastCopySelection() throws {
        _ = NSApplication.shared
        try fixture { root, policy in
            _ = try file("Synthetic travel archive with a long file name for truncation testing.bin", in: root.appendingPathComponent("A very long synthetic folder path/Photos from holiday"))
            _ = try file("copy.bin", in: root.appendingPathComponent("Archive/2026"))
            _ = try file("third.bin", in: root.appendingPathComponent("Downloads"))
            _ = try file("video-one.mov", in: root.appendingPathComponent("Movies"), data: Data(repeating: 0x51, count: 128 * 1024))
            _ = try file("video-duplicate.mov", in: root, data: Data(repeating: 0x51, count: 128 * 1024))
            let controller = DuplicateSpaceReviewController(directory: root, policy: policy,
                                                         onRemoved: { _,_,_ in XCTFail("No actual cleanup") },
                                                         onRestored: { _ in XCTFail("No actual restore") })
            controller.testingScan()
            let deadline = Date().addingTimeInterval(8)
            while controller.testingBusy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertFalse(controller.testingBusy)
            XCTAssertEqual(controller.testingRowCount, 7)
            XCTAssertEqual(controller.testingSelectedCount, 0)
            XCTAssertFalse(controller.testingTrashEnabled)
            // The first group sorts by logical size (ties deterministic). It
            // has 2 or 3 copies. Attempt each row; at least 1 must remain.
            controller.testingToggleRow(1)
            controller.testingToggleRow(2)
            let afterTwo = controller.testingSelectedCount
            XCTAssertEqual(afterTwo, 2)
            controller.testingToggleRow(3) // this would remove the last copy
            XCTAssertEqual(controller.testingSelectedCount, 2)
            XCTAssertTrue(controller.testingTrashEnabled)

            #if DEBUG
            if let directory = ProcessInfo.processInfo.environment["FINDERX_DUPLICATE_CAPTURE_DIR"],
               let window = controller.window {
                let destination = URL(fileURLWithPath: directory)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                let screen = try XCTUnwrap(NSScreen.screens.first)
                let bounds = screen.frame
                let frame = NSRect(x: round(bounds.midX - window.frame.width / 2),
                                   y: round(bounds.midY - window.frame.height / 2),
                                   width: window.frame.width, height: window.frame.height)
                let crop = frame.insetBy(dx: -4, dy: -4)
                guard bounds.contains(crop) else { throw XCTSkip("Controlled capture cannot fit on this display") }
                let under = NSPanel(contentRect: frame.insetBy(dx: -16, dy: -16),
                                    styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
                under.isReleasedWhenClosed = false
                let backdrop = NSView(frame: under.contentView!.bounds)
                backdrop.wantsLayer = true
                let gradient = CAGradientLayer()
                gradient.frame = backdrop.bounds
                gradient.colors = [NSColor(srgbRed: 0.20, green: 0.42, blue: 0.65, alpha: 1).cgColor,
                                   NSColor(srgbRed: 0.73, green: 0.82, blue: 0.78, alpha: 1).cgColor,
                                   NSColor(srgbRed: 0.85, green: 0.73, blue: 0.60, alpha: 1).cgColor]
                backdrop.layer?.addSublayer(gradient)
                under.contentView = backdrop
                under.isOpaque = true
                under.hasShadow = false
                under.ignoresMouseEvents = true
                under.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                under.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 6)
                window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 7)
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                window.setFrame(frame, display: true)
                defer { window.orderOut(nil); under.orderOut(nil); under.close() }
                under.orderFrontRegardless()
                window.orderFrontRegardless()
                for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    window.appearance = NSAppearance(named: appearance)
                    window.contentView?.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    let region = "\(Int(crop.minX)),\(Int(bounds.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
                    capture.arguments = ["-x", "-R", region, destination.appendingPathComponent("duplicate-review-\(name).png").path]
                    try capture.run(); capture.waitUntilExit()
                    XCTAssertEqual(capture.terminationStatus, 0)
                }
            }
            #endif
        }
    }
}

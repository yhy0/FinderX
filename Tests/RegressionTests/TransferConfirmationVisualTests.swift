import AppKit
import XCTest
@testable import FinderX

#if DEBUG
final class TransferConfirmationVisualTests: XCTestCase {
    private final class Recorder: NSObject {
        var actions: [String] = []
        @objc func record(_ sender: NSButton) { actions.append(sender.title) }
    }

    @MainActor private func descendants(_ view: NSView) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        return [view] + view.subviews.flatMap(descendants)
    }

    @MainActor private func withLanguages(_ body: (AppLanguage) throws -> Void) rethrows {
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer { defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain) }
        for lang in AppLanguage.allCases {
            var current = original
            current[AppSettingsKey.language.storageKey] = lang.rawValue
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(current, forName: domain)
            try body(lang)
        }
    }

    @MainActor private func capture(_ root: NSView, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["FINDERX_MODAL_CAPTURE_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name + ".png"))
    }

    @MainActor private func assertContained(_ control: NSView, in root: NSView, _ context: String) {
        let rect = control.convert(control.bounds, to: root)
        XCTAssertGreaterThan(rect.width, 0, context)
        XCTAssertGreaterThan(rect.height, 0, context)
        XCTAssertGreaterThanOrEqual(rect.minX, -2, context)
        XCTAssertLessThanOrEqual(rect.maxX, root.bounds.maxX + 2, context)
        XCTAssertGreaterThanOrEqual(rect.minY, -2, context)
        XCTAssertLessThanOrEqual(rect.maxY, root.bounds.maxY + 2, context)
    }

    @MainActor private func event(_ string: String, key: UInt16, window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: string,
                         charactersIgnoringModifiers: string, isARepeat: false, keyCode: key)!
    }

    @MainActor
    func testPermanentRemovalAndTransferConflictNativeConfirmations() throws {
        _ = NSApplication.shared
        let name = "项目归档_" + String(repeating: "Long-project-2026_", count: 9) + "最终版.txt"
        let folder = URL(fileURLWithPath: "/synthetic/" + name, isDirectory: true)
        let conflict = FileConflict(source: folder.appendingPathComponent("source.txt"),
                                    destination: folder.appendingPathComponent(name))
        try withLanguages { lang in
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                let cases: [(String, NSAlert)] = [
                    ("permanent-single", AlertPresenter.permanentRemovalAlert(names: [name])),
                    ("permanent-multiple", AlertPresenter.permanentRemovalAlert(names: [name, "synthetic-2"])),
                    ("transfer-conflict", TransferWindowController.conflictAlert(conflict))
                ]
                for (kind, alert) in cases {
                    // System NSAlert chooses its own width; the identical
                    // sheet content is used over all resizable owner windows.
                    alert.window.appearance = NSAppearance(named: appearance)
                    alert.layout()
                    let root = try XCTUnwrap(alert.window.contentView)
                    root.layoutSubtreeIfNeeded()
                    let context = "\(kind) \(lang.rawValue) \(appearance.rawValue)"
                    XCTAssertLessThanOrEqual(root.bounds.width, 720, context)
                    for button in alert.buttons {
                        assertContained(button, in: root, context + " " + button.title)
                        XCTAssertGreaterThanOrEqual(button.bounds.width + 2, button.intrinsicContentSize.width, context)
                    }
                    let recorder = Recorder()
                    for button in alert.buttons {
                        button.target = recorder
                        button.action = #selector(Recorder.record(_:))
                    }
                    let returnKey = event("\r", key: 36, window: alert.window)
                    let escape = event("\u{1b}", key: 53, window: alert.window)
                    if kind.hasPrefix("permanent") {
                        XCTAssertTrue(alert.buttons[0].hasDestructiveAction, context)
                        XCTAssertFalse(alert.window.performKeyEquivalent(with: returnKey), context)
                        XCTAssertTrue(recorder.actions.isEmpty, context)
                        XCTAssertTrue(alert.window.performKeyEquivalent(with: escape), context)
                        XCTAssertEqual(recorder.actions, [alert.buttons[1].title], context)
                        alert.buttons[0].performClick(nil)
                        XCTAssertEqual(recorder.actions.last, alert.buttons[0].title, context)
                        XCTAssertTrue(alert.informativeText.contains(lang == .en ? "undo" : "不可撤销"), context)
                        if kind == "permanent-single" { XCTAssertTrue(alert.informativeText.contains(name), context) }
                    } else {
                        XCTAssertTrue(alert.buttons[1].hasDestructiveAction, context)
                        XCTAssertTrue(alert.window.performKeyEquivalent(with: returnKey), context)
                        XCTAssertEqual(recorder.actions, [alert.buttons[0].title], context)
                        XCTAssertTrue(alert.window.performKeyEquivalent(with: escape), context)
                        XCTAssertEqual(recorder.actions.last, alert.buttons[3].title, context)
                        XCTAssertNotNil(alert.suppressionButton, context)
                        XCTAssertTrue(alert.informativeText.contains(name), context)
                    }
                    DesignSystemComplianceAudit.record(root,context:"confirm-\(context)")
                    print("MODAL_CONFIRM \(context) size=\(root.bounds.size)")
                    try capture(root, "\(kind)-\(lang.rawValue)-\(appearance.rawValue)")
                }
            }
        }
    }

    @MainActor
    func testTransferRealPanelNarrowWideProgressCancelPartialAndRecovery() throws {
        _ = NSApplication.shared
        let long = "项目归档_" + String(repeating: "Long-project-2026_", count: 9) + "最终版.txt"
        let urls = (0..<4).map { URL(fileURLWithPath: "/synthetic/file-\($0)") }
        let destination = URL(fileURLWithPath: "/synthetic/" + long, isDirectory: true)
        let request = FileTransferRequest(urls: urls, destination: destination, copy: true)
        try withLanguages { lang in
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                for (width, height) in [(380.0, 200.0), (460, 270), (760, 520)] {
                    let panel = TransferWindowController()
                    let win = try XCTUnwrap(panel.window)
                    defer { win.close() }
                    win.appearance = NSAppearance(named: appearance)
                    win.setFrame(NSRect(origin: win.frame.origin, size: NSSize(width: width, height: height)), display: false)
                    let row = TransferWindowController.Row(request: request, publishesProgressHUD: false)
                    panel.installLayoutFixture(row)
                    let root = try XCTUnwrap(win.contentView)
                    let scroll = try XCTUnwrap(descendants(root).compactMap { $0 as? NSScrollView }.first)
                    let doc = try XCTUnwrap(scroll.documentView)
                    let context = "\(lang.rawValue) \(appearance.rawValue) \(width)x\(height)"
                    @MainActor func check(_ stage: String) throws {
                        for _ in 0..<3 { root.layoutSubtreeIfNeeded(); scroll.tile(); doc.layoutSubtreeIfNeeded() }
                        XCTAssertLessThanOrEqual(doc.bounds.width, scroll.contentView.bounds.width + 2, context + stage)
                        XCTAssertEqual(win.frame.width, width, accuracy: 1, context + stage)
                        XCTAssertEqual(win.frame.height, height, accuracy: 1, context + stage)
                        XCTAssertEqual(root.bounds.height, win.contentRect(forFrameRect: win.frame).height, accuracy: 1, context + stage)
                        assertContained(row, in: doc, context + stage)
                        for control in descendants(row).compactMap({ $0 as? NSControl }) {
                            assertContained(control, in: row, context + stage)
                        }
                        if !row.cancel.isHidden {
                            XCTAssertGreaterThanOrEqual(row.cancel.bounds.width + 2, row.cancel.intrinsicContentSize.width, context)
                        }
                        let detail = row.detail
                        let required = detail.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: detail.bounds.width, height: 4000)).height ?? 0
                        XCTAssertGreaterThanOrEqual(detail.bounds.height + 3, required, context + stage + " wraps")
                        DesignSystemComplianceAudit.record(root,context:"transfer-\(context)-\(stage)")
                        print("MODAL_TRANSFER \(context) \(stage) row=\(row.bounds.size) detail=\(detail.bounds.size) required=\(required) viewport=\(scroll.contentView.bounds.size)")
                        try capture(root, "transfer-\(lang.rawValue)-\(appearance.rawValue)-\(Int(width))-\(stage)")
                    }
                    try check("queued")
                    row.update(FileTransferProgress(processed: 2, currentFile: long, bytes: 2_000_000, totalBytes: 4_000_000))
                    XCTAssertTrue(row.detail.stringValue.contains("2/4"))
                    try check("progress")
                    row.cancel.performClick(nil)
                    XCTAssertTrue(row.control.isCancelled)
                    XCTAssertFalse(row.cancel.isEnabled)
                    try check("cancelling")
                    let report = FileTransferReport(destinations: [urls[0]], skipped: [urls[1]], cleanupWarnings: ["Recovery warning: " + long])
                    let error = FileTransferFailure(report: report, pendingSources: Array(urls.dropFirst(2)),
                                                    failedSource: urls[2], destination: destination, copy: true,
                                                    cause: CocoaError(.userCancelled))
                    let result: Result<FileTransferReport, Error> = .failure(error)
                    row.finish(result, outcome: TransferOutcome(requested: request.urls.count, result: result))
                    XCTAssertTrue(row.finished)
                    XCTAssertTrue(row.cancel.isHidden)
                    XCTAssertTrue(row.detail.stringValue.contains("1/4"))
                    XCTAssertTrue(row.detail.stringValue.contains("Recovery warning"))
                    let receipt = row.detail.attributedStringValue
                    let resolvedAppearance = try XCTUnwrap(NSAppearance(named: appearance))
                    resolvedAppearance.performAsCurrentDrawingAppearance {
                        let surface = NSColor(calibratedWhite: appearance == .darkAqua ? 0.15 : 0.96, alpha: 1)
                        for position in [0, receipt.length - 1] {
                            guard let ink = receipt.attribute(.foregroundColor, at: position, effectiveRange: nil) as? NSColor else {
                                XCTFail("Receipt text missing colour"); continue
                            }
                            let x = LiquidGlassTokens.DockActivitySurface.luminance(ink)
                            let y = LiquidGlassTokens.DockActivitySurface.luminance(surface)
                            let ratio = (max(x, y) + 0.05) / (min(x, y) + 0.05)
                            XCTAssertGreaterThanOrEqual(ratio, 4.5, context + " receipt text contrast")
                        }
                    }
                    try check("cancelled")
                    let recovery = TransferWindowController.Row(request: request, publishesProgressHUD: false)
                    panel.installLayoutFixture(recovery)
                    recovery.update(FileTransferProgress(processed: 0, currentFile: "retry.txt"))
                    root.layoutSubtreeIfNeeded()
                    XCTAssertFalse(recovery.control.isCancelled)
                    XCTAssertTrue(recovery.cancel.isEnabled)
                    XCTAssertTrue(row.finished)
                    let short = win.contentMinSize.height
                    let normal = win.contentRect(forFrameRect: win.frame).height
                    for viewportHeight in [normal + 140, short, normal] {
                        win.setContentSize(NSSize(width: width, height: viewportHeight))
                        for _ in 0..<3 { root.layoutSubtreeIfNeeded(); scroll.tile(); doc.layoutSubtreeIfNeeded() }
                        XCTAssertEqual(root.bounds.height, viewportHeight, accuracy: 1, context + " resize recovery")
                        XCTAssertGreaterThan(scroll.contentSize.height, 0, context)
                        recovery.cancel.scrollToVisible(recovery.cancel.bounds)
                        XCTAssertTrue(scroll.documentVisibleRect.insetBy(dx: -3, dy: -3).contains(recovery.cancel.convert(recovery.cancel.bounds, to: doc)), context + " Cancel reachable")
                        XCTAssertTrue(recovery.cancel.isEnabled)
                    }
                    print("TRANSFER_HEIGHT_RECOVERY \(context)")
                }
            }
        }
    }
    @MainActor
    func testProgressTickDoesNotRelayoutUnchangedRowGeometry() throws {
        _ = NSApplication.shared
        let request = FileTransferRequest(urls: [URL(fileURLWithPath: "/synthetic/item")],
                                          destination: URL(fileURLWithPath: "/synthetic/output"), copy: true)
        let panel = TransferWindowController()
        let win = try XCTUnwrap(panel.window)
        defer { win.close() }
        win.setFrame(NSRect(origin: win.frame.origin, size: NSSize(width: 380, height: 200)), display: false)
        for _ in 0..<20 {
            let prior = TransferWindowController.Row(request: request, publishesProgressHUD: false)
            panel.installLayoutFixture(prior)
            let report = FileTransferReport(destinations: request.urls)
            let result: Result<FileTransferReport, Error> = .success(report)
            prior.finish(result, outcome: TransferOutcome(requested: 1, result: result))
        }
        let row = TransferWindowController.Row(request: request, publishesProgressHUD: false)
        panel.installLayoutFixture(row)
        win.contentView?.layoutSubtreeIfNeeded()
        row.update(.init(processed: 0, currentFile: "item", bytes: 1_000, totalBytes: 10_000))
        let before = panel.layoutPassesForFixture
        var times: [Double] = []
        for i in 1...60 {
            let start = ProcessInfo.processInfo.systemUptime
            row.update(.init(processed: 0, currentFile: "item", bytes: Int64(1_000 + i), totalBytes: 10_000))
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        XCTAssertEqual(panel.layoutPassesForFixture, before, "Same line count must not reflow all retained transfer rows")
        row.update(.init(processed: 0, currentFile: String(repeating: "Long-file-", count: 20), bytes: 2_000, totalBytes: 10_000))
        XCTAssertGreaterThan(panel.layoutPassesForFixture, before, "Growing text still reflows")
        let enlarged = panel.layoutPassesForFixture
        row.update(.init(processed: 0, currentFile: "item", bytes: 3_000, totalBytes: 10_000))
        XCTAssertGreaterThan(panel.layoutPassesForFixture, enlarged, "Recovery to shorter text still reflows")
        print("TRANSFER_PROGRESS_QA stableTicks=60 p95Ms=\(times.sorted()[56]) maxMs=\(times.max() ?? 0)")
    }

}
#endif

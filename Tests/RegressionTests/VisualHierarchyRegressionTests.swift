import AppKit
import XCTest
@testable import FinderX

#if DEBUG
@MainActor
final class VisualHierarchyRegressionTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func withAppearanceDefaults(_ body: (AppLanguage) throws -> Void) rethrows {
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer { defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain) }
        for language in [AppLanguage.zhHans, .en] {
            var values = original
            values[AppSettingsKey.language.storageKey] = language.rawValue
            values[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
            values["FinderX.SpaceCleanupSectionIndex"] = 2
            defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(values, forName: domain)
            try body(language)
        }
    }

    private func capture(_ view: NSView, name: String, appearance: NSAppearance.Name) throws {
        guard let dir = ProcessInfo.processInfo.environment["FINDERX_HIERARCHY_CAPTURE_DIR"] else { return }
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let captured = NSImage(size: view.bounds.size)
        captured.addRepresentation(rep)
        // The offscreen bitmap may contain alpha; use a controlled neutral
        // substrate rather than interpreting transparent pixels as black.
        let composite = NSImage(size: view.bounds.size)
        composite.lockFocus()
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(rect: NSRect(origin: .zero, size: view.bounds.size)).fill()
        }
        captured.draw(in: NSRect(origin: .zero, size: view.bounds.size))
        composite.unlockFocus()
        if let tiff = composite.tiffRepresentation, let image = NSBitmapImageRep(data: tiff),
           let data = image.representation(using: .png, properties: [:]) {
            try data.write(to: folder.appendingPathComponent(name + ".png"))
        }
    }

    private func settle(_ view: NSView) {
        for _ in 0..<4 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
    }

    private func verifyStrip(_ strip: GroupedMetricStrip, count: Int, context: String) throws {
        XCTAssertEqual(strip.metricCells.count, count, context)
        let cells = strip.metricCells
        let frames = cells.map { $0.convert($0.bounds, to: strip) }
        XCTAssertGreaterThan(frames[0].width, frames[1].width, context)
        for (i, frame) in frames.enumerated() {
            XCTAssertTrue(strip.bounds.insetBy(dx: -1, dy: -1).contains(frame), context)
            for other in frames.dropFirst(i + 1) { XCTAssertTrue(frame.intersection(other).isEmpty, context) }
        }
        let primary = try XCTUnwrap(descendants(cells[0]).compactMap { $0 as? RollingNumberLabel }.first)
        let secondary = try XCTUnwrap(descendants(cells[1]).compactMap { $0 as? RollingNumberLabel }.first)
        XCTAssertGreaterThan(primary.font.pointSize, secondary.font.pointSize, context)
        XCTAssertFalse(primary.usesCompactTextForFixture, "Primary KPI must fit at supported widths: " + context)
        for cell in cells {
            for label in descendants(cell).compactMap({ $0 as? RollingNumberLabel }) {
                XCTAssertEqual(label.accessibilityValue() as? String, label.stringValue, context)
                XCTAssertNotNil(label.toolTip, context)
            }
        }
    }

    func testSystemStatusPreservesIndependentCardsAndMotionSurfaces() throws {
        _ = NSApplication.shared
        try withAppearanceDefaults { language in
            let dashboard = SystemStatusDashboardView(frame: .zero)
            let owner = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1267, height: 760),
                                 styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            owner.isReleasedWhenClosed = false
            owner.contentView = dashboard
            defer { dashboard.stopMonitoring(); owner.orderOut(nil); owner.close() }
            dashboard.renderMotionFixture(OverallSpacingAuditTests.representativeStatusSnapshot())
            let identities = dashboard.metricCardsForLayoutFixture.map(ObjectIdentifier.init)
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                owner.appearance = NSAppearance(named: appearance)
                for width: CGFloat in [1267, 620, 1267] {
                    owner.setContentSize(NSSize(width: width, height: 760))
                    settle(dashboard)
                    let cards = dashboard.metricCardsForLayoutFixture
                    let doc = dashboard.metricGridForLayoutFixture
                    XCTAssertEqual(cards.count, 8)
                    XCTAssertEqual(cards.map(ObjectIdentifier.init), identities)
                    for card in cards {
                        XCTAssertTrue(card.superview === doc)
                        XCTAssertEqual(card.layer?.borderWidth, 1)
                        XCTAssertTrue(descendants(card).contains { $0 is BorderFlowLightView })
                    }
                    for index in [4, 5, 7] { XCTAssertFalse(cards[index].gestureRecognizers.isEmpty) }
                    XCTAssertEqual(doc.bounds.height, width == 620 ? 564 : 276, accuracy: 1)
                    XCTAssertEqual(dashboard.motionFixtureRowCount, 12)
                    if language == .zhHans {
                        try capture(dashboard, name: "status-original-\(Int(width))-\(appearance.rawValue)", appearance: appearance)
                    }
                }
            }
        }
    }

    func testSpaceAnalysisActualScanUsesWeightedSummary() throws {
        _ = NSApplication.shared
        try withAppearanceDefaults { language in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXHierarchy-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            for (name, size) in [("Video.mov", 3_145_728), ("Archive.zip", 1_572_864), ("Report.pdf", 786_432), ("Notes.txt", 65_536)] {
                try Data(repeating: UInt8(size % 251), count: size).write(to: root.appendingPathComponent(name))
            }
            let controller = SpaceCleanupTabViewController(initialURL: root, duplicatePolicy: DuplicateSpacePolicy(home: root))
            let owner = NSWindow(contentViewController: controller)
            owner.isReleasedWhenClosed = false
            defer { controller.stopAllScans(); owner.orderOut(nil); owner.close() }
            owner.setContentSize(NSSize(width: 1267, height: 760))
            controller.setTabActive(true)
            settle(controller.view)
            let button = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }.first {
                $0.title == L("开始分析空间", "Start Space Analysis") && !$0.isHiddenOrHasHiddenAncestor
            })
            button.performClick(nil)
            let deadline = Date().addingTimeInterval(12)
            while (controller.spaceAnalysis.isScanning || controller.spaceAnalysis.isLoadingCachedReport) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertNotNil(controller.spaceAnalysis.report)
            let strip = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? GroupedMetricStrip }.first { !$0.isHiddenOrHasHiddenAncestor })
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                owner.appearance = NSAppearance(named: appearance)
                for width: CGFloat in [1267, 652] {
                    owner.setContentSize(NSSize(width: width, height: 760))
                    settle(controller.view); controller.viewDidLayout(); settle(controller.view)
                    // Native window may have negotiated its pre-reflow size;
                    // verify the actual narrow content area once the secondary
                    // selector has moved into its own row.
                    owner.setContentSize(NSSize(width: width, height: 760))
                    settle(controller.view); controller.viewDidLayout(); settle(controller.view)
                    print("HIERARCHY_SPACE requested=\(width) actual=\(controller.view.bounds.width)")
                    XCTAssertEqual(controller.view.bounds.width, width, accuracy: 1)
                    try verifyStrip(strip, count: 4, context: "\(language.rawValue) \(appearance.rawValue) \(width)")
                    if language == .zhHans {
                        try capture(controller.view, name: "space-\(Int(width))-\(appearance.rawValue)", appearance: appearance)
                    }
                }
            }
        }
    }

    func testJunkCleanupGroupedSummaryPreservesSelectionAndActions() throws {
        _ = NSApplication.shared
        try withAppearanceDefaults { language in
            let item = JunkItem(id: "synthetic-safe", category: .developerCaches, name: "Synthetic SDK Cache",
                                detail: "Fixture only", url: URL(fileURLWithPath: "/__FinderXHierarchy__/cache"),
                                bytes: 2_448_000_000, fileCount: 90, safety: .safe,
                                defaultSelected: true, emptiesContentsDirectly: false, modified: nil)
            let view = JunkCleanupView(frame: NSRect(x: 0, y: 0, width: 1267, height: 760))
            let owner = NSWindow(contentRect: view.bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            owner.isReleasedWhenClosed = false
            owner.contentView = view
            defer { owner.orderOut(nil); owner.close() }
            view.installCLIPreviewFixture([item])
            view.updateVolumeCapacity(.init(totalBytes: 1_000_000_000_000, availableBytes: 138_000_000_000, immediatelyAvailableBytes: 15_000_000_000))
            let cards = view.testKPICards
            let row = view.testKPIRowView
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                owner.appearance = NSAppearance(named: appearance)
                for width: CGFloat in [1267, 620] {
                    owner.setContentSize(NSSize(width: width, height: 760)); settle(view)
                    XCTAssertEqual(cards.count, 3)
                    let frames = cards.map { $0.convert($0.bounds, to: row) }
                    XCTAssertGreaterThan(frames[0].width, frames[1].width)
                    for (i, card) in cards.enumerated() {
                        XCTAssertEqual(card.layer?.borderWidth, 1)
                        XCTAssertTrue(descendants(card).contains { $0 is BorderFlowLightView })
                        XCTAssertTrue(row.bounds.insetBy(dx: -1, dy: -1).contains(frames[i]))
                        for field in descendants(card).compactMap({ $0 as? NSTextField }) {
                            let fieldFrame = field.convert(field.bounds, to: card)
                            XCTAssertTrue(card.bounds.insetBy(dx: -1, dy: -1).contains(fieldFrame))
                            XCTAssertGreaterThanOrEqual(fieldFrame.height, field.intrinsicContentSize.height - 1)
                        }
                        for other in frames.dropFirst(i + 1) {
                            XCTAssertTrue(frames[i].intersection(other).isEmpty)
                        }
                    }
                    XCTAssertLessThanOrEqual(row.bounds.height, 116)
                    XCTAssertEqual(view.testCLISelectedIDs, [item.id])
                    XCTAssertTrue(view.testCLICleanEnabled)
                    if language == .zhHans {
                        try capture(view, name: "junk-\(Int(width))-\(appearance.rawValue)", appearance: appearance)
                    }
                }
            }
        }
    }

    func testQuotaRowsUseOneHeroAndNativeExpansionWithoutRefresh() throws {
        _ = NSApplication.shared
        try withAppearanceDefaults { language in
            let date = Date()
            let windows: [LLMQuotaWindow] = [
                .init(title: L("5小时窗口", "5h Window"), usedFraction: 0.42, valueText: "58%", resetDate: date.addingTimeInterval(3600)),
                .init(title: L("每周额度", "Weekly"), usedFraction: 0.75, valueText: "25%", resetDate: date.addingTimeInterval(86400))
            ]
            let bundle = LLMQuotaBundle(providers: [
                .init(provider: .claude, status: .active, planBadge: "Local", windows: windows, detailLine: "Verified local sample", sourceLabel: "Fixture", updatedAt: date,
                      tokenUsage7d: .init(inputTokens: 1_200_000, outputTokens: 300_000, cacheReadTokens: 500_000, cacheWriteTokens: 0, estimatedCostUSD: 4.5)),
                .init(provider: .codex, status: .active, planBadge: "Official", windows: windows, detailLine: "Sample only", sourceLabel: "Fixture", updatedAt: date,
                      tokenUsage7d: .init(inputTokens: 8_000_000, outputTokens: 500_000, cacheReadTokens: 90_000_000, cacheWriteTokens: 0, estimatedCostUSD: nil)),
                .init(provider: .gemini, status: .active, planBadge: "CLI", windows: [], detailLine: "Usage unavailable", sourceLabel: "Fixture", updatedAt: date)
            ], updatedAt: date, isRefreshing: false)
            let panel = ProductivityWidgetPanel()
            defer { panel.stopAndClose(); panel.close() }
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                panel.appearance = NSAppearance(named: appearance)
                for width: CGFloat in [308, 380] {
                    panel.renderQuotaLayoutFixture(bundle, width: width)
                    let root = panel.widgetContentView
                    settle(root)
                    let rows = panel.quotaRowsForLayoutFixture
                    XCTAssertEqual(rows.count, 3)
                    XCTAssertGreaterThanOrEqual(panel.quotaHeroForLayoutFixture.font.pointSize, 20)
                    XCTAssertFalse(panel.quotaHeroForLayoutFixture.usesCompactTextForFixture)
                    var trailingChevronX: [CGFloat] = []
                    for row in rows {
                        XCTAssertTrue(row.isAccessibilityElement())
                        XCTAssertEqual(row.layer?.backgroundColor?.alpha ?? 1, 0, accuracy: 0.01)
                        XCTAssertTrue(root.bounds.insetBy(dx: -1, dy: -1).contains(row.convert(row.bounds, to: root)))
                        let images = descendants(row).compactMap { $0 as? NSImageView }
                        if let chevron = images.last { trailingChevronX.append(chevron.convert(chevron.bounds, to: root).midX) }
                    }
                    XCTAssertEqual(trailingChevronX.count, 3)
                    if let lo = trailingChevronX.min(), let hi = trailingChevronX.max() { XCTAssertLessThanOrEqual(hi-lo, 2) }
                    let h = panel.frame.height
                    XCTAssertTrue(rows[0].accessibilityPerformPress())
                    settle(root)
                    XCTAssertGreaterThan(panel.frame.height, h + 10)
                    XCTAssertTrue(panel.quotaRowsForLayoutFixture[0].accessibilityPerformPress())
                    settle(root)
                    XCTAssertEqual(panel.frame.height, h, accuracy: 3)
                    if language == .zhHans {
                        try capture(root, name: "quota-\(Int(width))-\(appearance.rawValue)", appearance: appearance)
                    }
                }
            }
        }
    }
}
#endif

import AppKit
import XCTest
@testable import FinderX

#if DEBUG
final class JunkResponsiveLayoutTests: XCTestCase {
    @MainActor
    func testNativeLandingWrapsCategoriesAndKeepsScanReachableWhenResized() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }

        for language in AppLanguage.allCases {
            var overrides = original
            overrides[AppSettingsKey.language.storageKey] = language.rawValue
            overrides[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(overrides, forName: domain)
            let view = JunkCleanupView(frame: NSRect(x: 0, y: 0, width: 1267, height: 700))
            let window = NSWindow(contentRect: view.bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.orderOut(nil); window.close() }
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                var wideRows = 0
                for (width, height): (CGFloat, CGFloat) in [(1267,700), (620,420), (830,620), (1267,700)] {
                    resize(window, view, width: width, height: height)
                    let context = "\(language.rawValue) \(appearance.rawValue) \(width)x\(height)"
                    XCTAssertEqual(window.frame.width, width, accuracy: 1, context)
                    XCTAssertEqual(view.bounds.width, width, accuracy: 1, context)
                    XCTAssertLessThanOrEqual(view.fittingSize.width, 620, context)
                    let scroll = view.testResponsiveLandingScroll
                    let document = try XCTUnwrap(scroll.documentView)
                    XCTAssertEqual(document.bounds.width, scroll.contentSize.width, accuracy: 1, context)
                    XCTAssertFalse(scroll.hasHorizontalScroller, context)
                    XCTAssertGreaterThanOrEqual(document.bounds.height, scroll.contentSize.height - 1, context)
                    let stack = try XCTUnwrap(view.testResponsiveLandingStack)
                    XCTAssertTrue(document.bounds.insetBy(dx: -2, dy: -2).contains(stack.convert(stack.bounds, to: document)), context)
                    XCTAssertEqual(view.testResponsivePills.count, JunkCategory.allCases.count)
                    for pill in view.testResponsivePills {
                        let host = try XCTUnwrap(pill.superview)
                        XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(pill.frame), context)
                        for other in view.testResponsivePills where other !== pill {
                            XCTAssertTrue(pill.frame.intersection(other.frame).isEmpty, context)
                        }
                    }
                    let buttons = descendants(stack).compactMap { $0 as? NSButton }
                    let scan = try XCTUnwrap(buttons.first { $0.title == L("开始智能扫描", "Start Smart Scan") })
                    XCTAssertTrue(scan.isEnabled, context)
                    XCTAssertTrue(document.bounds.insetBy(dx: -1, dy: -1).contains(scan.convert(scan.bounds, to: document)), context)
                    if width == 1267 {
                        XCTAssertEqual(view.testResponsiveCategoryRows, 2, context)
                        wideRows = view.testResponsiveCategoryRows
                    } else if width == 620 {
                        XCTAssertGreaterThanOrEqual(view.testResponsiveCategoryRows, wideRows, context)
                        // Vertical scrolling is allowed when the original
                        // centered landing does not fit a short window.
                        XCTAssertTrue(scroll.hasVerticalScroller, context)
                    }
                }
            }
        }
    }

    @MainActor
    func testNativeResultsWrapActionsAndPreserveSelectionCancelAndRecovery() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let syntheticPath = URL(fileURLWithPath: "/__FinderX_LayoutFixture__/Cache")
        let safe = JunkItem(id: "synthetic-safe", category: .developerCaches, name: "A very long synthetic cache directory",
                            detail: "Synthetic only", url: syntheticPath, bytes: 151_482_368, fileCount: 50,
                            safety: .safe, defaultSelected: true, emptiesContentsDirectly: false, modified: nil)
        let preview = JunkItem(id: "synthetic-read-only", category: .developerCaches, name: "Read-only preview",
                               detail: "Never selectable", url: syntheticPath, bytes: 1024, fileCount: 1,
                               safety: .review, defaultSelected: true, emptiesContentsDirectly: false, modified: nil,
                               isPreviewOnly: true)
        for language in AppLanguage.allCases {
            var overrides = original
            overrides[AppSettingsKey.language.storageKey] = language.rawValue
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(overrides, forName: domain)
            let view = JunkCleanupView(frame: NSRect(x:0,y:0,width:1267,height:700))
            let window = NSWindow(contentRect:view.bounds,styleMask:[.titled,.resizable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.orderOut(nil); window.close() }
            view.installCLIPreviewFixture([safe,preview])
            XCTAssertEqual(view.testCLISelectedIDs, [safe.id])
            let cleanButton = view.testResponsiveCleanButton

            for width: CGFloat in [1267, 620, 830, 1267] {
                resize(window, view, width: width, height: 620)
                XCTAssertEqual(view.bounds.width, width, accuracy:1)
                XCTAssertLessThanOrEqual(view.fittingSize.width, 620)
                try assertActions(in: view)
                XCTAssertTrue(cleanButton === view.testResponsiveCleanButton)
                XCTAssertTrue(cleanButton.isEnabled)
                XCTAssertEqual(view.testCLISelectedIDs, [safe.id])
                if width == 620 {
                    XCTAssertGreaterThanOrEqual(view.testResponsiveActionRows, 2)
                    XCTAssertGreaterThanOrEqual(view.testResponsiveDetailWidth, 380)
                }
                let tables = [(view.testCLIOutline as NSTableView, view.testResponsiveDetailClipWidth),
                              (view.testResponsiveCategoryTable, view.testResponsiveCategoryClipWidth)]
                for (table, clip) in tables {
                    let width = table.tableColumns.reduce(CGFloat(0)) { $0+$1.width }
                    XCTAssertLessThanOrEqual(width + table.intercellSpacing.width * CGFloat(max(0,table.tableColumns.count-1)), clip+1)
                }
            }
            resize(window, view, width: 620, height: 420)
            view.testBeginScanningLayoutFixture()
            resize(window, view, width: 620, height: 420)
            try assertActions(in: view)
            XCTAssertTrue(view.isScanning)
            XCTAssertTrue(view.testResponsiveScanButton.isEnabled)
            XCTAssertFalse(view.testResponsiveCleanButton.isEnabled)
            XCTAssertEqual(view.testResponsiveScanButton.title, L("取消扫描", "Cancel"))
            view.testResponsiveScanButton.performClick(nil) // cancels fixture, not a real scan
            resize(window, view, width: 620, height: 420)
            XCTAssertFalse(view.isScanning)
            XCTAssertEqual(view.testCLISelectedIDs, [safe.id])
            XCTAssertTrue(view.testResponsiveCleanButton.isEnabled)
            view.testResponsiveOverviewButton.performClick(nil)
            resize(window, view, width: 620, height: 420)
            XCTAssertFalse(view.testResponsiveLandingScroll.isHiddenOrHasHiddenAncestor)
            // Recovery restores the same selection and real result actions.
            view.installCLIPreviewFixture([safe,preview])
            resize(window, view, width: 1267, height: 700)
            XCTAssertTrue(view.testResponsiveLandingScroll.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(view.testCLISelectedIDs, [safe.id])
            try assertActions(in: view)
        }
    }

    @MainActor
    func testMaintenanceEntryHasStableLandingGeometryAcrossAppearanceAndWidth() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for language in AppLanguage.allCases {
            var overrides = original
            overrides[AppSettingsKey.language.storageKey] = language.rawValue
            overrides[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
            overrides[AppSettingsKey.presenceEnabled.storageKey] = false
            overrides["FinderX.SpaceCleanupSectionIndex"] = 1
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(overrides, forName: domain)
            let controller = SpaceCleanupTabViewController(initialURL: root)
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            defer { controller.stopAllScans(); window.orderOut(nil); window.close() }
            let view = controller.view
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                for width: CGFloat in [652, 862, 1299] {
                    window.setContentSize(NSSize(width: width, height: 820))
                    for _ in 0..<3 {
                        window.contentView?.layoutSubtreeIfNeeded()
                        controller.viewDidLayout()
                        window.contentView?.layoutSubtreeIfNeeded()
                    }
                    let context = "\(language.rawValue) \(appearance.rawValue) \(width)"
                    XCTAssertEqual(view.bounds.width, width, accuracy: 1, context)
                    try assertVisibleGeometry(in: view, context: context)
                    // Verify the next layout does not hide a delayed correction
                    // or induce a subsequent overrun.
                    window.contentView?.layoutSubtreeIfNeeded()
                    controller.viewDidLayout()
                    window.contentView?.layoutSubtreeIfNeeded()
                    try assertVisibleGeometry(in: view, context: context + " settled")
                }
            }
        }
    }

    @MainActor
    private func assertVisibleGeometry(in root: NSView, context: String) throws {
        func walk(_ view: NSView) {
            guard !view.isHiddenOrHasHiddenAncestor else { return }
            if let scroll = view as? GlassScrollView {
                guard let document = scroll.documentView,
                      !(document is NSTableView), !(document is NSTextView) else { return }
                XCTAssertLessThanOrEqual(document.bounds.width, scroll.contentView.bounds.width + 2, context)
                for child in document.subviews { checkDocument(child, within: document) }
                return
            }
            if view is NSScrollView { return }
            checkControl(view, within: root)
            view.subviews.forEach(walk)
        }
        func checkDocument(_ view: NSView, within document: NSView) {
            guard !view.isHiddenOrHasHiddenAncestor, !(view is NSScrollView) else { return }
            checkControl(view, within: document)
            view.subviews.forEach { checkDocument($0, within: document) }
        }
        func checkControl(_ view: NSView, within container: NSView) {
            guard view is NSControl else { return }
            let rect = view.convert(view.bounds, to: container)
            func isInside(_ test: NSRect) -> Bool {
                let allowed = container.bounds.insetBy(dx: -2, dy: -2)
                return test.minX >= allowed.minX && test.maxX <= allowed.maxX &&
                    test.minY >= allowed.minY && test.maxY <= allowed.maxY
            }
            let frameIsInside = isInside(rect)
            let alignment = view.convert(view.alignmentRect(forFrame: view.bounds), to: container)
            let alignedInside = isInside(alignment)
            XCTAssertTrue(frameIsInside || alignedInside,
                          "\(context): \(type(of:view)) in \(type(of:container)) frame=\(rect) alignment=\(alignment) bounds=\(container.bounds)")
            if !frameIsInside {
                print("JUNK_ALIGNMENT_FRAME_AUDIT \(context) \(type(of:view)) rect=\(rect) alignment=\(alignment) container=\(container.bounds)")
            }
        }
        walk(root)
    }

    @MainActor
    private func resize(_ window: NSWindow, _ view: JunkCleanupView, width: CGFloat, height: CGFloat) {
        window.setContentSize(NSSize(width:width,height:height))
        for _ in 0..<4 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
    }

    @MainActor
    private func assertActions(in view: JunkCleanupView) throws {
        let buttons = view.testResponsiveActionButtons
        XCTAssertTrue(buttons.contains(where: { $0 === view.testResponsiveScanButton }))
        XCTAssertTrue(buttons.contains(where: { $0 === view.testResponsiveCleanButton }))
        for button in buttons {
            XCTAssertTrue(view.testResponsiveActionBounds.insetBy(dx: -1,dy: -1).contains(button.frame), "\(button.title) outside responsive row")
            XCTAssertGreaterThanOrEqual(button.frame.width, button.intrinsicContentSize.width - 1, "\(button.title) clipped")
            for other in buttons where other !== button {
                XCTAssertTrue(button.frame.intersection(other.frame).isEmpty, "\(button.title) overlaps \(other.title)")
            }
        }
    }

    @MainActor
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
#endif

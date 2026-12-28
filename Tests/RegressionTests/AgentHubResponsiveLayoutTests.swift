#if DEBUG
import AppKit
import XCTest
@testable import FinderX

final class AgentHubResponsiveLayoutTests: XCTestCase {
    @MainActor
    func testNativeToolbarAndDetailKeepControlsAndDraftAcrossResponsiveWidths() throws {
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
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("FinderXAgentHubExpandedFixture-\(UUID())", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let view = try AgentHubView.makePerformanceFixture(root: root)
            defer { view.performanceClearDraft(); view.performanceDispose() }
            // NSWindow lays out its content controller synchronously during
            // construction. Give the root the same real starting size as the
            // production workspace, rather than a transient zero-sized owner.
            view.frame = NSRect(x: 0, y: 0, width: 1267, height: 736)
            view.layoutSubtreeIfNeeded()
            let controller = NSViewController()
            controller.view = view
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            defer { window.orderOut(nil); window.close() }

            // Switch to the real rules tab using its production selection
            // path, keep a document selected and a synthetic dirty draft.
            view.performanceSwitchTab(2)
            XCTAssertGreaterThan(view.performanceState.rows, 1)
            view.performanceSelectRow(1)
            let identity = try XCTUnwrap(view.performanceState.selectionIdentity)
            let draft = "Disposable unsaved responsive-layout regression."
            view.performanceMarkDraft(draft)

            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                for (width, height) in [(1267.0, 736.0), (830.0, 736.0), (620.0, 736.0),
                                        (620.0, 410.0), (830.0, 736.0), (1267.0, 736.0)] {
                    window.setContentSize(NSSize(width: width, height: height))
                    for _ in 0..<4 {
                        window.contentView?.layoutSubtreeIfNeeded()
                        view.needsLayout = true
                        view.layoutSubtreeIfNeeded()
                    }
                    let context = "\(language.rawValue) \(appearance.rawValue) \(width)×\(height)"
                    let geometry = view.responsiveFixtureGeometry
                    XCTAssertEqual(view.bounds.width, width, accuracy: 1, context)
                    XCTAssertEqual(view.bounds.height, height, accuracy: 1, context)
                    XCTAssertEqual(geometry.splitVertical, width >= 740, context)
                    XCTAssertGreaterThan(geometry.table.height, 90, context)
                    XCTAssertGreaterThan(geometry.detail.height, 115, context)
                    XCTAssertLessThanOrEqual(view.fittingSize.width, width + 1, context)
                    for rect in [geometry.toolbar, geometry.table, geometry.detail] {
                        XCTAssertTrue(view.bounds.insetBy(dx: -1, dy: -1).contains(rect), "\(context) \(rect)")
                    }
                    XCTAssertTrue(geometry.table.intersection(geometry.detail).isEmpty, context)

                    let controls = geometry.toolbarControls.filter { $0.width > 1 && $0.height > 1 }
                    XCTAssertGreaterThanOrEqual(controls.count, 6, context)
                    for (index, frame) in controls.enumerated() {
                        XCTAssertTrue(geometry.toolbar.insetBy(dx: -1, dy: -1).contains(frame), "\(context) toolbar \(frame)")
                        for other in controls.dropFirst(index + 1) {
                            XCTAssertTrue(frame.intersection(other).isEmpty, "\(context) toolbar overlap")
                        }
                    }
                    for rect in geometry.detailActions {
                        XCTAssertTrue(geometry.detail.insetBy(dx: -1, dy: -1).contains(rect), "\(context) detail action \(rect)")
                    }
                    XCTAssertEqual(view.performanceState.selectionIdentity, identity, context)
                    XCTAssertEqual(view.performanceState.draft, draft, context)
                    XCTAssertTrue(view.performanceState.dirty, context)
                }
            }

            view.applySearchFilter("not-a-real-fixture")
            XCTAssertEqual(view.performanceState.rows, 0)
            XCTAssertEqual(view.performanceState.draft, draft)
            view.applySearchFilter("")
            XCTAssertEqual(view.performanceState.selected, 1)
            XCTAssertEqual(view.performanceState.selectionIdentity, identity)
            XCTAssertEqual(view.performanceState.draft, draft)

            view.performanceClearDraft()
            for tab in 0..<5 {
                view.performanceSwitchTab(tab)
                window.setContentSize(NSSize(width: 620, height: 736))
                for _ in 0..<4 {
                    window.contentView?.layoutSubtreeIfNeeded()
                    view.needsLayout = true
                    view.layoutSubtreeIfNeeded()
                }
                let geometry = view.responsiveFixtureGeometry
                XCTAssertFalse(geometry.splitVertical)
                XCTAssertEqual(view.bounds.width, 620, accuracy: 1, "tab=\(tab)")
                for frame in geometry.toolbarControls where frame.width > 1 && frame.height > 1 {
                    XCTAssertTrue(geometry.toolbar.insetBy(dx: -1, dy: -1).contains(frame), "tab=\(tab) \(frame)")
                }
            }
        }
    }
}
#endif

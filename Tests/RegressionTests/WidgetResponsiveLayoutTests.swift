import AppKit
import XCTest
@testable import FinderX

final class WidgetResponsiveLayoutTests: XCTestCase {
    @MainActor
    func testAllStudioTabsFitAndReturnToWideLayoutWithoutChangingPreferences() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for language in AppLanguage.allCases {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                var overrides = original
                overrides[AppSettingsKey.language.storageKey] = language.rawValue
                overrides[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
                overrides[AppSettingsKey.showPixelPet.storageKey] = false
                overrides[AppSettingsKey.desktopWidgetsEnabled.storageKey] = false
                overrides[AppSettingsKey.openRouterAPIKey.storageKey] = ""
                overrides["FinderX.SpaceCleanupSectionIndex"] = 6
                defaults.removeVolatileDomain(forName: domain)
                defaults.setVolatileDomain(overrides, forName: domain)

                let page = SpaceCleanupTabViewController(initialURL: directory)
                let window = NSWindow(contentViewController: page)
                window.appearance = NSAppearance(named: appearance)
                window.isReleasedWhenClosed = false
                defer { page.stopAllScans(); window.orderOut(nil); window.close() }
                func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
                let studio = try XCTUnwrap(descendants(page.view).compactMap { $0 as? PixelPetStudioView }.first)
                studio.setPresentationActive(false)
                let tabs = try XCTUnwrap(descendants(studio).compactMap { $0 as? SpaceCategoryPillBar }.first)
                func choose(_ index: Int) {
                    // Same tab dispatch as an AppKit user selecting a segment;
                    // no preference controls, scanning or activation invoked.
                    if let renderer = descendants(tabs).compactMap({ $0 as? NSSegmentedControl }).first {
                        renderer.selectedSegment = index
                        _ = NSApp.sendAction(renderer.action!, to: renderer.target, from: renderer)
                    } else {
                        tabs.onSelect?(index)
                    }
                }
                for index in 0..<3 {
                    choose(index)
                    XCTAssertEqual(tabs.selectedIndex, index)
                    var wideIdentity: Set<ObjectIdentifier>?
                    for width: CGFloat in [1299, 862, 652, 1299] {
                        window.setContentSize(NSSize(width: width, height: 820))
                        for _ in 0..<5 {
                            window.contentView?.layoutSubtreeIfNeeded()
                            page.viewDidLayout()
                            window.contentView?.layoutSubtreeIfNeeded()
                        }
                        let context = "\(language.rawValue)/\(appearance.rawValue) tab=\(index) width=\(width)"
                        XCTAssertEqual(window.frame.width, width, accuracy: 1, context)
                        XCTAssertEqual(page.view.bounds.width, width, accuracy: 1, context)
                        XCTAssertLessThanOrEqual(studio.fittingSize.width, width - 32 + 1, context)
                        let scroll = try XCTUnwrap(descendants(studio).compactMap { $0 as? GlassScrollView }.first { !$0.isHiddenOrHasHiddenAncestor }, context)
                        let doc = try XCTUnwrap(scroll.documentView, context)
                        XCTAssertEqual(doc.bounds.width, scroll.contentView.bounds.width, accuracy: 1, context)
                        XCTAssertFalse(scroll.hasHorizontalScroller, context)
                        let views = descendants(doc).filter { !$0.isHiddenOrHasHiddenAncestor }
                        let controls = views.compactMap { $0 as? NSControl }
                        XCTAssertFalse(controls.isEmpty, context)
                        let identities = Set(controls.map(ObjectIdentifier.init))
                        if let wideIdentity, width == 1299 {
                            XCTAssertEqual(identities, wideIdentity, "Resize must not recreate controls: \(context)")
                        } else if width == 1299 { wideIdentity = identities }
                        for control in controls {
                            let rect = control.convert(control.bounds, to: doc)
                            // Validate the actual AppKit optical alignment
                            // rect for labels (native text cells extend their
                            // frames past that rect). Buttons/switches keep
                            // their strict full-frame containment check.
                            let optical: NSRect
                            if let parent = control.superview, let field = control as? NSTextField, !field.isEditable {
                                optical = parent.convert(field.alignmentRect(forFrame: field.frame), to: doc)
                            } else {
                                optical = rect
                            }
                            XCTAssertGreaterThanOrEqual(optical.minX, -1, "\(type(of: control)) frame=\(rect) \(context)")
                            XCTAssertLessThanOrEqual(optical.maxX, doc.bounds.width + 1, "\(type(of: control)) frame=\(rect) \(context)")
                            // Do not allow native segmented controls or action buttons
                            // to lose their intended content width at small sizes.
                            if control is NSSegmentedControl || control is SpacePillButton || control is NSSwitch {
                                XCTAssertGreaterThanOrEqual(control.bounds.width + 2, min(doc.bounds.width, control.intrinsicContentSize.width), context)
                            }
                        }
                        let grids = views.compactMap { $0 as? StudioAdaptiveGrid }
                        for grid in grids {
                            XCTAssertTrue(grid.cards.allSatisfy { grid.bounds.insetBy(dx: -1, dy: -1).contains($0.frame) }, context)
                            for (i, card) in grid.cards.enumerated() {
                                XCTAssertGreaterThanOrEqual(card.frame.width + 1, card.fittingSize.width, context)
                                for other in grid.cards.dropFirst(i + 1) {
                                    XCTAssertTrue(card.frame.intersection(other.frame).isEmpty, context)
                                }
                            }
                        }
                        for row in views.compactMap({ $0 as? StudioAdaptiveRow }) {
                            let visible = row.subviews.filter { !$0.isHidden }
                            for (i, child) in visible.enumerated() {
                                XCTAssertTrue(row.bounds.insetBy(dx: -1, dy: -1).contains(child.frame), context)
                                for other in visible.dropFirst(i + 1) {
                                    XCTAssertTrue(child.frame.intersection(other.frame).isEmpty, context)
                                }
                            }
                        }
                        print("WIDGET_RESPONSIVE \(context) viewport=\(doc.bounds.width) grids=\(grids.map(\.columns)) controls=\(controls.count)")
                        XCTAssertFalse(AppSettings.shared.showPixelPet)
                        XCTAssertFalse(AppSettings.shared.desktopWidgetsEnabled)
                    }
                }
            }
        }
    }
}

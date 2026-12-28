import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class MaintenanceWindowWidthTests: XCTestCase {
    @MainActor
    func testNativeCapsuleShapeUsesRuntimeCapabilityWithoutStaticSDKDependency() {
        _ = NSApplication.shared
        let plain = NSControl()
        XCTAssertFalse(plain.responds(to: NSSelectorFromString("setBorderShape:")))
        XCTAssertFalse(NativeControlShape.applyCapsule(to: plain))
        let search = NSSearchField()
        search.bezelStyle = .roundedBezel
        let getter = NSSelectorFromString("borderShape")
        let setter = NSSelectorFromString("setBorderShape:")
        let supports = search.responds(to: getter) && search.responds(to: setter)
        XCTAssertEqual(NativeControlShape.applyCapsule(to: search), supports)
        XCTAssertEqual(search.bezelStyle, .roundedBezel)
        if supports { XCTAssertEqual((search.value(forKey: "borderShape") as? NSNumber)?.intValue, 1) }
        let segment = NSSegmentedControl()
        if segment.responds(to: getter) && segment.responds(to: setter) {
            XCTAssertTrue(NativeControlShape.applyCapsule(to: segment))
            XCTAssertEqual((segment.value(forKey: "borderShape") as? NSNumber)?.intValue, 1)
        }
    }

    @MainActor
    func testPrimaryHeaderAdaptsAndHiddenPagesDoNotHoldWindowWidth() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for language in AppLanguage.allCases {
            for material in [AppBackgroundMaterial.liquidGlass, .frostedGlass, .solid] {
                var overrides = original
                overrides[AppSettingsKey.language.storageKey] = language.rawValue
                overrides[AppSettingsKey.backgroundMaterial.storageKey] = material.rawValue
                overrides["FinderX.SpaceCleanupSectionIndex"] = 0
                defaults.removeVolatileDomain(forName: domain)
                defaults.setVolatileDomain(overrides, forName: domain)
                try verifyWidth(root: root, label: "\(language.rawValue)/\(material.rawValue)")
            }
        }
    }

    @MainActor
    func testActualMainWindowCanResizeWithSidebarAndToolbar() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.language.storageKey] = AppLanguage.zhHans.rawValue
        overrides["FinderX.SpaceCleanupSectionIndex"] = 0
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "FinderX.WidthTest." + UUID().uuidString
        let session = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { session.removePersistentDomain(forName: suite) }
        let tabs = WorkspaceTabHostViewController(sessionDefaults: session, sessionHomeDirectory: root)
        let main = MainWindowController(tabHost: tabs)
        let window = try XCTUnwrap(main.window)
        window.isReleasedWhenClosed = false
        defer { tabs.spaceTabVC?.stopAllScans(); window.orderOut(nil); window.close() }
        tabs.showSpaceTab(for: root)
        let page = try XCTUnwrap(tabs.spaceTabVC)
        let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
        let sidebar = try XCTUnwrap(split.splitViewItems.first)
        sidebar.isCollapsed = false
        let toolbar = try XCTUnwrap(window.toolbar)
        for width: CGFloat in [1487, 1200, 1000, 900, 840, 1487] {
            window.setContentSize(NSSize(width: width, height: 820))
            for _ in 0..<3 {
                window.contentView?.layoutSubtreeIfNeeded()
                page.viewDidLayout()
                window.contentView?.layoutSubtreeIfNeeded()
            }
            print("MAINTENANCE_MAIN_WINDOW req=\(width) actual=\(window.frame.width) page=\(page.view.bounds.width) sidebar=\(sidebar.viewController.view.bounds.width) toolbar=\(toolbar.visibleItems?.count ?? 0)")
            XCTAssertEqual(window.frame.width, width, accuracy: 1)
            XCTAssertGreaterThanOrEqual(sidebar.viewController.view.bounds.width, 187)
            XCTAssertLessThanOrEqual(page.view.bounds.width + sidebar.viewController.view.bounds.width, width + 2)
            XCTAssertGreaterThanOrEqual(page.view.bounds.width, 620 - 1)
        }
    }

    #if DEBUG
    @MainActor
    func testMaintenanceSearchDoesNotTakeFocusDuringNavigation() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides["FinderX.SpaceCleanupSectionIndex"] = 0
        overrides[AppSettingsKey.presenceEnabled.storageKey] = false
        overrides[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(overrides, forName: domain)
        defer { defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-Focus-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "FinderX.FocusTest." + UUID().uuidString
        let session = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { session.removePersistentDomain(forName: suite) }
        let tabs = WorkspaceTabHostViewController(sessionDefaults: session, sessionHomeDirectory: root)
        let main = MainWindowController(tabHost: tabs)
        let window = try XCTUnwrap(main.window)
        window.isReleasedWhenClosed = false
        defer { tabs.stopBackgroundTasks(); window.orderOut(nil); window.close() }
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        func settle() {
            for _ in 0..<3 { window.contentView?.layoutSubtreeIfNeeded() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        tabs.activeWorkspaceGrid.activePane.focusTable()
        settle()
        tabs.showSpaceTab(for: root)
        settle()
        let page = try XCTUnwrap(tabs.spaceTabVC)
        let header = try XCTUnwrap(walk(page.view).compactMap { $0 as? MaintenancePrimaryHeaderView }.first)
        let filter = header.filter
        func hasSearchFocus() -> Bool {
            window.firstResponder === filter || (filter.currentEditor() != nil && window.firstResponder === filter.currentEditor())
        }
        func check(_ stage: String) {
            print("MAINTENANCE_FOCUS \(stage) responder=\(String(describing: window.firstResponder)) editor=\(filter.currentEditor() != nil)")
            XCTAssertFalse(hasSearchFocus(), stage)
        }
        check("enter maintenance from workspace")
        window.recalculateKeyViewLoop()
        XCTAssertTrue(window.initialFirstResponder === header)
        window.becomeKey()
        settle()
        check("initial key window")
        window.setContentSize(NSSize(width: 840, height: 640))
        settle()
        XCTAssertFalse(header.picker.isHidden)
        XCTAssertTrue(window.makeFirstResponder(header.picker))
        window.setContentSize(NSSize(width: 1487, height: 640))
        settle()
        check("resize hides focused compact picker")
        if let native = walk(header.tabs).compactMap({ $0 as? NSSegmentedControl }).first {
            XCTAssertTrue(window.makeFirstResponder(native))
            window.setContentSize(NSSize(width: 840, height: 640))
            settle()
            check("resize hides focused native segment")
        }
        func select(_ index: Int) throws {
            if header.picker.isHidden, let native = walk(header.tabs).compactMap({ $0 as? NSSegmentedControl }).first {
                native.selectedSegment = index
                XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(native.action), to: native.target, from: native))
            } else {
                header.picker.selectItem(at: index)
                XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(header.picker.action), to: header.picker.target, from: header.picker))
            }
            settle()
        }
        let processTable = try XCTUnwrap(walk(page.view).compactMap { $0 as? NSTableView }.first { !$0.isHiddenOrHasHiddenAncestor })
        XCTAssertTrue(window.makeFirstResponder(processTable))
        try select(1)
        check("hide focused outgoing process table")
        try select(0)
        check("return to system status")
        func searchShortcut() throws {
            header.focusNavigation()
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
            header.keyDown(with: event)
            XCTAssertTrue(hasSearchFocus(), "explicit Command-F must focus search")
        }
        try searchShortcut()
        let editor = try XCTUnwrap(filter.currentEditor() as? NSTextView)
        editor.string = "synthetic query"
        filter.stringValue = "synthetic query"
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(filter.action), to: filter.target, from: filter))
        for width: CGFloat in [1487, 1050, 840, 1487] {
            window.setContentSize(NSSize(width: width, height: 640))
            settle()
            XCTAssertTrue(hasSearchFocus(), "resize must not interrupt intentional editing")
            XCTAssertEqual(filter.stringValue, "synthetic query")
        }
        try select(1)
        check("explicit primary page switch ends search editing")
        XCTAssertEqual(filter.stringValue, "synthetic query", "navigation does not erase the filter")
        try searchShortcut()
        let activeEditor = try XCTUnwrap(filter.currentEditor() as? NSTextView)
        XCTAssertTrue(page.control(filter, textView: activeEditor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        check("Escape ends search")
        XCTAssertEqual(filter.stringValue, "")
        // Native keyboard traversal is still available; do not disable the
        // search field's acceptsFirstResponder or remove it from the key loop.
        header.focusNavigation()
        for _ in 0..<40 where !hasSearchFocus() { window.selectNextKeyView(nil) }
        XCTAssertTrue(hasSearchFocus(), "search stays reachable via Tab navigation")
        tabs.switchToWorkspace()
        settle()
        XCTAssertFalse(window.initialFirstResponder === header)
        tabs.showSpaceTab(for: root)
        settle()
        check("return to maintenance")
        XCTAssertTrue(window.initialFirstResponder === header)
        // Construct another real main window from the saved active tab.
        let restored = WorkspaceTabHostViewController(sessionDefaults: session, sessionHomeDirectory: root)
        let restoredMain = MainWindowController(tabHost: restored)
        let restoredWindow = try XCTUnwrap(restoredMain.window)
        restoredWindow.isReleasedWhenClosed = false
        defer { restored.stopBackgroundTasks(); restoredWindow.orderOut(nil); restoredWindow.close() }
        let restoredPage = try XCTUnwrap(restored.spaceTabVC)
        let restoredHeader = try XCTUnwrap(walk(restoredPage.view).compactMap { $0 as? MaintenancePrimaryHeaderView }.first)
        restoredWindow.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(restored.isSpaceTabActive)
        XCTAssertTrue(restoredWindow.initialFirstResponder === restoredHeader)
        XCTAssertNil(restoredHeader.filter.currentEditor())
    }

    @MainActor
    func testMaintenanceFallbackSegmentRebuildAndResizeDoNotFocusSearch() throws {
        _ = NSApplication.shared
        let titles = ["System Status", "Junk Cleanup", "Space Analysis", "Uninstall Apps",
                      "Orphans", "Startup Items", "Pet & Widgets", "AI Agents", "Presence"]
        let segments = SpaceCategoryPillBar(titles: titles, forcedFallbackMaterial: .frostedGlass,
                                            segmentTitlePadding: 18)
        let filter = NSSearchField()
        let header = MaintenancePrimaryHeaderView(tabs: segments, titles: titles, volume: NSView(), filter: filter)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 80))
        header.frame = host.bounds
        host.addSubview(header)
        let window = NSWindow(contentRect: host.bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.orderOut(nil); window.close() }
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        func selectWidth(_ width: CGFloat) {
            header.frame.size.width = width
            header.updateLayout(for: width)
            header.layoutSubtreeIfNeeded()
            window.recalculateKeyViewLoop()
        }
        func firstSectionButton() throws -> NSButton {
            try XCTUnwrap(walk(segments).compactMap { $0 as? NSButton }.first)
        }
        selectWidth(1400)
        XCTAssertFalse(segments.isHidden)
        XCTAssertTrue(window.makeFirstResponder(try firstSectionButton()))
        segments.updateTitles(titles.map { $0 + "!" })
        XCTAssertTrue(window.firstResponder === header, "rebuilding the focused fallback renderer must not hand focus to search")
        XCTAssertTrue(window.makeFirstResponder(try firstSectionButton()))
        selectWidth(620)
        XCTAssertTrue(segments.isHidden)
        XCTAssertTrue(window.firstResponder === header)
        XCTAssertNil(filter.currentEditor())
        XCTAssertTrue(window.makeFirstResponder(filter))
        selectWidth(1400)
        XCTAssertTrue(window.firstResponder === filter.currentEditor(), "intentional search editing survives fallback resize")
    }

    @MainActor
    func testActualMainWindowJunkLandingDoesNotGrowOrLockHeight() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer { defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for language in AppLanguage.allCases {
            var overrides = original
            overrides[AppSettingsKey.language.storageKey] = language.rawValue
            overrides["FinderX.SpaceCleanupSectionIndex"] = 0
            overrides[AppSettingsKey.presenceEnabled.storageKey] = false
            overrides[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(overrides, forName: domain)
            let suite = "FinderX.HeightTest." + UUID().uuidString
            let session = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { session.removePersistentDomain(forName: suite) }
            let tabs = WorkspaceTabHostViewController(sessionDefaults: session, sessionHomeDirectory: root)
            let main = MainWindowController(tabHost: tabs)
            let window = try XCTUnwrap(main.window)
            window.isReleasedWhenClosed = false
            defer { tabs.stopBackgroundTasks(); window.orderOut(nil); window.close() }
            tabs.showSpaceTab(for: root)
            let page = try XCTUnwrap(tabs.spaceTabVC)
            let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
            split.splitViewItems.first?.isCollapsed = false
            func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
            let header = try XCTUnwrap(walk(page.view).compactMap { $0 as? MaintenancePrimaryHeaderView }.first)
            func settle() {
                for _ in 0..<4 {
                    window.contentView?.layoutSubtreeIfNeeded()
                    page.viewDidLayout()
                    window.contentView?.layoutSubtreeIfNeeded()
                }
            }
            func select(_ index: Int) throws {
                if header.picker.isHidden {
                    if let native = walk(header.tabs).compactMap({ $0 as? NSSegmentedControl }).first {
                        native.selectedSegment = index
                        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(native.action), to: native.target, from: native))
                    } else {
                        let button = try XCTUnwrap(walk(header.tabs).compactMap { $0 as? NSButton }.first { $0.tag == index })
                        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))
                    }
                } else {
                    header.picker.selectItem(at: index)
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(header.picker.action), to: header.picker.target, from: header.picker))
                }
                settle()
                XCTAssertEqual(header.tabs.selectedIndex, index)
            }
            func assertWindowHeight(_ height: CGFloat, context: String) throws {
                let host = try XCTUnwrap(page.view.superview)
                XCTAssertEqual(window.frame.height, height, accuracy: 1, context)
                XCTAssertEqual(page.view.bounds.height, host.bounds.height, accuracy: 1, context)
                XCTAssertLessThanOrEqual(page.view.bounds.height, height, context)
                XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.height, height, accuracy: 1, context)
                XCTAssertEqual(window.minSize.height, 540, accuracy: 20, context)
            }
            for width: CGFloat in [840, 1050, 1487] {
                for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                    window.appearance = NSAppearance(named: appearance)
                    try select(0)
                    window.setContentSize(NSSize(width: width, height: 540))
                    settle()
                    let initial = window.frame.size
                    try assertWindowHeight(540, context: "status before switching")
                    print("JUNK_HEIGHT before language=\(language.rawValue) width=\(width) frame=\(initial) page=\(page.view.bounds.size) min=\(window.minSize) contentMin=\(window.contentMinSize)")
                    try select(1)
                    let junk = try XCTUnwrap(walk(page.view).compactMap { $0 as? JunkCleanupView }.first)
                    func report(_ label: String) {
                        print("JUNK_HEIGHT \(label) frame=\(window.frame.size) page=\(page.view.bounds.size) viewport=\(junk.testResponsiveLandingScroll.contentView.bounds.size) doc=\(junk.testResponsiveLandingScroll.documentView?.frame.size ?? .zero) min=\(window.minSize) contentMin=\(window.contentMinSize)")
                    }
                    report("after click")
                    XCTAssertLessThanOrEqual(page.view.bounds.height, window.frame.height, "page must fit actual window")
                    XCTAssertEqual(window.frame.height, initial.height, accuracy: 1)
                    for height: CGFloat in [780, 680, 540] {
                        window.setContentSize(NSSize(width: width, height: height))
                        settle()
                        report("requested \(height)")
                        try assertWindowHeight(height, context: "junk landing resize")
                        let scroll = junk.testResponsiveLandingScroll
                        let document = try XCTUnwrap(scroll.documentView)
                        XCTAssertLessThanOrEqual(scroll.contentSize.height, junk.bounds.height + 1)
                        XCTAssertGreaterThanOrEqual(document.bounds.height, scroll.contentSize.height - 1)
                        let button = try XCTUnwrap(walk(document).compactMap { $0 as? NSButton }.first { $0.title == L("开始智能扫描", "Start Smart Scan") })
                        button.scrollToVisible(button.bounds)
                        XCTAssertTrue(scroll.documentVisibleRect.insetBy(dx: -2, dy: -2).contains(button.convert(button.bounds, to: document)), "scan button must be reachable by scrolling, no real scan")

                    }
                    let fixtureItem = JunkItem(id: "height-fixture", category: .developerCaches, name: "Layout fixture",
                                               detail: "Synthetic only", url: root.appendingPathComponent("absent-cache"),
                                               bytes: 1024, fileCount: 1, safety: .safe,
                                               defaultSelected: true, emptiesContentsDirectly: false, modified: nil)
                    junk.installCLIPreviewFixture([fixtureItem])
                    settle()
                    try assertWindowHeight(540, context: "cleanup results")
                    XCTAssertEqual(junk.testCLISelectedIDs, [fixtureItem.id])
                    junk.testBeginScanningLayoutFixture()
                    settle()
                    try assertWindowHeight(540, context: "scan in progress")
                    junk.testResponsiveScanButton.performClick(nil) // only cancels the synthetic scan
                    settle()
                    try assertWindowHeight(540, context: "cancelled scan")
                    XCTAssertFalse(junk.isScanning)
                    XCTAssertEqual(junk.testCLISelectedIDs, [fixtureItem.id])
                    junk.testResponsiveOverviewButton.performClick(nil)
                    settle()
                    try assertWindowHeight(540, context: "cleanup overview recovery")
                    XCTAssertFalse(junk.testResponsiveLandingScroll.isHiddenOrHasHiddenAncestor)
                    try select(2)
                    try assertWindowHeight(540, context: "space analysis after cleanup")
                    try select(1)
                    try assertWindowHeight(540, context: "return to cached cleanup")
                    try select(0)
                    try assertWindowHeight(540, context: "status recovery")
                    // A hidden maintenance tab must not constrain file browsing.
                    tabs.switchToWorkspace()
                    settle()
                    XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.height, 540, accuracy: 1)
                    tabs.showSpaceTab(for: root)
                    settle()
                    try assertWindowHeight(540, context: "return to maintenance tab")
                    // Instantiate every other real page in this same host,
                    // then revisit all cached pages in reverse order. The
                    // old bug only appears when a hidden sibling has loaded.
                    for index in Array(3...8) + Array((0...8).reversed()) {
                        try select(index)
                        try assertWindowHeight(540, context: "section \(index) selected")
                        window.setContentSize(NSSize(width: width, height: 780))
                        settle()
                        try assertWindowHeight(780, context: "section \(index) grown")
                        window.setContentSize(NSSize(width: width, height: 540))
                        settle()
                        try assertWindowHeight(540, context: "section \(index) shrunk")
                        print("SECTION_HEIGHT index=\(index) width=\(width) appearance=\(appearance.rawValue) language=\(language.rawValue) root=\(window.contentView!.bounds.height) page=\(page.view.bounds.height)")
                    }
                }
            }
        }
    }

    #endif

    @MainActor
    private func verifyWidth(root: URL, label: String) throws {
        let controller = SpaceCleanupTabViewController(initialURL: root)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 520)
        defer { controller.stopAllScans(); window.orderOut(nil); window.close() }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let header = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? MaintenancePrimaryHeaderView }.first)
        func layout(width: CGFloat) {
            window.setContentSize(NSSize(width: width, height: 820))
            for _ in 0..<3 {
                window.contentView?.layoutSubtreeIfNeeded()
                controller.viewDidLayout()
                window.contentView?.layoutSubtreeIfNeeded()
            }
        }
        var seenModes: [MaintenancePrimaryHeaderView.LayoutMode] = []
        for width: CGFloat in [1700, 1487, 1350, 1200, 1050, 900, 840, 733, 650, 620, 1700] {
            layout(width: width)
            let context = "\(label) width=\(width)"
            seenModes.append(header.layoutMode)
            XCTAssertEqual(window.frame.width, width, accuracy: 1, context)
            XCTAssertEqual(controller.view.bounds.width, width, accuracy: 1, context)
            XCTAssertEqual(header.bounds.width, width - 32, accuracy: 1, context)
            let controls = [header.tabs, header.picker, header.volume, header.filter].filter { !$0.isHidden }
            XCTAssertEqual(controls.count, 3, context)
            for view in controls {
                XCTAssertGreaterThanOrEqual(view.frame.minX, -1, context)
                XCTAssertLessThanOrEqual(view.frame.maxX, header.bounds.maxX + 1, context)
                XCTAssertGreaterThanOrEqual(view.frame.minY, -1, context)
                XCTAssertLessThanOrEqual(view.frame.maxY, header.bounds.maxY + 1, context)
                for other in controls where other !== view { XCTAssertTrue(view.frame.intersection(other.frame).isEmpty, context) }
            }
            XCTAssertGreaterThanOrEqual(header.filter.frame.width, 120, context)
            if !header.tabs.isHidden { XCTAssertGreaterThanOrEqual(header.tabs.frame.width, header.tabs.intrinsicContentSize.width, context) }
            if width == 620 {
                XCTAssertEqual(header.layoutMode, .compact, context)
                XCTAssertLessThanOrEqual(controller.view.fittingSize.width, 620, context)
                print("MAINTENANCE_HEADER \(context) content=\(controller.view.bounds.width) minimum=\(controller.view.fittingSize.width) mode=\(header.layoutMode) picker=\(header.picker.frame.width)")
            }
        }
        XCTAssertTrue(seenModes.contains(.inline), label)
        XCTAssertTrue(seenModes.contains(.stacked), label)
        XCTAssertTrue(seenModes.contains(.compact), label)
        XCTAssertEqual(header.layoutMode, .inline, label)

        // Capture the actual production header at the width where the user
        // previously saw volume and search pushed onto a second line.
        // Exercise longer localised capacity text as well as a real filter
        // action; no fake replacement controls or shortened tab titles.
        let english = label.hasPrefix("en/")
        let inlineWidth: CGFloat = english ? 1410 : 1160
        let capacityField = try XCTUnwrap(descendants(header.volume).compactMap { $0 as? NSTextField }.last)
        capacityField.stringValue = english ? "104.57 GB Available" : "104.57 GB 可用"
        capacityField.toolTip = capacityField.stringValue
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            layout(width: inlineWidth)
            XCTAssertEqual(header.layoutMode, .inline, "\(label) capacity and search must stay in row")
            XCTAssertFalse(header.tabs.isHidden, label)
            XCTAssertEqual(header.tabs.selectedIndex, 0, label)
            let tabBounds = header.tabs.frame
            XCTAssertEqual(tabBounds.midY, header.volume.frame.midY, accuracy: 1, label)
            XCTAssertEqual(header.volume.frame.midY, header.filter.frame.midY, accuracy: 1, label)
            XCTAssertGreaterThanOrEqual(header.volume.frame.minX - tabBounds.maxX, 9, label)
            XCTAssertGreaterThanOrEqual(header.filter.frame.minX - header.volume.frame.maxX, 9, label)
            XCTAssertGreaterThanOrEqual(header.filter.frame.width, 120, label)
            XCTAssertEqual(header.filter.frame.height, header.filter.intrinsicContentSize.height, accuracy: 1, label)
            XCTAssertTrue(header.filter.isBezeled, label)
            XCTAssertEqual(header.filter.bezelStyle, .roundedBezel, label)
            XCTAssertTrue(type(of: header.filter) == NSSearchField.self, label)
            if header.filter.responds(to: NSSelectorFromString("borderShape")),
               header.filter.responds(to: NSSelectorFromString("setBorderShape:")) {
                XCTAssertEqual((header.filter.value(forKey: "borderShape") as? NSNumber)?.intValue, 1, label)
            }
            XCTAssertEqual(header.filter.placeholderString, english ? "Search" : "搜索", label)
            XCTAssertTrue(header.filter.sendsSearchStringImmediately, label)
            XCTAssertFalse(header.filter.accessibilityLabel()?.isEmpty ?? true, label)
            if let native = descendants(header.tabs).compactMap({ $0 as? NSSegmentedControl }).first {
                XCTAssertEqual(native.segmentCount, 9, label)
                let font = try XCTUnwrap(native.font)
                XCTAssertEqual(font.pointSize, 13, accuracy: 0.1, label)
                for i in 0..<native.segmentCount {
                    let title = try XCTUnwrap(native.label(forSegment: i))
                    let width = (title as NSString).size(withAttributes: [.font: font]).width
                    XCTAssertGreaterThanOrEqual(native.width(forSegment: i), ceil(width) + 18, label)
                }
                XCTAssertLessThan(native.intrinsicContentSize.width, english ? 990 : 740, label)
            }
            print("PRIMARY_HEADER_DENSITY \(label) \(appearance.rawValue) page=\(inlineWidth) header=\(header.bounds.width) tabs=\(header.tabs.frame.width) volume=\(header.volume.frame.width) search=\(header.filter.frame.width)x\(header.filter.frame.height) row=\(header.bounds.height)")
            if let capture = ProcessInfo.processInfo.environment["FINDERX_HEADER_CAPTURE_DIR"] {
                let dir = URL(fileURLWithPath: capture, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if let rep = header.bitmapImageRepForCachingDisplay(in: header.bounds) {
                    header.cacheDisplay(in: header.bounds, to: rep)
                    let name = label.replacingOccurrences(of: "/", with: "-") + "-" + appearance.rawValue + ".png"
                    try rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
                }
            }
        }

        layout(width: 620)
        header.filter.stringValue = "synthetic query"
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(header.filter.action), to: header.filter.target, from: header.filter))
        XCTAssertEqual(header.picker.numberOfItems, 9)
        // Real native selector dispatch, then widen back to the unchanged
        // full segmented control. No scanning or deletion is started.
        header.picker.selectItem(at: 2)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(header.picker.action), to: header.picker.target, from: header.picker))
        XCTAssertEqual(header.tabs.selectedIndex, 2)
        XCTAssertEqual(header.filter.stringValue, "synthetic query")
        layout(width: 1700)
        XCTAssertEqual(header.tabs.selectedIndex, 2)
        XCTAssertFalse(header.tabs.isHidden)
        layout(width: 620)
        XCTAssertEqual(header.picker.indexOfSelectedItem, 2)
        header.picker.selectItem(at: 0)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(header.picker.action), to: header.picker.target, from: header.picker))
        layout(width: 620)
        XCTAssertEqual(header.tabs.selectedIndex, 0)
        XCTAssertEqual(header.filter.stringValue, "synthetic query")
        XCTAssertLessThanOrEqual(controller.view.fittingSize.width, 620, label)

        // Optional WindowServer capture of ONLY the isolated native header.
        // No user windows, pointer movement or Space switching. The AppKit
        // Liquid Glass selected title is compositor-dependent, so the
        // offscreen bitmap alone is not adequate visual evidence.
        if label == "zh-Hans/liquidGlass",
           let folder = ProcessInfo.processInfo.environment["FINDERX_HEADER_LIVE_CAPTURE_DIR"],
           CGPreflightScreenCaptureAccess(), let screen = NSScreen.main,
           screen.visibleFrame.width >= 1160,
           (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true {
            header.filter.stringValue = ""
            _ = NSApp.sendAction(try XCTUnwrap(header.filter.action), to: header.filter.target, from: header.filter)
            layout(width: 1160)
            let size = header.bounds.size
            let frame = NSRect(x: round(screen.visibleFrame.midX - size.width / 2),
                               y: round(screen.visibleFrame.midY - size.height / 2),
                               width: size.width, height: size.height)
            let under = NSPanel(contentRect: frame.insetBy(dx: -15, dy: -12),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            under.hasShadow = false; under.ignoresMouseEvents = true
            under.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 3)
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.isReleasedWhenClosed = false; panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 4)
            under.collectionBehavior = [.canJoinAllSpaces, .stationary]
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
            header.removeFromSuperview()
            header.frame = NSRect(origin: .zero, size: size)
            panel.contentView = header
            defer { panel.orderOut(nil); panel.close(); under.orderOut(nil); under.close() }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            under.orderFrontRegardless(); panel.orderFrontRegardless()
            for (name, appearance, bg) in [("light", NSAppearance.Name.aqua, NSColor(srgbRed:0.88,green:0.83,blue:0.77,alpha:1)),
                                             ("dark", NSAppearance.Name.darkAqua, NSColor(srgbRed:0.14,green:0.16,blue:0.19,alpha:1))] {
                under.backgroundColor = bg
                panel.appearance = NSAppearance(named: appearance)
                header.needsLayout = true; header.layoutSubtreeIfNeeded()
                RunLoop.current.run(until:Date().addingTimeInterval(0.4))
                capacityField.stringValue = "104.57 GB 可用"
                header.needsLayout = true; header.layoutSubtreeIfNeeded()
                RunLoop.current.run(until:Date().addingTimeInterval(0.1))
                let region = "\(Int(frame.minX)),\(Int(screen.frame.maxY-frame.maxY)),\(Int(frame.width)),\(Int(frame.height))"
                XCTAssertTrue(under.frame.contains(frame))
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
                capture.arguments = ["-x", "-R", region, folder + "/header-" + name + ".png"]
                try capture.run(); capture.waitUntilExit()
                XCTAssertEqual(capture.terminationStatus, 0)
            }
        }
    }
}

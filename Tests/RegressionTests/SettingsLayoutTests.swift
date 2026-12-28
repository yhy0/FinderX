import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SettingsLayoutTests: XCTestCase {
    @MainActor
    private func visibleControls(in view: NSView) -> [NSControl] {
        guard !view.isHidden else { return [] }
        if view is NSScrollView { return [] } // nested release-notes viewport
        if let c = view as? NSControl { return [c] }
        return view.subviews.flatMap { visibleControls(in: $0) }
    }

    @MainActor
    func testAllSettingsRoutesKeepViewportWidthInBothLanguagesAndLongDynamicRows() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        // In-process volatile overrides only. Do not change user's persisted
        // language, trusted apps, input rules, or existing settings.
        let name = String(repeating: "Long synthetic application name ", count: 12)
        let path = "/nonexistent/" + String(repeating: "synthetic-long-path/", count: 20) + "NeverInstalled.app"
        let bundle = "invalid.finderx.layout." + String(repeating: "longsegment.", count: 12)
        let encoder = JSONEncoder()
        for language in AppLanguage.allCases {
            var overridden = original
            overridden[AppSettingsKey.language.storageKey] = language.rawValue
            overridden[AppSettingsKey.presenceEnabled.storageKey] = false
            overridden[SpatialDockActivityStore.key] = try encoder.encode(
                SpatialDockActivityPreferences(pinned: [.music, .pressure]))
            overridden[AppSettingsKey.clipboardIgnoredApps.storageKey] = try encoder.encode([ClipboardIgnoredApp(name: name, bundleIdentifier: bundle, path: path)])
            overridden[AppSettingsKey.dockClickExcludedApps.storageKey] = try encoder.encode([DockClickExcludedApp(name: name, bundleIdentifier: bundle, path: path)])
            overridden[AppSettingsKey.appInputSourceRules.storageKey] = try encoder.encode([
                AppInputSourceRule(bundleIdentifier: bundle, appName: name, appPath: path,
                                   inputSourceID: "invalid.finderx", inputSourceName: name)
            ])
            overridden[AppSettingsKey.terminalAppPath.storageKey] = path
            overridden[AppSettingsKey.fontSize.storageKey] = AppSettings.availableFontSizes.max() ?? 16
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(overridden, forName: domain)
            XCTAssertEqual(AppSettings.shared.language, language)

            let controller = SettingsWindowController()
            let window = try XCTUnwrap(controller.window)
            defer { window.orderOut(nil) }
            let nav = try XCTUnwrap(window.contentViewController as? SettingsNavigationController)
            XCTAssertEqual(SettingsRoute.groups.flatMap(\.1), SettingsRoute.allCases)
            XCTAssertEqual(window.contentView?.bounds.width ?? 0, SettingsNavigationController.initialSize.width, accuracy: 1, "intended initial size")
            let captureDir = ProcessInfo.processInfo.environment["FINDERX_SETTINGS_CAPTURE_DIR"]
            for style in [NSScroller.Style.overlay, .legacy] {
                for route in SettingsRoute.allCases { nav.scroll(for: route)?.scrollerStyle = style }
                let widths: [CGFloat] = [
                    SettingsNavigationController.initialSize.width,
                    SettingsNavigationController.minimumSize.width,
                    1080,
                    SettingsNavigationController.initialSize.width
                ]
                for (widthIndex, width) in widths.enumerated() {
                    window.setContentSize(NSSize(width: width, height: SettingsNavigationController.initialSize.height))
                    for route in SettingsRoute.allCases + [.general] {
                        nav.selectPage(route, animated: false)
                        window.contentView?.layoutSubtreeIfNeeded()
                        let page = nav.view
                        page.layoutSubtreeIfNeeded()
                        let s = try XCTUnwrap(nav.scroll(for: route))
                        let doc = try XCTUnwrap(s.documentView)
                        let label = "\(language.rawValue) \(route.rawValue) @ \(width) style=\(style.rawValue)"
                        print("LAYOUT \(label): window=\(window.frame.width), viewport=\(s.contentView.bounds.width), doc=\(doc.bounds.width), height=\(doc.bounds.height)")
                        XCTAssertEqual(window.frame.width, width, accuracy: 1, label)
                        XCTAssertGreaterThanOrEqual(s.frame.width, width - SettingsNavigationController.maximumSidebarWidth - 2, label)
                        XCTAssertLessThanOrEqual(s.frame.width, width + 1, label)
                        XCTAssertEqual(doc.bounds.width, s.contentView.bounds.width, accuracy: 1, label)
                        XCTAssertFalse(s.hasHorizontalScroller, label)
                        if widthIndex == 1 {
                            for height in [820, SettingsNavigationController.minimumSize.height, SettingsNavigationController.initialSize.height] {
                                window.setContentSize(NSSize(width: width, height: height))
                                for _ in 0..<3 { window.contentView?.layoutSubtreeIfNeeded() }
                                XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.height, height, accuracy: 1, label + " height recovery")
                                XCTAssertLessThanOrEqual(s.bounds.height, height, label)
                                XCTAssertEqual(doc.bounds.width, s.contentView.bounds.width, accuracy: 1, label)
                            }
                            print("SETTINGS_HEIGHT_RECOVERY \(label)")
                            #if DEBUG
                            if route == .general {
                                TableLayoutAudit.record(nav.view,context:"loaded-settings-sidebar-\(language.rawValue)-\(style.rawValue)")
                            }
                            #endif
                        }
                        if widthIndex == 0, style == .overlay, let captureDir, let rep = page.bitmapImageRepForCachingDisplay(in: page.bounds) {
                            page.cacheDisplay(in: page.bounds, to: rep)
                            let dir = URL(fileURLWithPath: captureDir, isDirectory: true)
                            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            if let png = rep.representation(using: .png, properties: [:]) {
                                try png.write(to: dir.appendingPathComponent("\(language.rawValue)-\(route.rawValue).png"))
                            }
                        }
                        let controls = visibleControls(in: doc)
                        XCTAssertFalse(controls.isEmpty, label)
                        for control in controls {
                            let bounds = control.convert(control.bounds, to: doc)
                            XCTAssertGreaterThanOrEqual(bounds.minX, -1, label)
                            XCTAssertLessThanOrEqual(bounds.maxX, doc.bounds.width + 1, label)
                            if let button = control as? NSButton, !button.title.isEmpty {
                                XCTAssertGreaterThan(bounds.width, 0, label)
                            }
                            if let recorder = control as? ClipboardShortcutRecorderButton {
                                XCTAssertLessThanOrEqual(bounds.width, recorder.intrinsicContentSize.width + 12, "Shortcut button stretches: " + label)
                            }
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func testSharedSettingsRowWrapsAtNarrowWidthAndPreservesActionControl() throws {
        let title = "An intentionally long preference title with words that should be able to wrap"
        let subtitle = String(repeating: "This long explanation describes the feature without resizing the window. ", count: 5)
        let action = NSButton(title: "Manage…", target: nil, action: nil)
        let row = SettingsUI.makeRow(title: title, subtitle: subtitle, control: action)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 400))
        row.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: host.topAnchor),
            row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        func measure(_ width: CGFloat) throws -> (CGFloat, CGFloat, CGFloat) {
            host.setFrameSize(NSSize(width: width, height: 400))
            host.layoutSubtreeIfNeeded()
            let labels = visibleControls(in: row).compactMap { $0 as? NSTextField }
            let detail = try XCTUnwrap(labels.first { $0.stringValue == subtitle })
            let body = detail.convert(detail.bounds, to: row)
            let control = action.convert(action.bounds, to: row)
            XCTAssertLessThanOrEqual(body.maxX, control.minX, "Text must not overlap action")
            XCTAssertEqual(control.maxX, width, accuracy: 1)
            XCTAssertGreaterThanOrEqual(control.width, action.intrinsicContentSize.width - 1)
            XCTAssertGreaterThan(detail.bounds.height, 0)
            print("WRAP \(width) label=\(detail.frame.size), row=\(row.frame.size), control=\(control)")
            return (detail.bounds.height, row.bounds.height, control.width)
        }
        let narrow = try measure(340), wide = try measure(760)
        XCTAssertGreaterThan(narrow.0, wide.0)
        XCTAssertGreaterThan(narrow.1, wide.1)
        XCTAssertEqual(narrow.2, wide.2, accuracy: 1)
        let again = try measure(340)
        XCTAssertEqual(again.0, narrow.0, accuracy: 1)
        let detail = try XCTUnwrap(visibleControls(in: row).compactMap { $0 as? NSTextField }.first { $0.stringValue == subtitle })
        detail.stringValue = subtitle + subtitle
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(detail.bounds.height, narrow.0, "Dynamic status text must increase height, not width")
        XCTAssertEqual(row.bounds.width, 340, accuracy: 1)
        XCTAssertEqual(action.bounds.width, narrow.2, accuracy: 1)
    }
    @MainActor
    func testGroupedSettingsActionsRemainCompactDuringResize() {
        let recorder = ClipboardShortcutRecorderButton()
        let reset = NSButton(title: "Reset", target: nil, action: nil)
        let controls = NSStackView(views: [recorder, reset])
        controls.spacing = 8
        controls.alignment = .centerY
        let row = SettingsUI.makeRow(title: "Global shortcut", subtitle: "Click to record.", control: controls)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        row.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: host.topAnchor),
            row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        host.layoutSubtreeIfNeeded()
        let compact = controls.bounds.width
        host.setFrameSize(NSSize(width: 900, height: 200))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(controls.bounds.width, compact, accuracy: 1)
        XCTAssertLessThanOrEqual(compact, recorder.intrinsicContentSize.width + reset.intrinsicContentSize.width + 12)
    }

    @MainActor
    private func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants(type, in: $0) }
    }

    @MainActor
    func testSearchJumpsToRealPreferenceRowsAndSimplifiedPresence() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        var options = original
        options[AppSettingsKey.language.storageKey] = AppLanguage.zhHans.rawValue
        options[AppSettingsKey.presenceEnabled.storageKey] = false
        options[AppSettingsKey.dockClickExcludedApps.storageKey] = try JSONEncoder().encode(
            [DockClickExcludedApp(name: "PrivateSyntheticNameMustNotIndex", bundleIdentifier: "invalid.test", path: "/nonexistent")]
        )
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(options, forName: domain)
        let controller = SettingsWindowController()
        let nav = controller.navigation
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }

        let presenceScroll = try XCTUnwrap(nav.scroll(for: .presence))
        let document = try XCTUnwrap(presenceScroll.documentView)
        XCTAssertTrue(descendants(SettingsDisclosureView.self, in: document).isEmpty, "no technical advanced panel")
        XCTAssertTrue(descendants(NSSlider.self, in: document).isEmpty, "radio thresholds are algorithm-owned")
        let popups = descendants(NSPopUpButton.self, in: document)
        XCTAssertEqual(popups.count, 2, "only device rule and unified departure duration")
        XCTAssertEqual(popups.map(\.numberOfItems).sorted(), [2, 3])

        nav.search("node_modules")
        try capture(nav.view, name: "zh-Hans-search-node-modules")
        XCTAssertTrue(nav.isSearching)
        XCTAssertEqual(nav.searchResultRoutes.first, .developer)
        XCTAssertTrue(nav.searchResultTitles.first?.contains("开发者索引优化") == true)
        nav.selectSearchResult(at: 0)
        XCTAssertEqual(nav.selectedRoute, .developer)
        try capture(nav.view, name: "zh-Hans-search-reveal")

        XCTAssertFalse(nav.isSearching)

        nav.search("RSSI")
        XCTAssertEqual(nav.searchResultRoutes.first, .presence)
        XCTAssertEqual(nav.searchResultTitles.first, "离开保护时间")
        nav.selectSearchResult(at: 0)
        XCTAssertEqual(nav.selectedRoute, .presence)
        window.contentView?.layoutSubtreeIfNeeded()
        let protection = try XCTUnwrap(descendants(SettingsPreferenceRow.self, in: document).first { $0.searchTitle == "离开保护时间" })
        XCTAssertTrue(protection.isDescendant(of: document))
        let targetRect = protection.convert(protection.bounds, to: document)
        XCTAssertTrue(presenceScroll.documentVisibleRect.intersects(targetRect), "search should actually scroll to the preference")

        nav.search("Dock hover")
        XCTAssertEqual(nav.searchResultRoutes.first, .dock)
        XCTAssertEqual(nav.searchResultTitles.first, "悬停窗口速览")
        nav.selectSearchResult(at: 0)
        XCTAssertEqual(nav.selectedRoute, .dock)
        nav.search("PrivateSyntheticNameMustNotIndex")
        XCTAssertTrue(nav.searchResultTitles.isEmpty, "never index dynamic user app/device names")
        nav.search("")
        XCTAssertEqual(nav.selectedRoute, .dock)
        XCTAssertFalse(nav.isSearching)
        nav.search("蓝牙")
        XCTAssertTrue(nav.searchResultRoutes.contains(.presence))
        XCTAssertTrue(nav.control(NSSearchField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertFalse(nav.isSearching)
        XCTAssertEqual(nav.selectedRoute, .permissions, "exact Bluetooth permission title should rank first")
        nav.search("蓝牙")
        let presenceIndex = try XCTUnwrap(nav.searchResultRoutes.firstIndex(of: .presence))
        nav.selectSearchResult(at: presenceIndex)
        XCTAssertEqual(nav.selectedRoute, .presence)

        // Search also expands the single canonical window-shortcut group.
        let dockDoc = try XCTUnwrap(nav.scroll(for: .dock)?.documentView)
        let dockAdvanced = try XCTUnwrap(descendants(SettingsDisclosureView.self, in: dockDoc).first)
        XCTAssertFalse(dockAdvanced.isExpanded)
        let snapAction = try XCTUnwrap(WindowSnapAction.allCases.first)
        nav.search(snapAction.title)
        let exactWindow = try XCTUnwrap(nav.searchResultRoutes.firstIndex(of: .dock))
        nav.selectSearchResult(at: exactWindow)
        XCTAssertTrue(dockAdvanced.isExpanded)
        XCTAssertEqual(nav.selectedRoute, .dock)
        let dockScroll = try XCTUnwrap(nav.scroll(for: .dock))
        window.contentView?.layoutSubtreeIfNeeded()
        let snapRow = try XCTUnwrap(descendants(SettingsPreferenceRow.self, in: dockDoc).first { $0.searchTitle == snapAction.title })
        XCTAssertTrue(dockScroll.documentVisibleRect.intersects(snapRow.convert(snapRow.bounds, to: dockDoc)))
        for control in visibleControls(in: dockDoc) {
            let rect = control.convert(control.bounds, to: dockDoc)
            XCTAssertGreaterThanOrEqual(rect.minX, -1)
            XCTAssertLessThanOrEqual(rect.maxX, dockDoc.bounds.width + 1)
        }

        // Repeated navigation must not change the configuration or activate
        // presence discovery just because it was searched.
        XCTAssertFalse(AppSettings.shared.presenceEnabled)
        for route in [SettingsRoute.clipboard, .shortcuts, .inputSource, .about, .general] {
            nav.selectPage(route, animated: false)
            XCTAssertEqual(nav.selectedRoute, route)
        }
    }

    func testSearchRankingMatchesAcrossTermsAndRejectsUnrelatedText() {
        let row = SettingsSearchText(title: "Hover Window List", detail: "Choose Dock windows", aliases: "Dock hover 悬停 速览")
        XCTAssertEqual(row.score(for: "hover window list"), 100)
        XCTAssertEqual(row.score(for: "HOVER"), 85)
        XCTAssertNotNil(row.score(for: "dock hover"))
        XCTAssertNotNil(row.score(for: "悬停"))
        XCTAssertNil(row.score(for: "dock unknown"))
        XCTAssertNil(row.score(for: " "))
    }

    @MainActor
    private func capture(_ view: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["FINDERX_SETTINGS_CAPTURE_DIR"] else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: dir.appendingPathComponent(name + ".png"))
        }
    }

    @MainActor
    func testEnglishSearchAndDarkAppearanceLayout() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let old = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(old, forName: domain)
        }
        var overrides = old
        overrides[AppSettingsKey.language.storageKey] = AppLanguage.en.rawValue
        overrides[AppSettingsKey.presenceEnabled.storageKey] = false
        overrides[AppSettingsKey.dockClickExcludedApps.storageKey] = try JSONEncoder().encode([DockClickExcludedApp]())
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        let controller = SettingsWindowController()
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }
        let nav = controller.navigation
        window.appearance = NSAppearance(named: .darkAqua)
        nav.selectPage(.appearance, animated: false)
        try capture(nav.view, name: "en-dark-appearance")
        nav.selectPage(.dock, animated: false)
        try capture(nav.view, name: "en-dark-dock")
        nav.search("compression level")
        XCTAssertTrue(nav.searchResultRoutes.contains(.archive))
        XCTAssertEqual(nav.searchResultTitles.first, "Compression Level")
        nav.search("hover window list")
        XCTAssertEqual(nav.searchResultTitles.first, "Hover Window List")
        XCTAssertEqual(nav.searchResultRoutes.first, .dock)
        try capture(nav.view, name: "en-dark-search")
        nav.selectSearchResult(at: 0)
        XCTAssertEqual(nav.selectedRoute, .dock)
        XCTAssertEqual(window.frame.width, SettingsNavigationController.initialSize.width, accuracy: 1)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
    }


    @MainActor
    private func descendants<T: NSView>(_ root: NSView, of type: T.Type) -> [T] {
        ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { descendants($0, of: type) }
    }

    @MainActor
    func testSidebarSelectionUsesOneGlassCapsuleAndBoundedSymbols() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController()
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }
        let nav = controller.navigation
        nav.selectPage(.general, animated: false)
        window.contentView?.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendants(nav.view, of: NSTableView.self)
            .first { $0.accessibilityLabel() == L("设置分类", "Settings categories") })
        XCTAssertEqual(table.selectionHighlightStyle, .none, "AppKit selection must not overlay our capsule")
        XCTAssertEqual(table.style, .plain)
        let capsules = descendants(table, of: GlassSelectionCapsuleView.self)
        XCTAssertEqual(capsules.count, 1)
        let capsule = try XCTUnwrap(capsules.first)
        XCTAssertFalse(capsule.isHidden)
        XCTAssertEqual(capsule.alphaValue, 1)
        let general = try XCTUnwrap(table.view(atColumn: 0, row: table.selectedRow, makeIfNecessary: true) as? NSTableCellView)
        let generalIcon = try XCTUnwrap(descendants(general, of: NSImageView.self).first)
        XCTAssertNotNil(generalIcon.image)
        XCTAssertEqual(generalIcon.imageScaling, .scaleProportionallyDown)
        XCTAssertEqual(generalIcon.contentTintColor, .labelColor)
        XCTAssertEqual(general.textField?.textColor, .labelColor)
        XCTAssertGreaterThanOrEqual(capsule.frame.height, 20)

        nav.selectPage(.presence, animated: false)
        window.contentView?.layoutSubtreeIfNeeded()
        let presence = try XCTUnwrap(table.view(atColumn: 0, row: table.selectedRow, makeIfNecessary: true) as? NSTableCellView)
        presence.layoutSubtreeIfNeeded()
        let icon = try XCTUnwrap(descendants(presence, of: NSImageView.self).first)
        let natural = try XCTUnwrap(icon.image?.size)
        let alignment = icon.alignmentRect(forFrame: icon.frame)
        // SF Symbols include optical alignment margins outside their artwork;
        // verify the actual alignment box and proportional-down raster size.
        XCTAssertEqual(alignment.width, 17, accuracy: 0.6)
        XCTAssertEqual(alignment.height, 17, accuracy: 0.6)
        let scale = min(1, icon.bounds.width / natural.width, icon.bounds.height / natural.height)
        XCTAssertLessThanOrEqual(max(natural.width, natural.height) * scale, 18)
        XCTAssertEqual(icon.imageScaling, .scaleProportionallyDown)
        XCTAssertEqual(descendants(table, of: GlassSelectionCapsuleView.self).count, 1)
        XCTAssertEqual(capsule.frame.midY, table.rect(ofRow: table.selectedRow).midY, accuracy: 1)
        nav.search("Dock")
        XCTAssertTrue(capsule.isHidden, "Global search has no selected category")
    }

    @MainActor
    func testFileSidebarUsesOnlyItsGlassSelectionCapsule() throws {
        _ = NSApplication.shared
        let sidebar = SidebarViewController()
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 220, height: 460)
        sidebar.view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendants(sidebar.view, of: NSTableView.self).first)
        XCTAssertEqual(table.style, .plain, "Source-list style can paint another selection surface")
        XCTAssertEqual(table.selectionHighlightStyle, .none)
        XCTAssertEqual(table.rowHeight, 30)
        XCTAssertEqual(table.intercellSpacing.height, 1)
        XCTAssertTrue(sidebar.tableView(table, isGroupRow: 1))
        XCTAssertFalse(sidebar.tableView(table, shouldSelectRow: 1))
        table.enclosingScrollView?.scrollerStyle = .overlay
        let capsule = try XCTUnwrap(descendants(table, of: GlassSelectionCapsuleView.self).first)
        let selectable = (0..<table.numberOfRows).filter { sidebar.tableView(table, shouldSelectRow: $0) }
        XCTAssertGreaterThanOrEqual(selectable.count, 3)
        for row in selectable.prefix(6) {
            table.scrollRowToVisible(row)
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            sidebar.view.layoutSubtreeIfNeeded()
            let cell = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)
            cell.layoutSubtreeIfNeeded()
            let icon = try XCTUnwrap(cell.imageView)
            let label = try XCTUnwrap(cell.textField)
            let iconRect = icon.convert(icon.bounds, to: table)
            let textRect = label.convert(label.bounds, to: table)
            XCTAssertFalse(capsule.isHidden)
            XCTAssertEqual(capsule.frame.midY, table.rect(ofRow: row).midY, accuracy: 1)
            XCTAssertTrue(capsule.frame.insetBy(dx: -0.5, dy: -0.5).contains(iconRect), "Glass must contain the complete leading icon at row \(row)")
            XCTAssertTrue(capsule.frame.insetBy(dx: -0.5, dy: -0.5).contains(textRect), "Glass must contain the label at row \(row)")
            XCTAssertGreaterThanOrEqual(iconRect.minX - capsule.frame.minX, 4, "Keep a comfortable leading margin inside the glass")
            let iconInSidebar=icon.convert(icon.bounds,to:sidebar.view)
            let textInSidebar=label.convert(label.bounds,to:sidebar.view)
            let glassInSidebar=capsule.convert(capsule.bounds,to:sidebar.view)
            XCTAssertEqual(glassInSidebar.minX,12,accuracy:1)
            XCTAssertEqual(sidebar.view.bounds.maxX-glassInSidebar.maxX,12,accuracy:1)
            XCTAssertEqual(iconInSidebar.minX,17,accuracy:1)
            // NSTextField's alignment rect is inset 2pt from its view frame.
            // Native screenshots independently show the glyph beginning around 44pt.
            XCTAssertEqual(textInSidebar.minX,42,accuracy:1)
            XCTAssertEqual(textInSidebar.minX+2,44,accuracy:1)
            if let eject=cell.subviews.first(where:{$0.identifier?.rawValue=="SidebarEjectButton"}) as? NSButton, eject.isHidden {
                XCTAssertLessThanOrEqual(eject.frame.width,0.5,"A hidden eject action must not reserve row text space")
            }
        }
        XCTAssertEqual(descendants(table, of: GlassSelectionCapsuleView.self).count, 1)
        if AppSettings.shared.backgroundMaterial == .liquidGlass,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
           capsule.subviews.contains(where: { !$0.isHidden && NSStringFromClass(type(of: $0)).contains("NSGlassEffectView") }) {
            XCTAssertEqual(capsule.layer?.borderWidth, 0, "Native file-sidebar glass already supplies its edge")
        }
        for width:CGFloat in [188,220,260] {
            sidebar.view.setFrameSize(NSSize(width:width,height:460))
            sidebar.view.layoutSubtreeIfNeeded()
            let row=try XCTUnwrap(selectable.first)
            table.scrollRowToVisible(row)
            table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)
            sidebar.view.layoutSubtreeIfNeeded()
            let cell=try XCTUnwrap(table.view(atColumn:0,row:row,makeIfNecessary:true) as? NSTableCellView)
            cell.layoutSubtreeIfNeeded()
            let label=try XCTUnwrap(cell.textField)
            XCTAssertEqual(label.convert(label.bounds,to:sidebar.view).minX,42,accuracy:1)
            let glass=capsule.convert(capsule.bounds,to:sidebar.view)
            XCTAssertEqual(glass.minX,12,accuracy:1)
            XCTAssertGreaterThanOrEqual(width-glass.maxX,10)
            XCTAssertGreaterThan(label.bounds.width,96,"Do not trade the native left margin for text clipping")
            let header=try XCTUnwrap(table.view(atColumn:0,row:1,makeIfNecessary:true) as? NSTableCellView)
            header.layoutSubtreeIfNeeded()
            let button=try XCTUnwrap(header.subviews.first(where:{$0 is NSButton}))
            XCTAssertEqual(button.convert(button.bounds,to:sidebar.view).minX,15,accuracy:1)
        }
        table.deselectAll(nil)
        XCTAssertTrue(capsule.isHidden)
    }

    /// Only this temporary native split-view sidebar and controlled backdrop
    /// are captured; the user's file pane or existing windows are not touched.
    @MainActor
    func testLiveFileSidebarNativeMarginAppearance() throws {
        guard let dir=ProcessInfo.processInfo.environment["FINDERX_FILE_SIDEBAR_CAPTURE_DIR"],
              CGPreflightScreenCaptureAccess(), let screen=NSScreen.main else { throw XCTSkip("Opt-in native sidebar visual") }
        let session=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]
        guard (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue != true else {throw XCTSkip("Display locked")}
        _=NSApplication.shared
        let size=CGSize(width:650,height:min(780,screen.frame.height-100))
        let frame=CGRect(x:round(screen.frame.midX-size.width/2),y:round(screen.frame.midY-size.height/2),width:size.width,height:size.height)
        let under=NSPanel(contentRect:frame.insetBy(dx:-20,dy:-30),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        under.backgroundColor=NSColor(srgbRed:0.78,green:0.66,blue:0.52,alpha:1)
        under.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+3)
        under.ignoresMouseEvents=true;under.hasShadow=false;under.collectionBehavior=[.canJoinAllSpaces,.stationary]
        let sidebar=SidebarViewController()
        let split=NSSplitViewController()
        split.addSplitViewItem(WindowChromeHelper.makeSidebarSplitItem(sidebarVC:sidebar))
        let blank=NSViewController();blank.view=NSView()
        split.addSplitViewItem(WindowChromeHelper.makeContentSplitItem(viewController:blank,minimumThickness:300))
        let panel=NSPanel(contentRect:frame,styleMask:[.titled,.resizable,.fullSizeContentView,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.titleVisibility = .hidden;panel.isOpaque=false;panel.backgroundColor = .clear
        panel.keepActiveGlassAppearance()
        panel.isReleasedWhenClosed=false;panel.ignoresMouseEvents=true
        panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+4);panel.collectionBehavior=[.canJoinAllSpaces,.stationary]
        panel.contentViewController=split
        split.splitView.setPosition(188,ofDividerAt:0)
        defer{panel.orderOut(nil);panel.close();under.orderOut(nil);under.close()}
        under.orderFrontRegardless();panel.orderFrontRegardless()
        let table=try XCTUnwrap(descendants(sidebar.view,of:NSTableView.self).first)
        table.enclosingScrollView?.scrollerStyle = .overlay
        // Allow the asynchronous, read-only location snapshot to finish.
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
        for (name,appearance) in [("light",NSAppearance.Name.aqua),("dark",.darkAqua)] {
            panel.appearance=NSAppearance(named:appearance)
            split.view.layoutSubtreeIfNeeded()
            let selectable=(0..<table.numberOfRows).filter{sidebar.tableView(table,shouldSelectRow:$0)}
            let row=try XCTUnwrap(selectable.dropFirst(2).first)
            table.deselectAll(nil)
            table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)
            RunLoop.main.run(until:Date().addingTimeInterval(0.4))
            let glass=try XCTUnwrap(descendants(table,of:GlassSelectionCapsuleView.self).first)
            XCTAssertFalse(glass.isHidden)
            XCTAssertGreaterThan(glass.alphaValue,0.9)
            XCTAssertEqual(glass.convert(glass.bounds,to:sidebar.view).minX,12,accuracy:1)
            // Crop to the sidebar itself; no adjacent personal file content.
            let sidebarRect=panel.convertToScreen(sidebar.view.convert(sidebar.view.bounds,to:nil))
            let crop=CGRect(x:sidebarRect.minX,y:sidebarRect.minY,width:sidebarRect.width,height:sidebarRect.height)
            XCTAssertTrue(under.frame.contains(crop))
            guard under.frame.contains(crop) else {continue}
            let region="\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
            let capture=Process();capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            capture.arguments=["-x","-R",region,dir+"/file-sidebar-\(name).png"]
            try capture.run();capture.waitUntilExit();XCTAssertEqual(capture.terminationStatus,0)
        }
    }

    /// Relative luminance of color-managed sRGB screenshot pixels or
    /// semantic label tokens, not a claim of whole-window WCAG certification.
    private func textContrast(_ first:NSColor,_ second:NSColor)->Double {
        func luminance(_ color:NSColor)->Double {
            guard let c=color.usingColorSpace(.sRGB) else {return 0}
            func linear(_ v:CGFloat)->Double { let x=Double(v);return x <= 0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4) }
            return 0.2126*linear(c.redComponent)+0.7152*linear(c.greenComponent)+0.0722*linear(c.blueComponent)
        }
        let bg=second.usingColorSpace(.sRGB) ?? second
        let fg=first.usingColorSpace(.sRGB) ?? first
        let alpha=fg.alphaComponent
        let composited=NSColor(srgbRed:fg.redComponent*alpha+bg.redComponent*(1-alpha),green:fg.greenComponent*alpha+bg.greenComponent*(1-alpha),blue:fg.blueComponent*alpha+bg.blueComponent*(1-alpha),alpha:1)
        let a=luminance(composited),b=luminance(bg)
        return (max(a,b)+0.05)/(min(a,b)+0.05)
    }

    @MainActor
    func testReadableSecondaryTextInLightAndDarkGlass() throws {
        let cases:[(NSAppearance.Name,CGFloat)]=[(.aqua,0.91),(.darkAqua,0.25)]
        for (name,backdrop) in cases {
            let appearance=try XCTUnwrap(NSAppearance(named:name))
            appearance.performAsCurrentDrawingAppearance {
                let bg=NSColor(srgbRed:backdrop,green:backdrop,blue:backdrop,alpha:1)
                XCTAssertGreaterThanOrEqual(textContrast(LiquidGlassTokens.readableSecondaryText,bg),4.5)

            }
        }
    }

    /// Opt-in real WindowServer visual validation. Only this controlled
    /// settings fixture plus its solid-color backdrop are captured.
    @MainActor
    func testLiveSettingsGlassOnControlledBackground() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SETTINGS_GLASS_QA"] == "1",
              CGPreflightScreenCaptureAccess(), let screen = NSScreen.main,
              NSScreen.screens.count == 1 else { throw XCTSkip("Opt-in single-display settings visual fixture") }
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var fixture = original
        fixture[AppSettingsKey.language.storageKey] = AppLanguage.zhHans.rawValue
        fixture[AppSettingsKey.presenceEnabled.storageKey] = false
        fixture[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
        fixture[AppSettingsKey.glassTranslucency.storageKey] = 0.8
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(fixture, forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let controller = SettingsWindowController()
        let window = try XCTUnwrap(controller.window)
        let bounds = screen.frame
        let size = SettingsNavigationController.initialSize
        let frame = NSRect(x: round(bounds.midX - size.width / 2), y: round(bounds.midY - size.height / 2),
                           width: size.width, height: size.height)
        let under = NSPanel(contentRect: frame.insetBy(dx: -35, dy: -35),
                            styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        under.backgroundColor = NSColor(srgbRed: 0.16, green: 0.38, blue: 0.64, alpha: 1)
        if let canvas = under.contentView {
            canvas.wantsLayer = true
            let gradient = CAGradientLayer()
            gradient.frame = canvas.bounds
            gradient.autoresizingMask = [.layerWidthSizable,.layerHeightSizable]
            gradient.startPoint = CGPoint(x: 0, y: 0)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.colors = [
                NSColor(srgbRed:0.16,green:0.32,blue:0.58,alpha:1).cgColor,
                NSColor(srgbRed:0.49,green:0.66,blue:0.71,alpha:1).cgColor,
                NSColor(srgbRed:0.85,green:0.73,blue:0.60,alpha:1).cgColor
            ]
            canvas.layer?.addSublayer(gradient)
        }
        under.isOpaque = true
        under.hasShadow = false
        under.ignoresMouseEvents = true
        under.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        under.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 6)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 7)
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        window.setFrame(frame, display: true)
        defer { window.orderOut(nil); under.orderOut(nil); under.close() }
        under.orderFrontRegardless()
        window.orderFrontRegardless()
        controller.navigation.selectPage(.general, animated: false)
        for (name, appAppearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appAppearance)
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let region = "\(Int(frame.minX)),\(Int(bounds.maxY-frame.maxY)),\(Int(frame.width)),\(Int(frame.height))"
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-R", region, "/tmp/finderx-settings-glass-\(name).png"]
            try capture.run(); capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
            let pixels=try Data(contentsOf:URL(fileURLWithPath:"/tmp/finderx-settings-glass-\(name).png"))
            let screenshot=try XCTUnwrap(NSBitmapImageRep(data:pixels))
            let scale=CGFloat(screenshot.pixelsWide)/frame.width
            func pixel(_ x:CGFloat,_ y:CGFloat)->NSColor? {screenshot.colorAt(x:Int(x*scale),y:Int(y*scale))}
            // This fixture fixes Chinese language, 900×680 layout and an
            // opaque known backdrop. Evaluate repeated high-coverage glyph
            // pixels, not antialiased edge pixels or arbitrary desktop areas.
            for (sample,rect,background) in [("section",CGRect(x:19,y:97,width:24,height:10),CGPoint(x:55,y:101)),("helper",CGRect(x:246,y:124,width:196,height:11),CGPoint(x:444,y:128))] {
                let backdrop=try XCTUnwrap(pixel(background.x,background.y))
                var histogram:[Int:Int]=[:]
                for x in Int(rect.minX*scale)..<Int(rect.maxX*scale) {
                    for y in Int(rect.minY*scale)..<Int(rect.maxY*scale) {
                        guard let color=screenshot.colorAt(x:x,y:y)?.usingColorSpace(.sRGB) else {continue}
                        let r=Int((color.redComponent*255).rounded()),g=Int((color.greenComponent*255).rounded()),b=Int((color.blueComponent*255).rounded())
                        histogram[(r<<16)|(g<<8)|b,default:0]+=1
                    }
                }
                let observed=histogram.filter{$0.value>=3}.keys.map { rgb in
                    textContrast(NSColor(srgbRed:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1),backdrop)
                }.max() ?? 0
                print("SETTINGS_GLASS_CONTRAST \(name) \(sample) \(observed)")
                XCTAssertGreaterThanOrEqual(observed,4.5,"Native \(name) \(sample) text contrast")
            }
        }
        print("SETTINGS_GLASS_QA actual WindowServer light/dark")
    }
}

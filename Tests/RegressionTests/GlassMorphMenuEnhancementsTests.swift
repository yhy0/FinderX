#if DEBUG
import AppKit
import XCTest
@testable import FinderX

final class GlassMorphMenuEnhancementsTests: XCTestCase {
    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor
    private func layout(_ menu: GlassMorphMenu, appearance: NSAppearance.Name = .aqua) throws -> NSView {
        let window = menu.fixtureWindow
        window.appearance = NSAppearance(named: appearance)
        let root = try XCTUnwrap(window.contentView)
        root.appearance = NSAppearance(named: appearance)
        root.layoutSubtreeIfNeeded()
        for view in descendants(root) {
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
        }
        return root
    }

    @MainActor
    private func fields(_ row: NSView) -> [NSTextField] {
        row.subviews.compactMap { $0 as? NSTextField }
    }

    @MainActor
    private func highlighted(_ row: NSView) -> Bool {
        row.layer?.sublayers?.contains { $0.cornerRadius == 8 && $0.opacity > 0.5 } ?? false
    }

    @MainActor
    private func resolved(_ color: NSColor, _ appearance: NSAppearance.Name) throws -> NSColor {
        var result: NSColor?
        try XCTUnwrap(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.sRGB)
        }
        return try XCTUnwrap(result)
    }

    private func composite(_ fg: NSColor, _ bg: [CGFloat]) -> [CGFloat] {
        let a = fg.alphaComponent
        return [
            fg.redComponent * a + bg[0] * (1 - a),
            fg.greenComponent * a + bg[1] * (1 - a),
            fg.blueComponent * a + bg[2] * (1 - a)
        ]
    }

    private func luminance(_ c: [CGFloat]) -> CGFloat {
        let v = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
    }

    @MainActor
    private func contrast(_ color: NSColor, appearance: NSAppearance.Name, highlighted: Bool = false) throws -> CGFloat {
        let base: [CGFloat] = appearance == .darkAqua ? [0.25, 0.25, 0.25] : [0.91, 0.91, 0.91]
        var background = base
        if highlighted {
            let accent = try resolved(NSColor.controlAccentColor.withAlphaComponent(0.16), appearance)
            background = composite(accent, base)
        }
        let fg = luminance(composite(try resolved(color, appearance), background))
        let bg = luminance(background)
        return (max(fg, bg) + 0.05) / (min(fg, bg) + 0.05)
    }

    @MainActor
    private func sendKey(_ code: UInt16, _ characters: String, to menu: GlassMorphMenu) throws {
        let window = menu.fixtureWindow
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code))
        window.keyDown(with: event)
    }

    @MainActor
    private func drainEvents() {
        let end = Date().addingTimeInterval(0.08)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    @MainActor
    func testTrailingHintsAlignRightWithoutOverlappingTitlesOrCheckmarks() throws {
        _ = NSApplication.shared
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for width: CGFloat in [168, 220, 300] {
                let menu = GlassMorphMenu.accessibilityFixture(items: [
                    .action(title: "ZIP", symbol: "doc.zipper", trailingHint: ".zip", handler: {}),
                    .action(title: String(repeating: "Very long file name ", count: 5),
                            subtitle: String(repeating: "Long subtitle ", count: 5),
                            symbol: "folder", isSelected: true, trailingHint: "4.1 MB", handler: {}),
                    .action(title: "Long hint", symbol: "doc", isSelected: true,
                            trailingHint: String(repeating: "PNG ", count: 20), handler: {})
                ], width: width)
                defer { menu.dismiss(animated: false) }
                _ = try layout(menu, appearance: appearance)

                for (index, row) in menu.accessibilityFixtureRows.enumerated() {
                    let context = "\(appearance.rawValue), width \(width), row \(index)"
                    let hint = try XCTUnwrap(row.trailingHintLabel, context)
                    XCTAssertEqual(hint.alignment, .right, context)
                    XCTAssertEqual(hint.lineBreakMode, .byTruncatingTail, context)
                    XCTAssertEqual(hint.maximumNumberOfLines, 1, context)
                    XCTAssertGreaterThan(hint.frame.width, 0, context)
                    XCTAssertTrue(row.bounds.insetBy(dx: -0.5, dy: -0.5).contains(hint.frame), context)
                    for text in fields(row) where text !== hint {
                        XCTAssertLessThanOrEqual(text.frame.maxX + 7.5, hint.frame.minX, context)
                        XCTAssertEqual(text.lineBreakMode, .byTruncatingTail, context)
                    }
                    if index == 0 {
                        XCTAssertEqual(hint.frame.maxX, row.bounds.maxX - 10, accuracy: 2, context)
                        XCTAssertEqual(hint.stringValue, ".zip")
                    } else {
                        let check = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.last, context)
                        XCTAssertLessThanOrEqual(hint.frame.maxX, check.frame.minX, context)
                        XCTAssertEqual(hint.frame.maxX, check.frame.minX - 6, accuracy: 2, context)
                    }
                    XCTAssertTrue(row.toolTip?.contains(hint.stringValue) == true, context)
                }
                XCTAssertEqual(menu.accessibilityFixtureRows[1].bounds.height, 38)
            }
        }
    }

    @MainActor
    func testTrailingHintContrastIncreasesWhenHighlightedInBothAppearances() throws {
        _ = NSApplication.shared
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let menu = GlassMorphMenu.accessibilityFixture(items: [
                .action(title: "Convert", trailingHint: "PNG", handler: {}),
                .action(title: "Disabled", isEnabled: false, trailingHint: "PDF", handler: {})
            ])
            defer { menu.dismiss(animated: false) }
            _ = try layout(menu, appearance: appearance)
            let row = menu.accessibilityFixtureRows[0]
            let hint = try XCTUnwrap(row.trailingHintLabel)
            let normal = try XCTUnwrap(hint.textColor)
            let normalContrast = try contrast(normal, appearance: appearance)
            XCTAssertGreaterThanOrEqual(normalContrast, 4.5)

            row.setHighlighted(true)
            XCTAssertTrue(highlighted(row))
            let active = try XCTUnwrap(hint.textColor)
            XCTAssertNotEqual(try resolved(normal, appearance), try resolved(active, appearance))
            XCTAssertGreaterThanOrEqual(try contrast(active, appearance: appearance, highlighted: true), 4.5)
            XCTAssertGreaterThan(try contrast(active, appearance: appearance), normalContrast)

            row.setHighlighted(false)
            XCTAssertEqual(try resolved(try XCTUnwrap(hint.textColor), appearance), try resolved(normal, appearance))

            let disabled = menu.accessibilityFixtureRows[1]
            let disabledColor = try resolved(try XCTUnwrap(disabled.trailingHintLabel?.textColor), appearance)
            disabled.setHighlighted(true)
            XCTAssertFalse(highlighted(disabled))
            XCTAssertEqual(try resolved(try XCTUnwrap(disabled.trailingHintLabel?.textColor), appearance), disabledColor)
        }
    }

    @MainActor
    func testKeyboardFooterFitsNarrowAndStandardMenusInBothLanguagesAndAppearances() throws {
        _ = NSApplication.shared
        let previousLanguage = AppSettings.shared.language
        defer { AppSettings.shared.language = previousLanguage }
        for language in [AppLanguage.zhHans, .en] {
            AppSettings.shared.language = language
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                for width: CGFloat in [120, 168, 204, 220, 300] {
                    let menu = GlassMorphMenu.accessibilityFixture(items: [
                        .action(title: "Open", handler: {}),
                        .action(title: "Copy", trailingHint: "3", handler: {})
                    ], width: width)
                    defer { menu.dismiss(animated: false) }
                    let root = try layout(menu, appearance: appearance)
                    let context = "\(language.rawValue), \(appearance.rawValue), width \(width)"
                    let footer = try XCTUnwrap(descendants(root).compactMap { $0 as? GlassMorphMenuKeyboardFooter }.first, context)
                    let full = language == .en ? "↑↓ Pick · ⏎ Do it · Esc Close" : "↑↓ 选择 · ⏎ 执行 · Esc 关闭"
                    XCTAssertFalse(footer.isHidden, context)
                    XCTAssertEqual(footer.frame.height, GlassMorphMenuKeyboardFooter.height, accuracy: 0.5, context)
                    XCTAssertEqual(footer.convert(footer.bounds, to: root).minY, root.bounds.minY, accuracy: 0.5, context)
                    XCTAssertTrue(footer.bounds.contains(footer.label.frame), context)
                    XCTAssertEqual(footer.label.maximumNumberOfLines, 1, context)
                    XCTAssertLessThanOrEqual(footer.label.intrinsicContentSize.width, footer.label.bounds.width + 1, context)
                    for key in ["↑", "↓", "⏎", "Esc"] {
                        XCTAssertTrue(footer.label.stringValue.contains(key), context + ": " + footer.label.stringValue)
                    }
                    XCTAssertEqual(footer.toolTip, full, context)
                    XCTAssertEqual(footer.accessibilityLabel(), full, context)
                    if width == 300 { XCTAssertEqual(footer.label.stringValue, full, context) }
                    let footerRect = footer.convert(footer.bounds, to: root)
                    for row in menu.accessibilityFixtureRows {
                        XCTAssertGreaterThanOrEqual(row.convert(row.bounds, to: root).minY, footerRect.maxY, context)
                    }
                    XCTAssertGreaterThanOrEqual(try contrast(try XCTUnwrap(footer.label.textColor), appearance: appearance), 4.5, context)

                    footer.applyAppearance(reduceTransparency: true, increaseContrast: false)
                    XCTAssertEqual(footer.layer?.backgroundColor?.alpha, 1, context)
                    footer.applyAppearance(reduceTransparency: false, increaseContrast: false)
                    XCTAssertEqual(footer.layer?.backgroundColor?.alpha, 0, context)

                    let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
                    root.cacheDisplay(in: root.bounds, to: rep)
                    XCTAssertGreaterThan(rep.pixelsWide, 0, context)
                    let audit = DesignSystemComplianceAudit.inspect(root, context: context)
                    XCTAssertEqual(audit.truncatedWithoutFullTooltip, 0, context + ": " + audit.findings.joined(separator: "; "))
                }
            }
        }
    }

    @MainActor
    func testAdvertisedKeyboardKeysNavigateExecuteAndClose() throws {
        _ = NSApplication.shared
        var executed: [String] = []
        var dismissed = 0
        let items: [GlassMorphMenuItem] = [
            .sectionHeader("Actions"),
            .action(title: "First", handler: { executed.append("first") }),
            .action(title: "Disabled", isEnabled: false, handler: { executed.append("disabled") }),
            .separator(),
            .action(title: "Second", isSelected: true, trailingHint: ".zip", handler: { executed.append("second") }),
            .action(title: "Third", handler: { executed.append("third") })
        ]
        let menu = GlassMorphMenu.accessibilityFixture(items: items)
        defer { menu.dismiss(animated: false) }
        let root = try layout(menu)
        let rows = menu.accessibilityFixtureRows
        XCTAssertEqual(rows.count, 4)
        XCTAssertFalse(descendants(root).contains { ($0 as? NSTextField)?.isEditable == true })

        try sendKey(36, "\r", to: menu)
        drainEvents()
        XCTAssertTrue(executed.isEmpty, "Return does nothing until an enabled row is selected")

        try sendKey(125, "\u{F701}", to: menu)
        XCTAssertEqual(rows.map(highlighted), [true, false, false, false])
        try sendKey(125, "\u{F701}", to: menu)
        XCTAssertEqual(rows.map(highlighted), [false, false, true, false])
        try sendKey(126, "\u{F700}", to: menu)
        XCTAssertEqual(rows.map(highlighted), [true, false, false, false])
        try sendKey(126, "\u{F700}", to: menu)
        XCTAssertEqual(rows.map(highlighted), [false, false, false, true])
        try sendKey(36, "\r", to: menu)
        try sendKey(36, "\r", to: menu)
        drainEvents()
        XCTAssertEqual(executed, ["third"], "Only advertised execution; repeated Return must not run twice")

        let escapeMenu = GlassMorphMenu.present(
            items: items, anchorScreenRect: NSRect(x: 100, y: 300, width: 100, height: 30),
            onDismiss: { dismissed += 1 })
        let presented = try XCTUnwrap(escapeMenu)
        defer { presented.dismiss(animated: false) }
        let escapeRoot = try layout(presented)
        XCTAssertTrue(descendants(escapeRoot).contains { $0 is GlassMorphMenuKeyboardFooter })
        try sendKey(125, "\u{F701}", to: presented)
        try sendKey(53, "\u{1b}", to: presented)
        let end = Date().addingTimeInterval(1.5)
        while dismissed == 0, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(dismissed, 1)
        XCTAssertFalse(GlassMorphMenu.isActive)
        XCTAssertFalse(presented.fixtureWindow.isVisible)
        drainEvents()
        XCTAssertEqual(executed, ["third"], "Escape closes without executing an action")
    }

    @MainActor
    func testLegacyItemsAndOptionalFooterRemainBackwardCompatible() throws {
        _ = NSApplication.shared
        let legacy = GlassMorphMenuItem.action(title: "Legacy", subtitle: "Existing subtitle", handler: {})
        XCTAssertNil(legacy.trailingHint)
        XCTAssertEqual(GlassMorphMenuItem.sectionHeader("Header").trailingHint, nil)
        let items: [GlassMorphMenuItem] = [
            legacy,
            .action(title: "Checked", isSelected: true, handler: {}),
            .action(title: "Empty hint", trailingHint: "", handler: {})
        ]
        let shown = GlassMorphMenu.accessibilityFixture(items: items)
        let hidden = GlassMorphMenu.accessibilityFixture(items: items, showKeyboardHints: false)
        defer { shown.dismiss(animated: false); hidden.dismiss(animated: false) }
        let shownRoot = try layout(shown)
        let hiddenRoot = try layout(hidden)
        XCTAssertTrue(descendants(shownRoot).contains { $0 is GlassMorphMenuKeyboardFooter })
        XCTAssertFalse(descendants(hiddenRoot).contains { $0 is GlassMorphMenuKeyboardFooter })
        XCTAssertEqual(hiddenRoot.bounds.height, 30 + 30 + 38 + 4 + 14, accuracy: 0.5)
        XCTAssertEqual(shownRoot.bounds.height - hiddenRoot.bounds.height, GlassMorphMenuKeyboardFooter.height, accuracy: 0.5)

        for row in shown.accessibilityFixtureRows {
            XCTAssertNil(row.trailingHintLabel)
            XCTAssertNil(row.toolTip)
            XCTAssertFalse(row.accessibilityLabel()?.contains(",") ?? true)
        }
        XCTAssertEqual(shown.accessibilityFixtureRows[0].accessibilityLabel(), "Legacy")
        XCTAssertEqual(shown.accessibilityFixtureRows[0].accessibilityHelp(), "Existing subtitle")
        XCTAssertEqual(fields(shown.accessibilityFixtureRows[0]).map(\.stringValue), ["Legacy", "Existing subtitle"])

        shown.updateTrailingHints([0: "2 items", 99: "ignored"])
        _ = try layout(shown)
        let dynamic = try XCTUnwrap(shown.accessibilityFixtureRows[0].trailingHintLabel)
        XCTAssertEqual(dynamic.stringValue, "2 items")
        for text in fields(shown.accessibilityFixtureRows[0]) where text !== dynamic {
            XCTAssertLessThanOrEqual(text.frame.maxX, dynamic.frame.minX)
        }
        shown.dismiss(animated: false)
        shown.updateTrailingHints([0: "late"])
        XCTAssertEqual(dynamic.stringValue, "2 items")
    }

    @MainActor
    func testLongMenuKeepsFooterFixedAndDisabledMenuOnlyAdvertisesEscape() throws {
        _ = NSApplication.shared
        let menu = GlassMorphMenu.accessibilityFixture(items: (0..<30).map { index in
            .action(title: "Item \(index)", trailingHint: "\(index + 1)", handler: {})
        })
        defer { menu.dismiss(animated: false) }
        let root = try layout(menu)
        XCTAssertLessThanOrEqual(root.bounds.height, 380.5)
        let scroll = try XCTUnwrap(descendants(root).compactMap { $0 as? NSScrollView }.first)
        let footer = try XCTUnwrap(descendants(root).compactMap { $0 as? GlassMorphMenuKeyboardFooter }.first)
        let before = footer.convert(footer.bounds, to: root)
        XCTAssertGreaterThanOrEqual(scroll.convert(scroll.bounds, to: root).minY, before.maxY - 0.5)
        try sendKey(126, "\u{F700}", to: menu)
        _ = try layout(menu)
        XCTAssertTrue(highlighted(try XCTUnwrap(menu.accessibilityFixtureRows.last)))
        XCTAssertEqual(footer.convert(footer.bounds, to: root), before)

        let disabled = GlassMorphMenu.accessibilityFixture(items: [
            .action(title: "Empty", isEnabled: false, handler: {})
        ])
        defer { disabled.dismiss(animated: false) }
        let disabledRoot = try layout(disabled)
        let disabledFooter = try XCTUnwrap(descendants(disabledRoot).compactMap { $0 as? GlassMorphMenuKeyboardFooter }.first)
        XCTAssertEqual(disabledFooter.label.stringValue, L("Esc 关闭", "Esc Close"))
    }

    func testClipboardSourceCountsRespectTypeSearchAndIncludeUnattributedItemsInTotal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXMenuCounts-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = ClipboardDatabase(storageDirectory: directory)
        for index in 0..<6 {
            _ = try WorkflowFixtures.record(index < 4 ? "match \(index)" : "other \(index)", serial: index, db: db)
        }
        let anonymous = ClipboardDatabase.CapturePayload(
            uniqueHash: "anonymous", kind: .text,
            pasteboardTypeRaw: NSPasteboard.PasteboardType.string.rawValue,
            rawData: Data("match anonymous".utf8), inlineText: "match anonymous",
            previewText: "match anonymous", lineCount: 1,
            sourceAppName: "", sourceBundleID: "", sourceAppPath: "", fileExtension: nil)
        XCTAssertNotNil(db.insertCapture(anonymous))

        let loaded = await db.sourceFilterCountsAsync(kind: .text, pinnedOnly: false, search: "match")
        let counts = try XCTUnwrap(loaded)
        XCTAssertEqual(counts.total, db.countItems(kind: .text, search: "match"))
        XCTAssertEqual(counts.total, 5)
        for index in 0..<3 {
            let app = "Fixture \(index)"
            XCTAssertEqual(counts.bySource[app] ?? 0, db.countItems(kind: .text, sourceAppName: app, search: "match"))
        }
        let none = await db.sourceFilterCountsAsync(kind: .image, pinnedOnly: false, search: nil)
        XCTAssertEqual(none?.total, 0)
        XCTAssertTrue(none?.bySource.isEmpty == true)
    }

    @MainActor
    func testNativeContextMenuShowsActualMediaOutputFormats() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXMenuContext-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var files: [FileItem] = []
        for name in ["one.png", "two.png"] {
            let url = directory.appendingPathComponent(name)
            try Data([0]).write(to: url)
            files.append(try XCTUnwrap(FileItem(url: url)))
        }
        let handler = FinderContextMenuActions(directory: directory, openPane: { _, _ in nil })
        let menu = ContextMenuBuilder.buildMenu(for: files, handler: handler)
        let media: [NSMenuItem] = menu.items.flatMap { (item: NSMenuItem) -> [NSMenuItem] in item.submenu?.items ?? [] }
        let combined = try XCTUnwrap(media.first { item in
            if let action = item.representedObject as? MediaQuickAction, case .imagesToPDF = action { return true }
            return false
        })
        if #available(macOS 14.0, *) {
            XCTAssertEqual(combined.badge?.stringValue, L("2 项 → 1 PDF", "2 → 1 PDF"))
            let png = try XCTUnwrap(media.first { item in
                if let action = item.representedObject as? MediaQuickAction, case .convertImage(.png) = action { return true }
                return false
            })
            XCTAssertEqual(png.badge?.stringValue, ".png")
        } else {
            XCTAssertTrue(combined.title.contains("PDF"))
        }
    }
    @MainActor
    func testWorkspaceLayoutIconsAndOrientationHintsInBothLanguagesAndAppearances() throws {
        _ = NSApplication.shared
        let symbols: [WorkspaceLayout: String] = [
            .one: "rectangle", .two: "rectangle.split.2x1",
            .twoVertical: "rectangle.split.1x2", .four: "square.grid.2x2"
        ]
        for english in [false, true] {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                for selected in WorkspaceLayout.allCases {
                    let items: [GlassMorphMenuItem] = WorkspaceLayout.allCases.map { layout in
                        let title: String
                        var hint: String?
                        switch layout {
                        case .one: title = english ? "One Pane" : "一分区"
                        case .two:
                            title = english ? "Two Panes" : "二分区"
                            hint = english ? "Side by Side" : "左右"
                        case .twoVertical:
                            title = english ? "Two Panes" : "二分区"
                            hint = english ? "Top & Bottom" : "上下"
                        case .three: title = english ? "Three Panes" : "三分区"
                        case .four: title = english ? "Four Panes" : "四分区"
                        }
                        var item = GlassMorphMenuItem.action(
                            title: title, symbol: symbols[layout],
                            image: layout == .three ? layout.image() : nil,
                            isSelected: layout == selected, trailingHint: hint, handler: {})
                        item.reservesCheckmarkSpace = hint != nil
                        return item
                    }
                    let menu = GlassMorphMenu.accessibilityFixture(items: items, width: english ? 248 : 220)
                    defer { menu.dismiss(animated: false) }
                    let root = try layout(menu, appearance: appearance)
                    let rows = menu.accessibilityFixtureRows
                    XCTAssertEqual(rows.count, 5)
                    let firstTitle = try XCTUnwrap(fields(rows[0]).first)
                    var hintPositions: [CGFloat] = []
                    for (index, row) in rows.enumerated() {
                        let current = WorkspaceLayout.allCases[index]
                        let context = "english=\(english), \(appearance.rawValue), selected=\(selected), row=\(current)"
                        let title = try XCTUnwrap(fields(row).first)
                        let icon = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
                        XCTAssertEqual(title.frame.minX, firstTitle.frame.minX, accuracy: 0.5, context)
                        XCTAssertGreaterThanOrEqual(title.frame.width + 1, title.intrinsicContentSize.width, context)
                        XCTAssertEqual(icon.alignmentRect(forFrame: icon.frame).size, NSSize(width: 16, height: 16), context)
                        XCTAssertEqual(icon.contentTintColor, current == selected ? .controlAccentColor : .secondaryLabelColor, context)
                        if current == .three {
                            XCTAssertEqual(icon.image?.isTemplate, true, context)
                            XCTAssertEqual(icon.image?.size, NSSize(width: 18, height: 14), context)
                        }
                        if let hint = row.trailingHintLabel {
                            hintPositions.append(hint.frame.maxX)
                            XCTAssertGreaterThanOrEqual(hint.frame.width + 1, hint.intrinsicContentSize.width, context)
                            XCTAssertLessThanOrEqual(title.frame.maxX, hint.frame.minX, context)
                            let images = row.subviews.compactMap { $0 as? NSImageView }
                            if current == selected {
                                XCTAssertEqual(images.count, 2, context)
                                let check = try XCTUnwrap(images.last)
                                XCTAssertLessThanOrEqual(hint.frame.maxX, check.frame.minX, context)
                            }
                        }
                    }
                    XCTAssertEqual(hintPositions.count, 2)
                    if hintPositions.count == 2 {
                        XCTAssertEqual(hintPositions[0], hintPositions[1], accuracy: 0.5)
                    }

                    if let directory = ProcessInfo.processInfo.environment["FINDERX_LAYOUT_MENU_RENDER_DIR"], !english {
                        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
                        root.cacheDisplay(in: root.bounds, to: rep)
                        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                        let name = "menu-\(selected.rawValue)-\(appearance == .darkAqua ? "dark" : "light").png"
                        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
                    }
                }
            }
        }
    }
}
#endif

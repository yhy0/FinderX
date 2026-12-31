import AppKit
import XCTest
@testable import FinderX

final class ConcentricGeometryTests: XCTestCase {

    // MARK: - LiquidGlassTokens Radius & ContainerGeometry

    func testRadiusTokensAndConcentricDerivation() {
        XCTAssertEqual(LiquidGlassTokens.Radius.small, 6)
        XCTAssertEqual(LiquidGlassTokens.Radius.card, 10)
        XCTAssertEqual(LiquidGlassTokens.Radius.largePanel, 26)
        XCTAssertEqual(LiquidGlassTokens.Radius.primaryPanel, 22)
        XCTAssertEqual(LiquidGlassTokens.Radius.popover, 20)
        XCTAssertEqual(LiquidGlassTokens.Radius.menu, 14)
        XCTAssertEqual(LiquidGlassTokens.Radius.sectionCard, 14)
        XCTAssertEqual(LiquidGlassTokens.Spacing.menuInset, 6)

        // Concentric math: max(min, outer - inset)
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 26, inset: 12), 14)
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 22, inset: 8), 14)
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 20, inset: 8), 12)
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 14, inset: 6), 8)
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 12, inset: 4), 8)
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 14, inset: 2), 12)

        // Minimum floor clamping
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 8, inset: 10), 4)
        XCTAssertEqual(LiquidGlassTokens.Radius.concentric(outer: 8, inset: 10, min: 2), 2)
    }

    func testCapsuleRadiusDerivation() {
        XCTAssertEqual(LiquidGlassTokens.Radius.capsule(CGSize(width: 680, height: 56)), 28)
        XCTAssertEqual(LiquidGlassTokens.Radius.capsule(CGSize(width: 52, height: 52)), 26)
        XCTAssertEqual(LiquidGlassTokens.Radius.capsule(CGSize(width: 24, height: 100)), 12)
        XCTAssertEqual(LiquidGlassTokens.Radius.capsule(CGSize(width: -10, height: 20)), 0)
    }

    func testContainerGeometryAndNestedDerivation() {
        let drawer = LiquidGlassTokens.ContainerGeometry(
            outerRadius: LiquidGlassTokens.Radius.largePanel,
            inset: LiquidGlassTokens.Spacing.related
        )
        XCTAssertEqual(drawer.outerRadius, 26)
        XCTAssertEqual(drawer.inset, 12)
        XCTAssertEqual(drawer.innerRadius, 14)
        XCTAssertEqual(drawer.contentSpine, 12)

        let card = drawer.nested(inset: 2, contentInset: 12)
        XCTAssertEqual(card.outerRadius, 14)
        XCTAssertEqual(card.inset, 2)
        XCTAssertEqual(card.innerRadius, 12)
        XCTAssertEqual(card.contentSpine, 14)

        let menu = LiquidGlassTokens.ContainerGeometry(
            outerRadius: LiquidGlassTokens.Radius.menu,
            inset: LiquidGlassTokens.Spacing.menuInset,
            contentInset: 10
        )
        XCTAssertEqual(menu.innerRadius, 8)
        XCTAssertEqual(menu.contentSpine, 16)
    }

    // MARK: - P0 Component Geometry Assertions

    func testDockHoverGeometryTokensAndMetrics() throws {
        XCTAssertEqual(DockHoverGeometry.panelRadius, 20)
        XCTAssertEqual(DockHoverGeometry.panelInset, 8)
        XCTAssertEqual(DockHoverGeometry.cardRadius, 12)
        XCTAssertEqual(DockHoverGeometry.wellInset, 4)
        XCTAssertEqual(DockHoverGeometry.wellRadius, 8)

        let metrics = try XCTUnwrap(DockHoverLayout.cardMetrics(
            rowCount: 2,
            available: CGSize(width: 800, height: 600),
            preferredCardWidth: 150
        ))
        // 2 * 150 + 8 gap + 16 horizontal panel inset = 324
        XCTAssertEqual(metrics.width, 324)
        // 54 cardHeight + 38 header chrome (8 top + 17 header + 5 spacing + 8 bottom) = 92
        XCTAssertEqual(metrics.height, 92)
    }

    @MainActor
    func testGlassMorphMenuMixedIconAndPureTextTitleAlignment() throws {
        _ = NSApplication.shared

        // Mixed menu: iconless rows must reserve the icon slot so all titles share the same x coordinate.
        let mixedItems: [GlassMorphMenuItem] = [
            .action(title: "With Icon", symbol: "star.fill") {},
            .action(title: "Without Icon") {},
            .separator(),
            .action(title: "Another Icon", symbol: "trash") {}
        ]
        let mixedMenu = GlassMorphMenu.accessibilityFixture(items: mixedItems, width: 220, showKeyboardHints: true)
        let mixedRows = mixedMenu.accessibilityFixtureRows
        XCTAssertEqual(mixedRows.count, 3)
        mixedRows.first?.window?.contentView?.layoutSubtreeIfNeeded()

        func titleField(in row: NSView) -> NSTextField? {
            row.subviews.compactMap { $0 as? NSTextField }.first
        }

        let withIconTitle = try XCTUnwrap(titleField(in: mixedRows[0]))
        let withoutIconTitle = try XCTUnwrap(titleField(in: mixedRows[1]))
        XCTAssertEqual(withIconTitle.alignmentRect(forFrame: withIconTitle.frame).minX, 34, accuracy: 0.5,
                       "Icon row title should start at 10 (row inset) + 16 (icon) + 8 (gap) = 34")
        XCTAssertEqual(withIconTitle.frame.minX, withoutIconTitle.frame.minX, accuracy: 0.5,
                       "Mixed icon/text menu must align titles by reserving the icon slot")

        // Pure-text menu: titles start at rowContentInset (10pt inside 6pt-inset row => 16pt spine).
        let textOnlyItems: [GlassMorphMenuItem] = [
            .action(title: "Alpha") {},
            .action(title: "Beta") {}
        ]
        let textOnlyMenu = GlassMorphMenu.accessibilityFixture(items: textOnlyItems, width: 220, showKeyboardHints: true)
        let textOnlyRows = textOnlyMenu.accessibilityFixtureRows
        textOnlyRows.first?.window?.contentView?.layoutSubtreeIfNeeded()
        let alphaTitle = try XCTUnwrap(titleField(in: textOnlyRows[0]))
        XCTAssertEqual(alphaTitle.alignmentRect(forFrame: alphaTitle.frame).minX, 10, accuracy: 0.5,
                       "Pure-text menu should not reserve icon space (6pt stack inset + 10pt row inset = 16pt spine)")
    }

    @MainActor
    func testDockHoverPreviewCardConcentricRadiiAndTitleAlignment() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let anchor = CGRect(x: screen.visibleFrame.midX - 24, y: screen.frame.minY + 4, width: 48, height: 48)
        let panel = try XCTUnwrap(hover.renderThumbnailFixture(
            anchor: anchor,
            screen: screen,
            count: 2,
            permissionGranted: true
        ))
        panel.contentView?.layoutSubtreeIfNeeded()
        let cards = hover.thumbnailFixtureCards
        XCTAssertEqual(cards.count, 2)

        for card in cards {
            let well = try XCTUnwrap(card.subviews.first { $0.identifier?.rawValue == "dockHover.previewWell" })
            let title = try XCTUnwrap(card.subviews.first { $0.identifier?.rawValue == "dockHover.cardTitle" })
            XCTAssertEqual(card.layer?.cornerRadius ?? -1, 12, accuracy: 0.5)
            XCTAssertEqual(well.layer?.cornerRadius ?? -1, 8, accuracy: 0.5)
            XCTAssertEqual(well.frame.minX, 4, accuracy: 0.5)
            XCTAssertEqual(title.frame.minX, well.frame.minX, accuracy: 0.5,
                           "Card title leading edge must align with thumbnail well leading edge")
        }
    }

    // MARK: - P1 Concentric Geometry & Alignment

    @MainActor
    func testSpaceRoundedCardViewExplicitGeometryAndComplianceAudit() {
        let legacy = SpaceRoundedCardView(cornerRadius: 14, showsBorder: true)
        legacy.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        legacy.layoutSubtreeIfNeeded()
        XCTAssertNil(legacy.explicitGeometry)
        XCTAssertEqual(legacy.layer?.cornerRadius ?? -1, LiquidGlassTokens.Radius.card, accuracy: 0.5,
                       "Legacy initializer must keep normalizing >6 radii to card (10pt)")

        let sectionGeometry = LiquidGlassTokens.ContainerGeometry(
            outerRadius: LiquidGlassTokens.Radius.sectionCard,
            inset: LiquidGlassTokens.Spacing.tight
        )
        XCTAssertEqual(sectionGeometry.outerRadius, 14)
        XCTAssertEqual(sectionGeometry.innerRadius, 10)

        let sectionCard = SpaceRoundedCardView(geometry: sectionGeometry, showsBorder: true, isInteractive: true)
        sectionCard.frame = CGRect(x: 0, y: 0, width: 240, height: 120)
        sectionCard.layoutSubtreeIfNeeded()
        XCTAssertEqual(sectionCard.explicitGeometry, sectionGeometry)
        XCTAssertEqual(sectionCard.layer?.cornerRadius ?? -1, 14, accuracy: 0.5)

        let host = NSView(frame: CGRect(x: 0, y: 0, width: 260, height: 140))
        host.addSubview(sectionCard)
        let cleanAudit = DesignSystemComplianceAudit.inspect(host, context: "p1.sectionCard.clean")
        XCTAssertEqual(cleanAudit.cardCount, 1)
        XCTAssertEqual(cleanAudit.inconsistentCardRadius, 0,
                       "Explicitly-configured 14pt section cards must be accepted by DesignSystemComplianceAudit")

        // Stray/unregistered corner radius must still be caught.
        sectionCard.layer?.cornerRadius = 17
        let strayAudit = DesignSystemComplianceAudit.inspect(host, context: "p1.sectionCard.stray")
        XCTAssertEqual(strayAudit.inconsistentCardRadius, 1,
                       "Stray card radius that disagrees with explicitGeometry must still be flagged")
    }

    @MainActor
    func testControlCenterConcentricGeometryAndAlignment() throws {
        let g = FinderXControlCenter.panelGeometry
        XCTAssertEqual(g.outerRadius, 26)
        XCTAssertEqual(g.inset, 12)
        XCTAssertEqual(g.innerRadius, 14)
        XCTAssertEqual(g.contentSpine, 24)

        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let cc = FinderXControlCenter()
        defer { cc.close() }
        let displays = [
            DisplayBrightnessService.Display(
                id: 1,
                name: "Built-in",
                identity: "builtin-1",
                builtIn: true,
                level: 0.75,
                route: .native
            )
        ]
        let panel = try XCTUnwrap(cc.presentFixture(screen: screen, notch: nil, appearance: nil, displays: displays))
        panel.contentView?.layoutSubtreeIfNeeded()

        let glass = try XCTUnwrap(panel.contentView as? ReadableLiquidGlassCapsuleView)
        XCTAssertEqual(glass.testCornerRadius, 26, accuracy: 0.5)

        let contentStack = try XCTUnwrap(cc.fixtureContent as? NSStackView)
        let stackOriginInGlass = contentStack.convert(contentStack.bounds, to: glass.contentContainer)
        XCTAssertEqual(stackOriginInGlass.minX, 12, accuracy: 0.5,
                       "Control Center content stack must be inset by 12pt")

        // Collect all BentoGlassCardView descendants and verify unified 14pt inner radius.
        func descendants(of view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { descendants(of: $0) }
        }
        let allViews = descendants(of: contentStack)
        let bentoCards = allViews.filter { String(describing: type(of: $0)) == "BentoGlassCardView" }
        XCTAssertGreaterThanOrEqual(bentoCards.count, 3)
        for card in bentoCards {
            XCTAssertEqual(card.layer?.cornerRadius ?? -1, 14, accuracy: 0.5,
                           "Every Control Center bento card must use concentric 14pt radius")
        }

        // Top header title should align to the 24pt content spine (12pt stack inset + 12pt header edgeInset).
        if let headerRow = contentStack.arrangedSubviews.first as? NSStackView,
           let titleField = headerRow.arrangedSubviews.first as? NSTextField {
            let titleRect = titleField.convert(titleField.alignmentRect(forFrame: titleField.bounds), to: glass.contentContainer)
            XCTAssertEqual(titleRect.minX, 24, accuracy: 2.5,
                           "Control Center top title must align to the 24pt content spine")
        } else {
            XCTFail("Expected headerRow with leading title NSTextField")
        }
    }

    @MainActor
    func testDynamicIslandExpandedDropZoneConcentricGeometry() throws {
        let g = DynamicIslandDropZoneView.dropZoneGeometry
        XCTAssertEqual(g.outerRadius, 20)
        XCTAssertEqual(g.inset, 8)
        XCTAssertEqual(g.innerRadius, 12)

        let view = DynamicIslandDropZoneView(frame: CGRect(x: 0, y: 0, width: 356, height: 68))
        view.configure(convertURLs: nil, attachedToBlackNotch: false)
        view.layoutSubtreeIfNeeded()

        let dropStack = try XCTUnwrap(view.subviews.compactMap { $0 as? NSStackView }.first { !$0.isHidden })
        XCTAssertEqual(dropStack.frame.minX, 8, accuracy: 0.5, "Horizontal inset must be 8pt")
        XCTAssertEqual(view.bounds.maxX - dropStack.frame.maxX, 8, accuracy: 0.5, "Trailing horizontal inset must be 8pt")

        let slots = dropStack.arrangedSubviews
        XCTAssertGreaterThanOrEqual(slots.count, 2)
        for slot in slots {
            let rectInView = slot.convert(slot.bounds, to: view)
            XCTAssertEqual(slot.layer?.cornerRadius ?? -1, 12, accuracy: 0.5,
                           "Drop slot corner radius must be concentric 20 - 8 = 12pt")
            XCTAssertEqual(rectInView.height, 52, accuracy: 0.5,
                           "Drop slot height must be 52pt inside 68pt container so vertical inset equals 8pt")
            XCTAssertEqual(rectInView.minY, 8, accuracy: 0.5)
            XCTAssertEqual(view.bounds.maxY - rectInView.maxY, 8, accuracy: 0.5)
        }
    }

    @MainActor
    func testFileShelfConcentricGeometryAndSymmetricAlignment() throws {
        let g = FileShelfController.panelGeometry
        XCTAssertEqual(g.outerRadius, LiquidGlassTokens.Radius.popover)
        XCTAssertEqual(g.outerRadius, 20)
        XCTAssertEqual(g.inset, LiquidGlassTokens.Spacing.related)
        XCTAssertEqual(g.inset, 12)
        XCTAssertEqual(g.innerRadius, 8)

        let cell = ShelfItemCellView(frame: CGRect(x: 0, y: 0, width: 300, height: 48))
        cell.layoutSubtreeIfNeeded()
        let row = try XCTUnwrap(cell.subviews.first as? NSStackView)
        XCTAssertEqual(row.frame.minX, 12, accuracy: 0.5, "Shelf item row leading inset must align to 12pt spine")
        XCTAssertEqual(cell.bounds.maxX - row.frame.maxX, 12, accuracy: 0.5, "Shelf item row trailing inset must align symmetrically to 12pt spine")

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("finderx-concentric-shelf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let serviceFixture = try XCTUnwrap(FileShelfService.beginPerformanceFixture(root: tempRoot, tableLayoutOnly: true))
        defer { FileShelfService.endPerformanceFixture(serviceFixture) }
        let controller = try XCTUnwrap(FileShelfController.beginPerformanceFixture(tableLayoutOnly: true))
        defer { FileShelfController.endPerformanceFixture(controller) }
        let host = try XCTUnwrap(controller.tableLayoutFixtureWindow())
        host.contentView?.layoutSubtreeIfNeeded()
        let glass = try XCTUnwrap(host.contentView?.subviews.compactMap { $0 as? GlassSurfaceView }.first)
        XCTAssertEqual(glass.layer?.cornerRadius ?? -1, 20, accuracy: 0.5, "FileShelf glassBackdrop must use outer radius 20pt")

        let expanded = try XCTUnwrap(glass.contentContainer.subviews.first)
        let stacks = expanded.subviews.compactMap { $0 as? NSStackView }
        XCTAssertGreaterThanOrEqual(stacks.count, 3, "Expected headerRow, quickActionRow, and footerRow")
        for stack in stacks {
            let rect = stack.convert(stack.bounds, to: expanded)
            XCTAssertEqual(rect.minX, 12, accuracy: 0.5, "FileShelf rows must align symmetrically at 12pt leading")
            XCTAssertEqual(expanded.bounds.maxX - rect.maxX, 12, accuracy: 0.5, "FileShelf rows must align symmetrically at 12pt trailing")
        }
    }

    @MainActor
    func testAboutQRTileConcentricGeometryAndContinuousCurve() throws {
        let g = SupportSponsorResources.qrTileGeometry
        XCTAssertEqual(g.outerRadius, 14)
        XCTAssertEqual(g.inset, 8)
        XCTAssertEqual(g.innerRadius, 6)

        let tile = SupportSponsorResources.makeQRTile(
            image: nil,
            title: "Test",
            accentColor: .systemGreen
        )
        XCTAssertEqual(tile.layer?.cornerRadius ?? -1, 14, accuracy: 0.5)
        XCTAssertEqual(tile.layer?.cornerCurve, .continuous)

        let stack = try XCTUnwrap(tile.subviews.compactMap { $0 as? NSStackView }.first)
        let imageView = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSImageView }.first)
        XCTAssertEqual(imageView.layer?.cornerRadius ?? -1, 6, accuracy: 0.5,
                       "QR image inside 14pt tile with 8pt inset must be concentric 14 - 8 = 6pt")
        XCTAssertEqual(imageView.layer?.cornerCurve, .continuous)
    }

    @MainActor
    func testContinuousCornerCurveOnMigratedSurfaces() throws {
        let card = SpaceRoundedCardView(
            geometry: LiquidGlassTokens.ContainerGeometry(outerRadius: LiquidGlassTokens.Radius.sectionCard, inset: 4)
        )
        card.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.layer?.cornerCurve, .continuous)

        let preview = ShelfPreviewImageView(iconMaxSide: 30)
        preview.frame = CGRect(x: 0, y: 0, width: 48, height: 48)
        preview.isThumbnail = true
        preview.layoutSubtreeIfNeeded()
        let artwork = try XCTUnwrap(preview.subviews.compactMap { $0 as? NSImageView }.first)
        XCTAssertEqual(artwork.layer?.cornerCurve, .continuous)
    }
}

import AppKit
import ApplicationServices
import XCTest
@testable import FinderX

/// Controlled native view and fault-injection acceptance. No actual system
/// Dock, AX window, preferences or media transport is changed by these tests.
final class MissingWindowMotionAcceptanceTests: XCTestCase {
    @MainActor
    func testLeavingSystemStatusCancelsPendingPortsAndClearsRows() throws {
        _ = NSApplication.shared
        let dashboard = SystemStatusDashboardView(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        defer { dashboard.stopMonitoring() }
        let entry = ListeningPortEntry(id: "fixture", port: 65423, protocolName: "TCP",
            bindAddress: "127.0.0.1", endpointDisplay: "127.0.0.1:65423", pid: 400_000,
            processName: "Fixture", userName: "fixture", executablePath: "/tmp/fixture",
            revealURL: URL(fileURLWithPath: "/tmp/fixture"), isSystemCritical: false)
        dashboard.renderTableMotionFixture(ports: [entry])
        XCTAssertEqual(dashboard.motionFixtureRowCount, 1)
        let pending = Task<Void, Never> { try? await Task.sleep(nanoseconds: 60_000_000_000) }
        let timer = Timer(timeInterval: 600, repeats: true) { _ in }
        dashboard.installCancellationFixture(task: pending, timer: timer)
        XCTAssertFalse(pending.isCancelled)
        XCTAssertTrue(timer.isValid)
        dashboard.stopMonitoring()
        XCTAssertTrue(pending.isCancelled)
        XCTAssertFalse(timer.isValid)
        XCTAssertTrue(dashboard.cancellationFixtureIdle)
        XCTAssertEqual(dashboard.motionFixtureRowCount, 0)
        dashboard.renderTableMotionFixture(ports: [entry])
        XCTAssertEqual(dashboard.motionFixtureRowCount, 1, "A subsequent isolated render is not poisoned by old work")
    }

    @MainActor
    func testClosingHUDInvalidatesOldToastExpiryAndAllowsNewPresentation() throws {
        _ = NSApplication.shared
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        fixture.presentStatusToastFixture(title: "Previous", duration: 0.4)
        fixture.presentStatusToastFixture(title: "Current", duration: 0.4)
        let panel = try XCTUnwrap(fixture.motionFixturePanel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(fixture.motionFixtureToastStackCount, 2)
        fixture.dismissImmediately()
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertEqual(fixture.motionFixtureToastStackCount, 0)
        fixture.presentStatusToastFixture(title: "New", duration: 3.0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        XCTAssertTrue(panel.isVisible, "Old expiry callbacks cannot close the new HUD")
        XCTAssertEqual(fixture.motionFixtureToastStackCount, 1)
        fixture.dismissMotionFixture()
        XCTAssertNil(fixture.motionFixturePanel)
        XCTAssertFalse(panel.isVisible)
    }

    func testWindowTilingRejectsAXDenialAndPartialReadBack() {
        let target = CGRect(x: 0, y: 0, width: 500, height: 400)
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .apiDisabled,
            positionResult: .apiDisabled, actual: nil, target: target))
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .attributeUnsupported,
            positionResult: .success, actual: target, target: target))
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .success,
            positionResult: .cannotComplete, actual: target, target: target))
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .success,
            positionResult: .success, actual: target.offsetBy(dx: 80, dy: 0), target: target))
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .success,
            positionResult: .success, actual: CGRect(x: 0, y: 0, width: 350, height: 400), target: target))
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .success,
            positionResult: .success, actual: nil, target: target))
        XCTAssertTrue(WindowManagementService.verifiesAXFrame(sizeResult: .success,
            positionResult: .success, actual: target.offsetBy(dx: 1, dy: 1), target: target))
    }

    @MainActor
    func testCancellingLinkedResizeInvalidatesQueuedAXEpoch() {
        let controller = LinkedWindowResizeController()
        defer { controller.stop() }
        let cancelled = controller.enqueueCancellationFixture()
        XCTAssertFalse(controller.cancellationFixtureIsInvalidated(cancelled))
        controller.cancelGesture()
        XCTAssertTrue(controller.cancellationFixtureIsInvalidated(cancelled))
        let next = controller.enqueueCancellationFixture()
        XCTAssertNotEqual(next, cancelled)
        controller.stop()
        XCTAssertTrue(controller.cancellationFixtureIsInvalidated(next))
    }

    @MainActor
    func testNativeTilingFramesRestoreOriginalSeamWithoutOverlap() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let work = CGRect(x: floor(screen.visibleFrame.midX - 250), y: floor(screen.visibleFrame.midY - 160),
                          width: 500, height: 320)
        let left = NSWindow(contentRect: CGRect(x: work.minX, y: work.minY, width: 200, height: 200),
                            styleMask: [.borderless, .resizable], backing: .buffered, defer: true)
        let right = NSWindow(contentRect: CGRect(x: work.midX, y: work.minY, width: 200, height: 200),
                             styleMask: [.borderless, .resizable], backing: .buffered, defer: true)
        left.isReleasedWhenClosed = false; right.isReleasedWhenClosed = false
        defer { left.close(); right.close() }
        WindowManagementService.snapFixture(left, action: .leftHalf, workArea: work)
        WindowManagementService.snapFixture(right, action: .rightHalf, workArea: work)
        XCTAssertEqual(left.frame.union(right.frame), work)
        XCTAssertEqual(left.frame.maxX, right.frame.minX)
        let originalLeft = left.frame, originalRight = right.frame
        let tiles: [LinkedWindowTiling.Tile] = [
            .init(id: 1, frame: originalLeft, minimum: CGSize(width: 140, height: 100)),
            .init(id: 2, frame: originalRight, minimum: CGSize(width: 140, height: 100))]
        let seam = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1,
            point: CGPoint(x: work.midX, y: work.midY), tiles: tiles))
        let observed = CGRect(x: work.minX, y: work.minY, width: 320, height: work.height)
        let shifted = try XCTUnwrap(seam.plan(observed: observed))
        left.setFrame(try XCTUnwrap(shifted.frames[1]), display: false)
        right.setFrame(try XCTUnwrap(shifted.frames[2]), display: false)
        XCTAssertEqual(left.frame.maxX, right.frame.minX)
        XCTAssertEqual(left.frame.union(right.frame), work)
        XCTAssertEqual(left.frame.width, 320)
        let restored = seam.frames(at: seam.seam)
        left.setFrame(try XCTUnwrap(restored[1]), display: false)
        right.setFrame(try XCTUnwrap(restored[2]), display: false)
        XCTAssertEqual(left.frame, originalLeft)
        XCTAssertEqual(right.frame, originalRight)
        XCTAssertFalse(left.isVisible)
        XCTAssertFalse(right.isVisible)
    }

    @MainActor
    private func anchor(on screen: NSScreen) -> CGRect {
        CGRect(x: screen.frame.midX - 24, y: screen.frame.minY + 2, width: 48, height: 48)
    }

    @MainActor
    func testNativeDockHoverSpaceChangeClearsTargetAndInvalidatesOldProbe() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let panel = try XCTUnwrap(hover.renderCancellationFixture(anchor: anchor(on: screen), screen: screen, count: 2))
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(hover.cancellationFixtureHasTarget)
        let prior = hover.cancellationFixtureToken
        hover.cancelForSpaceChangeFixture()
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(hover.cancellationFixtureHasTarget)
        XCTAssertNotEqual(hover.cancellationFixtureToken, prior)
        let replacement = try XCTUnwrap(hover.renderCancellationFixture(anchor: anchor(on: screen), screen: screen, count: 1))
        XCTAssertTrue(replacement.isVisible)
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor
    func testNativeDockSmallPreviewRowsAndAccessibilityDoNotStealFocus() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let target = anchor(on: screen)
        let panel = try XCTUnwrap(hover.renderCancellationFixture(anchor: target, screen: screen, count: 20))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
        XCTAssertFalse(panel.frame.intersects(target))
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
        let rows = descendants(content).compactMap { $0 as? NSButton }
        XCTAssertFalse(rows.isEmpty)
        XCTAssertLessThan(rows.count, 20)
        for row in rows {
            // AppKit's native NSButton wrapper may be AXUnknown/ignored;
            // its NSButtonCell is the actual unignored AXButton. Verify the
            // exposed accessibility object, not an implementation wrapper.
            let accessible = try XCTUnwrap(NSAccessibility.unignoredDescendant(of: row) as? NSAccessibilityProtocol)
            XCTAssertTrue(accessible.isAccessibilityElement())
            XCTAssertEqual(accessible.accessibilityRole(), .button)
            XCTAssertFalse((accessible.accessibilityLabel() ?? "").isEmpty)
            XCTAssertGreaterThanOrEqual(row.frame.height, 26)
            XCTAssertNotNil(row.toolTip)
        }
        let small = DockHoverLayout.listMetrics(rowCount: 20, hasMore: true, maxHeight: 96)
        XCTAssertEqual(small?.count, 1)
        XCTAssertLessThanOrEqual(small?.height ?? .infinity, 96)
    }

    @MainActor
    func testSpatialMultiWindowCardsExposeAllTitlesAndExactSelection() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let target = anchor(on: screen)
        let preferred = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: 3, available: CGSize(width: 800, height: 600)))
        XCTAssertEqual(preferred.columns, 3)
        XCTAssertFalse(preferred.needsScroll)
        let narrowPair = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: 2, available: CGSize(width: 300, height: 150), preferredCardWidth: 164))
        XCTAssertEqual(narrowPair.columns, 2)
        XCTAssertFalse(narrowPair.needsScroll)
        let dense = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: 22, available: CGSize(width: 370, height: 300)))
        XCTAssertEqual(dense.columns, 2)
        XCTAssertTrue(dense.needsScroll)
        XCTAssertLessThanOrEqual(dense.width, 370)
        XCTAssertLessThanOrEqual(dense.height, 300)
        let single = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: 1, available: CGSize(width: 800, height: 600)))
        XCTAssertEqual(single.columns, 1)
        XCTAssertFalse(single.needsScroll)
        XCTAssertNil(DockHoverLayout.cardMetrics(rowCount: 0, available: CGSize(width: 800, height: 600)))
        let four = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: 4, available: CGSize(width: 800, height: 600)))
        XCTAssertEqual(four.columns, 2, "Prefer a balanced 2×2 grid")
        let five = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: 5, available: CGSize(width: 800, height: 600)))
        XCTAssertEqual(five.columns, 3)
        XCTAssertFalse(five.needsScroll)
        for width: CGFloat in [150, 176, 286, 300, 370, 430, 800] {
            for height: CGFloat in [96, 110, 158, 300] {
                for count in [2,3,4,20,64] {
                    let layout = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: count,
                        available: CGSize(width: width, height: height), preferredCardWidth: 164))
                    XCTAssertLessThanOrEqual(layout.width, width)
                    XCTAssertLessThanOrEqual(layout.height, height)
                    XCTAssertGreaterThanOrEqual(layout.cardWidth, 128)
                    XCTAssertGreaterThanOrEqual(layout.viewportHeight, layout.cardHeight)
                    XCTAssertLessThanOrEqual(layout.columns, min(count,3))
                }
            }
        }
        var selected: [String] = []
        let panel = try XCTUnwrap(hover.renderCancellationFixture(anchor: target, screen: screen, count: 20,
            spatialCards: true, onChooseTitle: { selected.append($0) }))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
        XCTAssertFalse(panel.frame.intersects(target))
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
        // Cards own a nested close NSButton; only DockHoverRowButton instances are window cards.
        let rows = hover.thumbnailFixtureCards
        XCTAssertEqual(rows.count, 20, "No hidden More entry or truncated list")
        for (index, row) in rows.enumerated() {
            let accessible = try XCTUnwrap(NSAccessibility.unignoredDescendant(of: row) as? NSAccessibilityProtocol)
            XCTAssertEqual(accessible.accessibilityRole(), .button)
            XCTAssertTrue((accessible.accessibilityLabel() ?? "").contains("Fixture window \(index)"))
            XCTAssertGreaterThanOrEqual(row.frame.width, 128)
            XCTAssertLessThanOrEqual(row.frame.width, 164)
            XCTAssertEqual(row.frame.height, 54)
            let titleLabels = row.subviews.compactMap { $0 as? NSTextField }
            XCTAssertEqual(titleLabels.count, 1, "No repeated status subtitle or placeholder")
            for label in titleLabels {
                XCTAssertTrue(row.bounds.contains(label.frame))
                XCTAssertGreaterThanOrEqual(label.frame.minX, 10)
                XCTAssertEqual(label.font?.pointSize, LiquidGlassTokens.FontSize.body)
                let marks = row.subviews.compactMap { $0 as? NSImageView }
                XCTAssertLessThanOrEqual(marks.count, 1)
                XCTAssertTrue(marks.allSatisfy { row.bounds.contains($0.frame) && !$0.frame.intersects(label.frame) })
            }
            XCTAssertTrue(row.hitTest(CGPoint(x: row.frame.midX, y: row.frame.midY)) === row)
        }
        let scroll = try XCTUnwrap(descendants(content).compactMap { $0 as? NSScrollView }.first)
        XCTAssertTrue(scroll.hasVerticalScroller)
        let grid = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(grid.bounds.height, scroll.contentView.bounds.height)
        let last = try XCTUnwrap(rows.last)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: last.frame.maxY - scroll.contentView.bounds.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertTrue(scroll.contentView.bounds.intersects(last.frame))
        last.performClick(nil)
        XCTAssertEqual(selected, ["Fixture window 19"])
        hover.cancelForSpaceChangeFixture()
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor
    func testSpatialProfileCardsSingleWindowAndTwoRowOverflow() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let target = anchor(on: screen)
        func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
        var selected: [String] = []
        _ = try XCTUnwrap(hover.renderCancellationFixture(anchor: target, screen: screen, count: 1,
            spatialCards: true, titles: ["WorkBuddy fixture"], onChooseTitle: { selected.append($0) }))
        // Ignore nested DockHoverCloseButton; assert against window cards only.
        let singleButtons = hover.thumbnailFixtureCards
        XCTAssertEqual(singleButtons.count, 1)
        XCTAssertEqual(singleButtons[0].title, "WorkBuddy fixture")
        singleButtons[0].performClick(nil)
        XCTAssertEqual(selected, ["WorkBuddy fixture"])

        for width: CGFloat in [150, 176, 286, 300, 370, 430, 800] {
            for height: CGFloat in [110, 158, 186, 300] {
                for count in [1, 2, 4, 5, 7, 64] {
                    let m = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: count,
                        available: CGSize(width:width,height:height), preferredCardWidth:164, showsProfiles:true))
                    XCTAssertLessThanOrEqual(m.columns, 3)
                    XCTAssertLessThanOrEqual(m.width, width)
                    XCTAssertLessThanOrEqual(m.height, height)
                    XCTAssertEqual(m.cardHeight, 68)
                    XCTAssertLessThanOrEqual(m.viewportHeight, 144)
                }
            }
        }
        let names: [String?] = ["工作","个人",nil,"一个很长的资料名称用于窄屏省略测试",nil,"研究","个人","工作"]
        let titles = (0..<names.count).map { "Fixture window \($0) with a longer document name" }
        let panel = try XCTUnwrap(hover.renderCancellationFixture(anchor: target, screen: screen, count:names.count,
            spatialCards:true,titles:titles,appName:"Google Chrome",profileNames:names,onChooseTitle:{ selected.append($0) }))
        let root = try XCTUnwrap(panel.contentView)
        root.layoutSubtreeIfNeeded()
        let buttons = hover.thumbnailFixtureCards
        XCTAssertEqual(buttons.count,names.count)
        let xPositions = Set(buttons.map { $0.frame.minX })
        XCTAssertLessThanOrEqual(xPositions.count,3)
        let scroll = try XCTUnwrap(descendants(root).compactMap { $0 as? NSScrollView }.first)
        XCTAssertTrue(scroll.hasVerticalScroller)
        for (button,name) in zip(buttons,names) {
            let labels = button.subviews.compactMap { $0 as? NSTextField }
            let profile = labels.first { $0.identifier?.rawValue == "dockHover.profileName" }
            XCTAssertEqual(profile?.stringValue,name)
            XCTAssertEqual(button.frame.height,68)
            XCTAssertTrue(labels.allSatisfy { button.bounds.contains($0.frame) })
            if let profile, let title = labels.first(where: { $0 !== profile }) {
                let gap = button.isFlipped ? profile.frame.minY-title.frame.maxY : title.frame.minY-profile.frame.maxY
                XCTAssertGreaterThanOrEqual(gap,3)
                XCTAssertEqual(profile.font?.pointSize,LiquidGlassTokens.FontSize.secondary)
                XCTAssertTrue((button.accessibilityLabel() ?? "").contains(profile.stringValue))
            }
        }
        let last = try XCTUnwrap(buttons.last)
        scroll.contentView.scroll(to:CGPoint(x:0,y:last.frame.maxY-scroll.contentView.bounds.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertTrue(scroll.contentView.bounds.intersects(last.frame))
        last.performClick(nil)
        XCTAssertEqual(selected.last,titles.last)
    }

    @MainActor
    func testSpatialMultiWindowCardAppearanceFixture() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let captureDirectory = ProcessInfo.processInfo.environment["FINDERX_WINDOW_CARD_FIXTURE_OUTPUT"]
        // Only the named application icon is borrowed for the optional
        // visual fixture; titles and selection are synthetic, and no AX
        // lookup/activation is performed.
        let iconPID = captureDirectory == nil ? getpid() :
            NSWorkspace.shared.runningApplications.first { $0.localizedName == "Winc" }?.processIdentifier ?? getpid()
        for (caseName, titles, minimized) in [
            ("pair", ["FinderX", "WeDetect-AI"], Set<Int>()),
            ("long", ["一个很长的 FinderX 工作区名称与中英文混合标题", "Window with a much longer project title", "Downloads"], Set([1])),
            ("profiles", ["产品设计工作台", "Google Calendar", "API 文档 · 版本更新", "个人阅读列表"], Set<Int>())
        ] {
            let profiles: [String?]? = caseName == "profiles" ? ["工作","个人","工作","个人"] : nil
            let casePID = caseName == "profiles" && captureDirectory != nil
                ? NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first?.processIdentifier ?? iconPID : iconPID
            let panel = try XCTUnwrap(hover.renderCancellationFixture(anchor: anchor(on: screen), screen: screen,
                count: titles.count, spatialCards: true, titles: titles, appName: profiles == nil ? "Winc" : "Google Chrome",
                minimizedIndices: minimized, appPID: casePID, profileNames: profiles))
            let root = try XCTUnwrap(panel.contentView)
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua),
                                      ("high-light", .accessibilityHighContrastAqua), ("high-dark", .accessibilityHighContrastDarkAqua)] {
                panel.appearance = NSAppearance(named: appearance)
                root.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.24))
                let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
                root.cacheDisplay(in: root.bounds, to: rep)
                if let directory = captureDirectory {
                    try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                        .write(to: URL(fileURLWithPath: directory).appendingPathComponent("window-cards-\(caseName)-\(name).png"))
                    if caseName == "pair" || caseName == "profiles", name == "light" || name == "dark" {
                        // Controlled backdrop covers only the fixture bounds.
                        // Capture only our fixture window, not user content.
                        let underlay = NSPanel(contentRect: panel.frame.insetBy(dx: -12, dy: -12),
                            styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
                        underlay.isReleasedWhenClosed = false
                        underlay.ignoresMouseEvents = true
                        underlay.collectionBehavior = [.canJoinAllSpaces,.stationary]
                        underlay.level = NSWindow.Level(rawValue: panel.level.rawValue - 1)
                        underlay.backgroundColor = NSColor(srgbRed: 0.25, green: 0.36, blue: 0.49, alpha: 1)
                        let art = NSView(frame: underlay.contentView?.bounds ?? .zero)
                        art.wantsLayer = true
                        let gradient = CAGradientLayer()
                        gradient.frame = art.bounds
                        gradient.colors = [NSColor(srgbRed: 0.42, green: 0.56, blue: 0.66, alpha: 1).cgColor,
                                           NSColor(srgbRed: 0.12, green: 0.22, blue: 0.38, alpha: 1).cgColor]
                        gradient.startPoint = CGPoint(x: 0, y: 0.5); gradient.endPoint = CGPoint(x: 1, y: 0.5)
                        art.layer?.addSublayer(gradient); underlay.contentView = art
                        underlay.orderFrontRegardless(); panel.orderFrontRegardless()
                        defer { underlay.orderOut(nil); underlay.close() }
                        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                        let capture = Process()
                        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                        let crop = caseName == "profiles" ? panel.frame : panel.frame.insetBy(dx: -6, dy: -6)
                        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
                        let region = "\(Int(crop.minX)),\(Int(primaryTop-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
                        // The exact crop lies inside the opaque controlled
                        // underlay, so the real optical material is captured
                        // without exposing other desktop content.
                        capture.arguments = ["-x","-R",region,
                            URL(fileURLWithPath: directory).appendingPathComponent("window-cards-\(caseName)-\(name)-native.png").path]
                        try capture.run(); capture.waitUntilExit()
                        print("WINDOW_CARD_NATIVE_CAPTURE \(name) status=\(capture.terminationStatus)")
                    }
                }
                XCTAssertEqual(root.bounds.height, profiles == nil ? 92 : 182, accuracy: 1)
                if caseName == "pair" {
                    XCTAssertLessThanOrEqual(root.bounds.width, 318)
                    XCTAssertGreaterThanOrEqual(root.bounds.width, 280)
                } else { XCTAssertLessThanOrEqual(root.bounds.width, 530) }
                print("WINDOW_CARD_LAYOUT \(caseName) \(name) \(root.bounds.size)")
            }
        }
    }

    @MainActor
    func testCancellingMusicHoverPressAndScrubNeverSendsTransport() throws {
        _ = NSApplication.shared
        let pill = SpatialDockMediaPill(frame: .zero)
        defer { pill.releaseResources() }
        let track = SpatialMediaTrack(source: .music, title: "Fixture", artist: "Synthetic",
            playing: false, duration: 180, position: 45, updatedAt: ProcessInfo.processInfo.systemUptime)
        pill.apply(track, expanded: true)
        pill.place(baseCenter: 115, center: 115, width: 230, immediate: true)
        var commands: [SpatialMediaCommand] = []
        pill.onCommand = { _, command in commands.append(command) }
        let toggle = try XCTUnwrap(pill.subviews.compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == L("播放", "Play") })
        let point = CGPoint(x: pill.frame.minX + toggle.frame.midX, y: pill.frame.minY + toggle.frame.midY)
        pill.hover(at: point)
        pill.beginPress(at: point)
        pill.cancelInteraction()
        XCTAssertFalse(pill.endPress(at: point))
        let progress = try XCTUnwrap(pill.layer?.sublayers?.first { $0.name == "dock.mediaTimeline" })
        let fill = try XCTUnwrap(progress.sublayers?.first { $0.name == "dock.mediaElapsed" })
        let seek = CGPoint(x: pill.frame.minX + progress.frame.minX + progress.frame.width * 0.8,
                           y: pill.frame.minY + progress.frame.midY)
        pill.beginPress(at: seek)
        XCTAssertTrue(pill.isScrubbing)
        pill.cancelInteraction()
        XCTAssertFalse(pill.isScrubbing)
        XCTAssertFalse(pill.endPress(at: seek))
        XCTAssertEqual(fill.bounds.width / progress.bounds.width, 0.25, accuracy: 0.01)
        XCTAssertTrue(commands.isEmpty)
    }
}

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
        let dense = try XCTUnwrap(DockHoverLayout.cardMetrics(rowCount: 22, available: CGSize(width: 370, height: 300)))
        XCTAssertEqual(dense.columns, 2)
        XCTAssertTrue(dense.needsScroll)
        XCTAssertLessThanOrEqual(dense.width, 370)
        XCTAssertLessThanOrEqual(dense.height, 300)
        XCTAssertNil(DockHoverLayout.cardMetrics(rowCount: 1, available: CGSize(width: 800, height: 600)))
        var selected: [String] = []
        let panel = try XCTUnwrap(hover.renderCancellationFixture(anchor: target, screen: screen, count: 20,
            spatialCards: true, onChooseTitle: { selected.append($0) }))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
        XCTAssertFalse(panel.frame.intersects(target))
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
        let rows = descendants(content).compactMap { $0 as? NSButton }
        XCTAssertEqual(rows.count, 20, "No hidden More entry or truncated list")
        for (index, row) in rows.enumerated() {
            let accessible = try XCTUnwrap(NSAccessibility.unignoredDescendant(of: row) as? NSAccessibilityProtocol)
            XCTAssertEqual(accessible.accessibilityRole(), .button)
            XCTAssertTrue((accessible.accessibilityLabel() ?? "").contains("Fixture window \(index)"))
            XCTAssertGreaterThanOrEqual(row.frame.width, 136)
            XCTAssertEqual(row.frame.height, 96)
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
    func testSpatialMultiWindowCardAppearanceFixture() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let hover = DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
        defer { hover.stop() }
        let panel = try XCTUnwrap(hover.renderCancellationFixture(anchor: anchor(on: screen), screen: screen, count: 3, spatialCards: true))
        let root = try XCTUnwrap(panel.contentView)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            panel.appearance = NSAppearance(named: appearance)
            root.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.24))
            let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: rep)
            if let directory = ProcessInfo.processInfo.environment["FINDERX_WINDOW_CARD_FIXTURE_OUTPUT"] {
                try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: directory).appendingPathComponent("window-cards-\(name).png"))
            }
            XCTAssertGreaterThan(root.bounds.width, 400)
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

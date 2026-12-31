import AppKit
import XCTest
@testable import FinderX

@MainActor
private final class DockHoverCloseDelegate: NSObject, NSWindowDelegate {
    var allowClose = true
    var closeRequests = 0
    var closedOnMain = false

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeRequests += 1
        closedOnMain = Thread.isMainThread
        return allowClose
    }
}

@MainActor
final class DockHoverCloseButtonTests: XCTestCase {
    private func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }

    private func screen() throws -> NSScreen {
        _ = NSApplication.shared
        return try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    }

    private func anchor(_ screen: NSScreen) -> CGRect {
        CGRect(x: screen.visibleFrame.midX - 24, y: screen.frame.minY + 4, width: 48, height: 48)
    }

    private func service() -> DockHoverWindowListService {
        DockHoverWindowListService(pointerLocation: { .zero }, installEventMonitors: false)
    }

    private func closeButton(_ card: NSView) throws -> NSButton {
        try XCTUnwrap(descendants(card).first { $0.identifier?.rawValue == "dockHover.closeWindow" } as? NSButton)
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func hover(_ view: NSView, _ entered: Bool) throws {
        let panel = try XCTUnwrap(view.window)
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with: entered ? .mouseEntered : .mouseExited,
            location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        if entered { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
    }

    private func mouse(_ type: NSEvent.EventType, in view: NSView, outside: Bool = false) throws -> NSEvent {
        let panel = try XCTUnwrap(view.window)
        let local = outside ? NSPoint(x: view.bounds.minX - 12, y: view.bounds.midY)
                            : NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(local, to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func clickClose(_ card: NSView) throws {
        try hover(card, true)
        let button = try closeButton(card)
        let center = card.convert(NSPoint(x: button.frame.midX, y: button.frame.midY), to: card.superview)
        let hit = try XCTUnwrap(card.hitTest(center))
        XCTAssertTrue(hit === button, "The close button must receive its own click")
        guard hit === button else { return }
        hit.mouseDown(with: try mouse(.leftMouseDown, in: button))
        hit.mouseUp(with: try mouse(.leftMouseUp, in: button))
    }

    private func makeWindow(_ title: String) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 120, y: 160, width: 420, height: 300),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        return window
    }

    func testCloseButtonRevealsOnlyOnHoveredCardAndProvidesAccessibility() throws {
        let screen = try screen()
        let hoverService = service()
        defer { hoverService.stop() }
        let image = NSImage(size: NSSize(width: 320, height: 200))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: 320, height: 200).fill()
        image.unlockFocus()

        let panel = try XCTUnwrap(hoverService.renderThumbnailFixture(anchor: anchor(screen), screen: screen, count: 3,
            permissionGranted: true, thumbnails: [0: image]))
        panel.contentView?.layoutSubtreeIfNeeded()
        let cards = hoverService.thumbnailFixtureCards
        XCTAssertEqual(cards.count, 3)

        for card in cards {
            let button = try closeButton(card)
            let well = try XCTUnwrap(card.subviews.first { $0.identifier?.rawValue == "dockHover.previewWell" })
            XCTAssertTrue(button.superview === card)
            XCTAssertEqual(button.alphaValue, 0)
            XCTAssertEqual(button.frame.width, 20)
            XCTAssertEqual(button.frame.width, button.frame.height)
            XCTAssertEqual(well.frame.maxX - button.frame.maxX, 6, accuracy: 0.5)
            let top = card.isFlipped ? button.frame.minY - well.frame.minY : well.frame.maxY - button.frame.maxY
            XCTAssertEqual(top, 6, accuracy: 0.5)
            XCTAssertEqual(button.layer?.cornerRadius, 10)
            XCTAssertEqual(button.toolTip, L("关闭窗口", "Close Window"))
            XCTAssertTrue(button.isAccessibilityElement())
            XCTAssertEqual(button.accessibilityRole(), .button)
            XCTAssertEqual(button.accessibilityLabel(), L("关闭窗口", "Close Window"))
            XCTAssertTrue((card.accessibilityChildren() ?? []).contains { ($0 as AnyObject) === button })
        }

        let first = try closeButton(cards[0])
        try hover(cards[0], true)
        waitUntil { first.alphaValue > 0.99 }
        XCTAssertEqual(first.alphaValue, 1, accuracy: 0.01)
        XCTAssertEqual(try closeButton(cards[1]).alphaValue, 0)

        for name in [NSAppearance.Name.aqua, .darkAqua] {
            panel.appearance = NSAppearance(named: name)
            first.viewDidChangeEffectiveAppearance()
            first.updateLayer()
            let normal = first.layer?.backgroundColor
            try hover(first, true)
            let highlighted = first.layer?.backgroundColor
            XCTAssertNotNil(normal)
            XCTAssertNotNil(highlighted)
            if let normal, let highlighted { XCTAssertFalse(CFEqual(normal, highlighted)) }
            try hover(first, false)
        }

        try hover(cards[0], false)
        waitUntil { first.alphaValue < 0.01 }
        XCTAssertEqual(first.alphaValue, 0, accuracy: 0.01)
        let center = cards[0].convert(NSPoint(x: first.frame.midX, y: first.frame.midY), to: cards[0].superview)
        XCTAssertTrue(cards[0].hitTest(center) === cards[0], "A hidden close button must not capture clicks")
    }

    func testClickingCloseDoesNotActivateWindowAndUpdatesRemainingCards() throws {
        let screen = try screen()
        let hoverService = service()
        defer { hoverService.stop() }
        var activations = 0
        var requested: [CGWindowID?] = []
        let externalPID = getppid()
        hoverService.closeExecutorForTesting = { target, id, completion in
            XCTAssertEqual(target.processIdentifier, externalPID)
            requested.append(id)
            completion(.closed)
        }
        let panel = try XCTUnwrap(hoverService.renderCloseFixture(anchor: anchor(screen), screen: screen,
            windowIDs: [9101, 9102], pid: externalPID, onChoose: { activations += 1 }))
        panel.contentView?.layoutSubtreeIfNeeded()
        let ids = hoverService.thumbnailFixtureRowIDs

        // Releasing outside the close button cancels without activating the card.
        let firstCard = hoverService.thumbnailFixtureCards[0]
        try hover(firstCard, true)
        let firstClose = try closeButton(firstCard)
        firstClose.mouseDown(with: try mouse(.leftMouseDown, in: firstClose))
        firstClose.mouseUp(with: try mouse(.leftMouseUp, in: firstClose, outside: true))
        XCTAssertTrue(requested.isEmpty)
        XCTAssertEqual(activations, 0)

        try clickClose(firstCard)
        waitUntil { hoverService.thumbnailFixtureRowIDs.count == 1 }
        XCTAssertEqual(requested, [CGWindowID(9101)])
        XCTAssertEqual(activations, 0)
        XCTAssertEqual(hoverService.thumbnailFixtureRowIDs, [ids[1]])
        XCTAssertTrue(hoverService.thumbnailFixturePanelVisible)
        panel.contentView?.layoutSubtreeIfNeeded()
        let count = descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "dockHover.windowCount" }
        XCTAssertEqual(count?.stringValue, L("1 个窗口", "1 windows"))

        let last = try XCTUnwrap(hoverService.thumbnailFixtureCards.first)
        XCTAssertTrue(try closeButton(last).accessibilityPerformPress())
        waitUntil { !hoverService.thumbnailFixturePanelVisible }
        XCTAssertEqual(requested, [CGWindowID(9101), CGWindowID(9102)])
        XCTAssertEqual(activations, 0)
        XCTAssertFalse(hoverService.thumbnailFixturePanelVisible, "Closing the last window dismisses the hover panel")
    }

    func testFailedOrCancelledCloseKeepsCardAndAllowsRetry() throws {
        let screen = try screen()
        let hoverService = service()
        defer { hoverService.stop() }
        var calls = 0
        hoverService.closeExecutorForTesting = { _, _, completion in
            calls += 1
            completion(calls == 1 ? .failed : .stillOpen)
        }
        _ = try XCTUnwrap(hoverService.renderCloseFixture(anchor: anchor(screen), screen: screen,
            windowIDs: [9201], pid: getppid()))
        let card = try XCTUnwrap(hoverService.thumbnailFixtureCards.first)
        try clickClose(card)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(hoverService.thumbnailFixtureCards.count, 1)
        try clickClose(card)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(hoverService.thumbnailFixtureCards.count, 1)
        XCTAssertTrue(hoverService.thumbnailFixturePanelVisible)
    }

    func testSelfProcessCloseUsesMainThreadNativeWindowAndNeverBackgroundAX() throws {
        let first = makeWindow("First own window")
        let second = makeWindow("Second own window")
        let delegate = DockHoverCloseDelegate()
        first.delegate = delegate
        defer {
            first.delegate = nil
            first.close()
            second.close()
        }
        let firstID = try XCTUnwrap(SpatialDockPolicy.windowID(for: first.windowNumber))
        let secondID = try XCTUnwrap(SpatialDockPolicy.windowID(for: second.windowNumber))
        let screen = try screen()
        let hoverService = service()
        defer { hoverService.stop() }

        var activations = 0
        _ = try XCTUnwrap(hoverService.renderCloseFixture(anchor: anchor(screen), screen: screen,
            windowIDs: [firstID, secondID], onChoose: { activations += 1 }))
        let card = try XCTUnwrap(hoverService.thumbnailFixtureCards.first)
        try clickClose(card)
        waitUntil { hoverService.thumbnailFixtureRowIDs.count == 1 }
        XCTAssertEqual(delegate.closeRequests, 1)
        XCTAssertTrue(delegate.closedOnMain)
        XCTAssertFalse(first.isVisible)
        XCTAssertTrue(second.isVisible, "Only the selected window is closed")
        XCTAssertEqual(activations, 0)

        // A request originating from a background queue must also route home to
        // the main thread without invoking the external Accessibility operation.
        let finished = expectation(description: "self close routed")
        let ownPID = getpid()
        DispatchQueue(label: "test.dockHover.close").async {
            DockHoverWindowCloser.route(pid: ownPID, windowID: secondID,
                external: {
                    XCTFail("Self-owned windows must never use background Accessibility")
                    return .failed
                },
                completion: { outcome in
                    XCTAssertTrue(Thread.isMainThread)
                    XCTAssertEqual(outcome, .closed)
                    finished.fulfill()
                })
        }
        wait(for: [finished], timeout: 5)
        XCTAssertFalse(second.isVisible)

        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/DockHoverWindowList.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "    static func closeOwnWindow"))
        let end = try XCTUnwrap(source.range(of: "    static func closeExternal"))
        let own = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(own.contains("nsWindow.performClose(nil)"))
        XCTAssertFalse(own.contains("AXUIElement"))
    }

    func testSelfProcessWindowThatRefusesCloseRemainsUntilItActuallyCloses() throws {
        let window = makeWindow("Unsaved own window")
        let delegate = DockHoverCloseDelegate()
        delegate.allowClose = false
        window.delegate = delegate
        let hoverService = service()
        defer {
            hoverService.stop()
            window.delegate = nil
            window.close()
        }
        let id = try XCTUnwrap(SpatialDockPolicy.windowID(for: window.windowNumber))
        let screen = try screen()
        _ = try XCTUnwrap(hoverService.renderCloseFixture(anchor: anchor(screen), screen: screen, windowIDs: [id]))
        try clickClose(try XCTUnwrap(hoverService.thumbnailFixtureCards.first))
        waitUntil { delegate.closeRequests == 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(hoverService.thumbnailFixtureRowIDs.count, 1)

        window.close()
        waitUntil { !hoverService.thumbnailFixturePanelVisible }
        XCTAssertFalse(hoverService.thumbnailFixturePanelVisible)
    }

    func testExternalCloseRoutesOnlyToBackgroundQueue() {
        let finished = expectation(description: "external close routed")
        let ownPID = getpid()
        DockHoverWindowCloser.route(pid: ownPID == 1 ? 2 : 1, windowID: 42,
            external: {
                XCTAssertFalse(Thread.isMainThread)
                return .closed
            },
            completion: { outcome in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(outcome, .closed)
                finished.fulfill()
            })
        wait(for: [finished], timeout: 5)
    }

func testMonitoredMouseReleaseClosesExternalWindowsAndDismissesAfterLastCard() throws {
        let screen = try screen()
        let hoverService = service()
        defer { hoverService.stop() }
        var requested: [CGWindowID?] = []
        var activations = 0
        hoverService.closeExecutorForTesting = { _, id, completion in
            requested.append(id)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(.closed) } }
        }
        let panel = try XCTUnwrap(hoverService.renderCloseFixture(anchor: anchor(screen), screen: screen,
            windowIDs: [9301, 9302], pid: getppid(), onChoose: { activations += 1 }))
        let ids = hoverService.thumbnailFixtureRowIDs

        for index in 0..<2 {
            panel.contentView?.layoutSubtreeIfNeeded()
            let card = try XCTUnwrap(hoverService.thumbnailFixtureCards.first)
            try hover(card, true)
            let button = try closeButton(card)
            try hover(button, true)
            let root = try XCTUnwrap(panel.contentView)
            let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: root.superview)
            let hit = try XCTUnwrap(root.hitTest(point))
            XCTAssertTrue(hit === button)
            let down = try mouse(.leftMouseDown, in: button)
            let up = try mouse(.leftMouseUp, in: button)
            XCTAssertTrue(button.acceptsFirstMouse(for: down))

            hoverService.deliverMonitorFixtureEvent(down)
            panel.sendEvent(down)
            XCTAssertTrue(hoverService.thumbnailFixturePanelVisible)
            XCTAssertEqual(requested.count, index)

            // The local monitor runs before AppKit delivers mouse-up to the button.
            hoverService.deliverMonitorFixtureEvent(up)
            XCTAssertTrue(hoverService.thumbnailFixturePanelVisible, "Mouse-up must not dismiss the preview before closing")
            panel.sendEvent(up)
            waitUntil { requested.count == index + 1 && hoverService.thumbnailFixtureRowIDs.count == 1 - index }
            XCTAssertEqual(requested, Array([CGWindowID(9301), CGWindowID(9302)].prefix(index + 1)))
            XCTAssertEqual(activations, 0)
            if index == 0 {
                XCTAssertEqual(hoverService.thumbnailFixtureRowIDs, [ids[1]])
                XCTAssertTrue(hoverService.thumbnailFixturePanelVisible)
            } else {
                XCTAssertFalse(hoverService.thumbnailFixturePanelVisible)
            }
        }
    }

    func testMonitoredMouseReleasePreservesOutsideClickAndFileDragDismissal() throws {
        let screen = try screen()
        let hoverService = service()
        defer { hoverService.stop() }
        var requested = 0
        hoverService.closeExecutorForTesting = { _, _, completion in
            requested += 1
            completion(.closed)
        }
        _ = try XCTUnwrap(hoverService.renderCloseFixture(anchor: anchor(screen), screen: screen,
            windowIDs: [9401], pid: getppid()))
        let card = try XCTUnwrap(hoverService.thumbnailFixtureCards.first)
        try hover(card, true)
        let button = try closeButton(card)
        let down = try mouse(.leftMouseDown, in: button)
        let cancelledUp = try mouse(.leftMouseUp, in: button, outside: true)
        hoverService.deliverMonitorFixtureEvent(down)
        button.mouseDown(with: down)
        hoverService.deliverMonitorFixtureEvent(cancelledUp)
        button.mouseUp(with: cancelledUp)
        XCTAssertEqual(requested, 0)
        XCTAssertTrue(hoverService.thumbnailFixturePanelVisible)

        hoverService.deliverMonitorFixtureEvent(down, global: true)
        XCTAssertFalse(hoverService.thumbnailFixturePanelVisible, "A click outside the preview still dismisses it")

        _ = try XCTUnwrap(hoverService.renderThumbnailFixture(anchor: anchor(screen), screen: screen, count: 1,
            permissionGranted: false, fileDrag: true))
        let dragCard = try XCTUnwrap(hoverService.thumbnailFixtureCards.first)
        hoverService.deliverMonitorFixtureEvent(try mouse(.leftMouseUp, in: dragCard))
        XCTAssertTrue(hoverService.fileDragSessionActive, "File drops get time to finish")
        waitUntil { !hoverService.fileDragSessionActive }
        XCTAssertFalse(hoverService.fileDragSessionActive)
        XCTAssertFalse(hoverService.thumbnailFixturePanelVisible)
    }

    func testRenderCloseButtonVisualSnapshots() throws {
        guard let directory = ProcessInfo.processInfo.environment["FINDERX_DOCK_THUMB_OUTPUT"] else {
            throw XCTSkip("Visual snapshots are opt-in")
        }
        let screen = try screen()
        let hoverService = service()
        defer { hoverService.stop() }
        func thumbnail(_ color: NSColor) -> NSImage {
            let image = NSImage(size: NSSize(width: 320, height: 200))
            image.lockFocus()
            color.setFill()
            NSRect(x: 0, y: 0, width: 320, height: 200).fill()
            NSColor.white.withAlphaComponent(0.55).setFill()
            NSRect(x: 18, y: 18, width: 284, height: 145).fill()
            image.unlockFocus()
            return image
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            let panel = try XCTUnwrap(hoverService.renderThumbnailFixture(anchor: anchor(screen), screen: screen, count: 3,
                minimizedIndices: [2], permissionGranted: true,
                thumbnails: [0: thumbnail(.systemTeal), 1: thumbnail(.systemIndigo)]))
            panel.appearance = NSAppearance(named: appearance)
            let root = try XCTUnwrap(panel.contentView)
            root.layoutSubtreeIfNeeded()
            let cards = hoverService.thumbnailFixtureCards
            for card in cards.prefix(2) {
                try hover(card, true)
                let button = try closeButton(card)
                waitUntil { button.alphaValue > 0.99 }
            }
            try hover(try closeButton(cards[1]), true)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: directory).appendingPathComponent("dock-hover-close-\(name).png"))
        }
    }
}

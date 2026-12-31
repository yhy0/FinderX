import AppKit
import XCTest
@testable import FinderX

/// macOS 27 traps ("Must only be used from the main thread") when Finder X sends
/// an in-process Accessibility write to its own windows from a background queue.
/// These tests drive the own-PID Dock-click path from a background queue and check
/// that it uses native `NSWindow` APIs on the main thread instead.
@MainActor
final class SelfProcessAXSafetyTests: XCTestCase {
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

    private func waitUntil(_ timeout: TimeInterval = 4, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func onBackground<T>(_ body: @escaping () -> T) -> T {
        let done = expectation(description: "background")
        var result: T!
        DispatchQueue(label: "test.dockClick.ax").async {
            XCTAssertFalse(Thread.isMainThread)
            result = body()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result
    }

    func testOwnProcessMinimizeFromBackgroundQueueDoesNotTrapAndStaysNative() throws {
        let window = makeWindow("Self AX safety minimize")
        defer { window.deminiaturize(nil); window.close() }
        waitUntil(2) { window.isVisible }
        var miniaturizeOnMain: Bool?
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didMiniaturizeNotification, object: window, queue: nil) { _ in
            miniaturizeOnMain = Thread.isMainThread
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Previously this reached AXUIElementSetAttributeValue on the background
        // queue for Finder X's own window and trapped on macOS 27.
        let outcome = onBackground {
            var ledger = DockMinimizeLedger<Int>(same: ==)
            let ok = DockWindowActionExecutor.performOwn(.minimizeWindows, fallbackToHide: false, ledger: &ledger, shouldProceed: { true })
            var axLedger = DockMinimizeLedger<AXUIElement>(same: { CFEqual($0, $1) })
            let axRefused = !DockWindowActionExecutor.perform(.minimizeWindows, on: .current, fallbackToHide: false,
                                                              ledger: &axLedger, shouldProceed: { true })
            return (ok, ledger.entries.map(\.window), axRefused)
        }
        XCTAssertTrue(outcome.2, "the AX entry point must refuse Finder X's own PID")
        guard outcome.0 else {
            // Declined by the current-Space visibility filter: nothing may change.
            XCTAssertFalse(window.isMiniaturized)
            XCTAssertTrue(outcome.1.isEmpty)
            return
        }
        XCTAssertTrue(outcome.1.contains(window.windowNumber))
        waitUntil(3) { window.isMiniaturized }
        if window.isMiniaturized {
            XCTAssertEqual(miniaturizeOnMain, true, "own windows must be miniaturized on the main thread")
        }
    }

    func testOwnProcessRestoreFromBackgroundQueueDeminiaturizesOnMainThread() throws {
        let window = makeWindow("Self AX safety restore")
        defer { window.deminiaturize(nil); window.close() }
        window.miniaturize(nil)
        waitUntil(3) { window.isMiniaturized }
        guard window.isMiniaturized else { throw XCTSkip("Window could not be miniaturized in this session") }

        var deminiaturizeOnMain: Bool?
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window, queue: nil) { _ in
            deminiaturizeOnMain = Thread.isMainThread
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let number = window.windowNumber
        let outcome = onBackground {
            var ledger = DockMinimizeLedger<Int>(same: ==)
            ledger.recordAccepted(number, state: .minimized, wasFocused: true, now: ProcessInfo.processInfo.systemUptime)
            let restorable = DockWindowActionExecutor.reconcileOwn(ledger: &ledger, now: ProcessInfo.processInfo.systemUptime)
            let ok = DockWindowActionExecutor.restoreOwn(ledger: &ledger, shouldProceed: { true })
            var axLedger = DockMinimizeLedger<AXUIElement>(same: { CFEqual($0, $1) })
            let axRefused = !DockWindowActionExecutor.restore(on: .current, ledger: &axLedger, shouldProceed: { true })
            return (restorable, ok, ledger.entries.count, axRefused)
        }
        XCTAssertTrue(outcome.0)
        XCTAssertTrue(outcome.1, "own miniaturized window should be restored natively")
        XCTAssertTrue(outcome.3, "the AX restore entry point must refuse Finder X's own PID")
        waitUntil(3) { !window.isMiniaturized }
        XCTAssertFalse(window.isMiniaturized)
        XCTAssertEqual(deminiaturizeOnMain, true, "own windows must be deminiaturized on the main thread")
    }

    func testOnMainThreadRunsInlineOnMainAndSynchronouslyFromBackground() {
        XCTAssertTrue(DockWindowActionExecutor.onMainThread { Thread.isMainThread })
        XCTAssertTrue(onBackground { DockWindowActionExecutor.onMainThread { Thread.isMainThread } })
        XCTAssertTrue(DockWindowActionExecutor.isOwnProcess(getpid()))
        XCTAssertFalse(DockWindowActionExecutor.isOwnProcess(getpid() + 1))
    }

    func testExternalAppsStillUseAccessibilityPath() throws {
        let source = try Self.source("Services/DockClickMinimizeService.swift")
        let external = try XCTUnwrap(source.range(of: "private static func performExternal"))
        let own = try XCTUnwrap(source.range(of: "// MARK: Finder X's own windows"))
        let body = String(source[external.lowerBound..<own.lowerBound])
        XCTAssertTrue(body.contains("AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)"))
        XCTAssertTrue(body.contains("AXUIElementSetAttributeValue(entry.window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)"))
        XCTAssertTrue(body.contains("AXUIElementPerformAction(focused, kAXRaiseAction as CFString)"))
        let ownBody = String(source[own.lowerBound...])
        XCTAssertFalse(ownBody.contains("AXUIElementSetAttributeValue"))
        XCTAssertFalse(ownBody.contains("AXUIElementPerformAction"))
        XCTAssertTrue(ownBody.contains("window.miniaturize(nil)"))
        XCTAssertTrue(ownBody.contains("window.deminiaturize(nil)"))
        XCTAssertTrue(source.contains("if pid == getpid() {\n                self.performOwnSchedule"))
    }

    func testBackgroundAXMutationSitesGuardOwnPID() throws {
        let hover = try Self.source("Views/DockHoverWindowList.swift")
        XCTAssertGreaterThanOrEqual(hover.components(separatedBy: "guard target.processIdentifier != getpid() else { return false }").count - 1, 2)
        XCTAssertTrue(hover.contains("guard running.processIdentifier != getpid(), current(token) else { return false }"))

        let index = try Self.source("Services/SpatialDockWindowIndex.swift")
        XCTAssertTrue(index.contains("guard app.processIdentifier != getpid(), isInteractionCurrent(token), shouldProceed() else { return false }"))
        XCTAssertTrue(index.contains("guard window.pid != getpid(), isInteractionCurrent(token)"))
        XCTAssertTrue(index.contains("guard group.pid != getpid(),isInteractionCurrent(token)"))

        let linked = try Self.source("Services/LinkedWindowResizeController.swift")
        XCTAssertEqual(linked.components(separatedBy: "if record.handle==nil || record.pid==getpid()").count - 1, 2)

        let management = try Self.source("Services/WindowManagementService.swift")
        XCTAssertTrue(management.contains("owner != getpid() else { return false }"))

        let workArea = try Self.source("Services/SpatialDockWorkArea.swift")
        XCTAssertTrue(workArea.contains("guard c.key.pid != getpid() else { return false }"))
    }

    func testFileDialogCompanionSkipsOwnPIDForObserversAndFrontmostProbes() throws {
        let own = ProcessInfo.processInfo.processIdentifier
        let external = own + 1
        let xpc = own + 2

        let result = onBackground { () -> (Set<pid_t>, [pid_t], Bool, Bool) in
            let targets = FileDialogCompanionService.backgroundAXObserverTargets([0, own, external, xpc])
            var probed: [pid_t] = []
            let ownResult: pid_t? = FileDialogCompanionService.probeFrontmostApplication(own, frontBundle: "com.local.FinderX") {
                probed.append($0)
                return $0
            }
            let externalResult: pid_t? = FileDialogCompanionService.probeFrontmostApplication(external, frontBundle: "com.apple.finder") {
                probed.append($0)
                return $0
            }
            let nilResult: pid_t? = FileDialogCompanionService.probeFrontmostApplication(nil, frontBundle: nil) {
                probed.append($0)
                return $0
            }
            let xpcResult: pid_t? = FileDialogCompanionService.probeFrontmostApplication(
                xpc, frontBundle: "com.apple.appkit.xpc.openAndSavePanelService"
            ) {
                probed.append($0)
                return $0
            }
            return (targets, probed, ownResult == nil && nilResult == nil && xpcResult == nil, externalResult == external)
        }
        XCTAssertEqual(result.0, Set([external, xpc]))
        XCTAssertEqual(result.1, [external])
        XCTAssertTrue(result.2)
        XCTAssertTrue(result.3)
        XCTAssertFalse(FileDialogCompanionService.canUseBackgroundAX(for: own))
        XCTAssertTrue(FileDialogCompanionService.canUseBackgroundAX(for: external))
        XCTAssertTrue(FileDialogCompanionService.canUseBackgroundAX(for: xpc))

        let source = try Self.source("Services/FileDialogCompanionService.swift")
        let attachStart = try XCTUnwrap(source.range(of: "private func attachObserversForCurrentEnvironment()"))
        let ensureStart = try XCTUnwrap(source.range(of: "private func ensureObserver(for pid: pid_t)"))
        let removeStart = try XCTUnwrap(source.range(of: "private func removeObserver(for pid: pid_t)"))
        let attach = source[attachStart.lowerBound..<ensureStart.lowerBound]
        let filter = try XCTUnwrap(attach.range(of: "desiredPIDs = Self.backgroundAXObserverTargets(desiredPIDs)"))
        XCTAssertTrue(attach.contains("desiredPIDs.insert(xpcApp.processIdentifier)"))
        XCTAssertTrue(attach[filter.upperBound...].contains("ensureObserver(for: pid)"))

        let ensure = source[ensureStart.lowerBound..<removeStart.lowerBound]
        let background = try XCTUnwrap(ensure.range(of: "Self.axProbeQueue.async"))
        let create = try XCTUnwrap(ensure.range(of: "AXObserverCreate(pid"))
        XCTAssertTrue(ensure[..<background.lowerBound].contains("guard Self.canUseBackgroundAX(for: pid)"))
        XCTAssertTrue(ensure[background.upperBound..<create.lowerBound].contains("guard Self.canUseBackgroundAX(for: pid)"))
        XCTAssertTrue(source.contains("if let frontPID = frontmostProbePID(input.frontPID == input.ownPID ? nil : input.frontPID,"))
        XCTAssertTrue(source.contains("for pid in onScreenXPCPIDs"))
    }

    private func windowInfo(
        _ pid: pid_t,
        number: Int = 1,
        bounds: CGRect = CGRect(x: 10, y: 20, width: 400, height: 300),
        alpha: Double = 1,
        layer: Int = 0,
        onscreen: Bool = true
    ) -> [String: Any] {
        [
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowNumber as String: NSNumber(value: number),
            kCGWindowBounds as String: bounds.dictionaryRepresentation,
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowIsOnscreen as String: onscreen
        ]
    }

    func testFinderMenuWindowOwnershipUsesFrontToBackOrderAndQuartzCoordinates() {
        let own = getpid()
        let finder = own + 1
        let dock = own + 2
        let ownWindow = windowInfo(own, number: 10)
        let finderWindow = windowInfo(finder, number: 20)
        let point = CGPoint(x: 50, y: 60)

        XCTAssertEqual(FinderMenuTarget.topmostWindowOwner(at: point, windows: [ownWindow, finderWindow], dockPIDs: [dock]), own)
        XCTAssertEqual(FinderMenuTarget.topmostWindowOwner(at: point, windows: [finderWindow, ownWindow], dockPIDs: [dock]), finder)
        XCTAssertNil(FinderMenuTarget.topmostWindowOwner(at: point, windows: [], dockPIDs: [dock]))
        XCTAssertNil(FinderMenuTarget.topmostWindowOwner(at: CGPoint(x: 410, y: 60), windows: [ownWindow], dockPIDs: [dock]))
        XCTAssertNil(FinderMenuTarget.topmostWindowOwner(at: CGPoint(x: 50, y: 320), windows: [ownWindow], dockPIDs: [dock]))
        XCTAssertEqual(FinderMenuTarget.topmostWindowOwner(at: CGPoint(x: 10, y: 20), windows: [ownWindow], dockPIDs: [dock]), own)

        let secondary = CGRect(x: -1600, y: -300, width: 500, height: 400)
        let secondaryWindow = windowInfo(own, number: 30, bounds: secondary)
        XCTAssertEqual(FinderMenuTarget.topmostWindowOwner(at: CGPoint(x: -1500, y: -200), windows: [secondaryWindow, finderWindow], dockPIDs: [dock]), own)
        XCTAssertNil(FinderMenuTarget.topmostWindowOwner(at: CGPoint(x: -1500, y: 200), windows: [secondaryWindow], dockPIDs: [dock]))

        let transparent = windowInfo(own, number: 31, alpha: 0)
        let hidden = windowInfo(own, number: 32, onscreen: false)
        let dockWindow = windowInfo(dock, number: 33, bounds: CGRect(x: 0, y: 0, width: 2000, height: 2000),
                                    layer: Int(CGWindowLevelForKey(.dockWindow)))
        XCTAssertEqual(
            FinderMenuTarget.topmostWindowOwner(at: point, windows: [transparent, hidden, dockWindow, finderWindow, ownWindow], dockPIDs: [dock]),
            finder
        )
        XCTAssertEqual(
            FinderMenuTarget.topmostWindowOwner(at: point, windows: [dockWindow, ownWindow, finderWindow], dockPIDs: [dock]),
            own
        )
        let overlay = windowInfo(own, number: 40, layer: 3)
        XCTAssertEqual(
            FinderMenuTarget.topmostWindowOwner(at: point, windows: [overlay, finderWindow],
                                                passThroughWindows: { [40] }, dockPIDs: [dock]),
            finder
        )
        XCTAssertEqual(
            FinderMenuTarget.topmostWindowOwner(at: point, windows: [overlay, ownWindow, finderWindow],
                                                passThroughWindows: { [40] }, dockPIDs: [dock]),
            own
        )
    }

    func testFinderMenuSkipsAXHitTestingForSelfOwnedWindowsFromBackground() {
        let own = getpid()
        let finder = own + 1
        let ownWindow = windowInfo(own, number: 10)
        let finderWindow = windowInfo(finder, number: 20)
        let finderElement = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
            .map { AXUIElementCreateApplication($0.processIdentifier) }
        let externalElement = finderElement ?? AXUIElementCreateApplication(getppid())

        let outcome = onBackground { () -> [Int] in
            let point = CGPoint(x: 50, y: 60)
            var ownHits = 0
            let ownLookup = FinderMenuTarget.WindowLookup(
                windows: { [ownWindow, finderWindow] },
                passThroughWindows: { [] },
                dockPIDs: [],
                hitTest: { _ in ownHits += 1; return nil }
            )
            let ownContext = FinderMenuTarget.read(at: point, canReadFinderWindow: true, lookup: ownLookup)
            let ownProcess = FinderMenuTarget.process(at: point, lookup: ownLookup)

            var externalHits = 0
            let externalLookup = FinderMenuTarget.WindowLookup(
                windows: { [finderWindow, ownWindow] },
                passThroughWindows: { [] },
                dockPIDs: [],
                hitTest: { received in
                    externalHits += 1
                    XCTAssertEqual(received, point)
                    return nil
                }
            )
            _ = FinderMenuTarget.read(at: point, canReadFinderWindow: true, lookup: externalLookup)
            _ = FinderMenuTarget.process(at: point, lookup: externalLookup)

            var overlayHits = 0
            let overlayLookup = FinderMenuTarget.WindowLookup(
                windows: { [ownWindow, finderWindow] },
                passThroughWindows: { [10] },
                dockPIDs: [],
                hitTest: { _ in overlayHits += 1; return externalElement }
            )
            let overlayProcess = FinderMenuTarget.process(at: point, lookup: overlayLookup)

            var expected: pid_t = 0
            _ = AXUIElementGetPid(externalElement, &expected)
            return [
                ownHits,
                ownContext == nil ? 1 : 0,
                ownProcess == own ? 1 : 0,
                externalHits,
                overlayHits,
                overlayProcess == expected ? 1 : 0
            ]
        }
        XCTAssertEqual(outcome, [0, 1, 1, 2, 1, 1])
    }

    func testFinderMenuTracksOwnPassThroughWindowsWithoutMainThreadAccess() {
        let window = makeWindow("Right-click pass-through overlay")
        defer {
            FinderMenuTarget.stopTrackingPassThroughWindows()
            window.close()
            FinderMenuTarget.refreshPassThroughWindows()
        }
        window.level = .screenSaver
        window.ignoresMouseEvents = true
        FinderMenuTarget.startTrackingPassThroughWindows()
        waitUntil(2) {
            let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window.windowNumber)) as? [[String: Any]] ?? []
            return (list.first?[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true
        }

        let height = NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height
        let point = CGPoint(x: window.frame.midX, y: height - window.frame.midY)
        let number = window.windowNumber

        func probe() -> (listed: Bool, hit: Bool) {
            onBackground {
                var listed = false
                var hit = false
                var live = FinderMenuTarget.WindowLookup.live
                let actualWindows = live.windows
                live.windows = {
                    let windows = actualWindows().filter {
                        ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == number
                    }
                    listed = !windows.isEmpty
                    return windows
                }
                live.hitTest = { _ in hit = true; return nil }
                live.dockPIDs = []
                _ = FinderMenuTarget.process(at: point, lookup: live)
                return (listed, hit)
            }
        }

        let overlay = probe()
        XCTAssertTrue(overlay.listed)
        XCTAssertTrue(overlay.hit, "a click-through overlay must allow the underlying hit-test")
        window.ignoresMouseEvents = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let interactive = probe()
        XCTAssertTrue(interactive.listed)
        XCTAssertFalse(interactive.hit, "an interactive self-owned window must not reach AX hit-testing")
    }

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}

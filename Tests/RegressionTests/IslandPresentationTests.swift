import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class IslandPresentationTests: XCTestCase {
    func testMeasuredShouldersAndPhysicalTopOnOffsetDisplay() throws {
        let screen = CGRect(x: -1728, y: 600, width: 1728, height: 1117)
        let left = CGRect(x: screen.minX, y: screen.maxY-32, width: 771, height: 32)
        let right = CGRect(x: screen.minX+956, y: screen.maxY-32, width: 772, height: 32)
        let geometry = try XCTUnwrap(IslandNotchGeometry(frame: screen, safeTop: 32, left: left, right: right))
        XCTAssertEqual(geometry.gap, 185)
        let closed = geometry.frame(on: screen, body: nil)
        let open = geometry.frame(on: screen, body: CGSize(width: 348, height: 124))
        XCTAssertEqual(closed.maxY, screen.maxY)
        XCTAssertEqual(open.maxY, closed.maxY)
        XCTAssertEqual(closed.height, 32)
        XCTAssertEqual(closed.width, 285)
        XCTAssertEqual(open.height, 156)
        let silhouette = geometry.silhouette(in: CGRect(origin: .zero, size: open.size))
        // At the camera/body transition, center and sides are continuous;
        // no neck, second capsule outline or separate optical surface.
        for y in [open.height-geometry.height-2, open.height-geometry.height, open.height-geometry.height+2] {
            XCTAssertTrue(silhouette.contains(CGPoint(x: open.width/2, y: y)))
            XCTAssertTrue(silhouette.contains(CGPoint(x: (open.width-closed.width)/2+geometry.shoulderFlare+3, y: y)))
        }
        XCTAssertFalse(silhouette.contains(CGPoint(x: 0, y: 0)))
        XCTAssertFalse(silhouette.contains(CGPoint(x: geometry.shoulderFlare+3, y: open.height-2)),
                       "Expanded body must not cover neighbouring menu-bar items at physical top")
        XCTAssertTrue(silhouette.contains(CGPoint(x: geometry.shoulderFlare+3, y: open.height-geometry.height-18)))
        let shoulders = geometry.shoulders(in: closed.width)
        XCTAssertEqual(closed.minX+shoulders.left.maxX, left.maxX, accuracy: 0.5)
        XCTAssertEqual(closed.minX+shoulders.right.minX, right.minX, accuracy: 0.5)
        XCTAssertNil(IslandNotchGeometry(frame: screen, safeTop: 0, left: left, right: right))
        XCTAssertNil(IslandNotchGeometry(frame: screen, safeTop: 32, left: nil, right: right))
    }

    func testNativeEligibilityRequiresEveryCapability() {
        for model in ["Mac17,10", "Mac17,11", "Mac17,12", "Mac17,13"] {
            XCTAssertTrue(IslandPresentationPolicy.supportsNativeIsland(model: model))
        }
        for model in ["Mac16,7", "Mac17,1", "Mac99,99", ""] {
            XCTAssertFalse(IslandPresentationPolicy.supportsNativeIsland(model: model))
        }
        for mask in 0..<128 {
            let bits = (0..<7).map { mask & (1 << $0) != 0 }
            XCTAssertEqual(IslandPresentationPolicy.mayStartNative(sdk: bits[0], os: bits[1],
                nativeHardware: bits[2], extensionPresent: bits[3], authorized: bits[4],
                foreground: bits[5], onNotchedDisplay: bits[6]), mask == 127)
        }
    }

    @MainActor
    func testNativeSuccessFallbackCancellationRecoveryAndStaleToken() {
        let driver = MockDriver()
        let router = NativeIslandProgressCoordinator(driver: driver, eligible: { $0 })
        var losses: [String] = []
        func present(_ id: String, _ fraction: Double? = 0.42, _ notched: Bool = true) -> Bool {
            router.present(id: id, symbol: "private file name", fraction: fraction, canCancel: true,
                           onNativeDisplay: notched, onLost: { losses.append($0) })
        }
        XCTAssertFalse(present("external", 0.1, false))
        XCTAssertEqual(driver.starts, 0)
        driver.accept = false
        XCTAssertFalse(present("denied"))
        for _ in 0..<100 { XCTAssertFalse(present("denied")) }
        XCTAssertEqual(driver.starts, 1)
        XCTAssertFalse(present("other-denied"))
        XCTAssertFalse(present("denied"))
        XCTAssertEqual(driver.starts, 2)
        driver.accept = true
        XCTAssertTrue(present("next"))
        XCTAssertEqual(driver.starts, 3)
        let token = driver.token!
        let oldLost = driver.lost
        XCTAssertTrue(router.matches(token: token))
        XCTAssertEqual(driver.last?.symbol, "arrow.up.arrow.down.circle.fill")
        XCTAssertEqual(driver.last?.percent, 42)
        XCTAssertTrue(present("next", 0.78))
        XCTAssertEqual(driver.starts, 3)
        XCTAssertEqual(driver.last?.percent, 78)
        driver.lost?()
        XCTAssertEqual(losses, ["next"])
        XCTAssertFalse(router.matches(token: token))
        XCTAssertFalse(present("next"))
        XCTAssertTrue(present("recovered", .infinity))
        XCTAssertNil(driver.last?.percent)
        oldLost?()
        XCTAssertEqual(router.activeID, "recovered")
        router.end()
        XCTAssertNil(router.activeID)
        XCTAssertFalse(router.matches(token: driver.token!))
        XCTAssertEqual(driver.ends, 2)
    }

    @MainActor
    func testActualNotchPanelClosedHoverExpandFoldAndRestore() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_NOTCH_QA"] == "1" else {
            throw XCTSkip("Opt-in real nonactivating window fixture")
        }
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
              let geometry = IslandNotchGeometry(frame: screen.frame, safeTop: screen.safeAreaInsets.top,
                  left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea),
              !IslandPresentationPolicy.supportsNativeIsland(model: IslandPresentationPolicy.hardwareModel)
        else { throw XCTSkip("Requires pointer on physical, non-native notch display") }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let fixture = DynamicIslandHUD.motionFixture()
        defer { fixture.dismissMotionFixture() }
        func wait(_ seconds: Double = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        fixture.presentNotchProgressFixture()
        wait()
        let panel = try XCTUnwrap(fixture.motionFixturePanel)
        XCTAssertTrue(fixture.motionFixtureAttached)
        XCTAssertEqual(panel.frame.maxY, screen.frame.maxY, accuracy: 0.5)
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 0.5)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.isVisible)
        let header = try XCTUnwrap(fixture.motionFixtureHeader as? IslandNotchHeaderView)
        XCTAssertEqual(header.frame.height, geometry.height, accuracy: 0.5)
        XCTAssertEqual(header.fixtureVisibleValue, "42%")
        XCTAssertEqual(header.fixtureVisibleShoulderSymbols, 1)
        @discardableResult
        func capture(_ name: String) -> NSBitmapImageRep? {
            guard CGPreflightScreenCaptureAccess(), let directory = ProcessInfo.processInfo.environment["FINDERX_NOTCH_CAPTURE_DIR"] else { return nil }
            // Window-only capture, never the desktop or other apps.
            let url = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", "\(panel.windowNumber)", url.path]
            do {
                try process.run()
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0)
                return try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url)))
            } catch {
                XCTFail("Window-only capture failed: \(error)")
                return nil
            }
        }
        func assertMatteContinuousSeam(_ bitmap: NSBitmapImageRep) throws {
            let scale = CGFloat(bitmap.pixelsHigh)/panel.frame.height
            let seam = Int(geometry.height*scale)
            for y in [seam-2, seam, seam+2] {
                let color = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide/2, y: y)?.usingColorSpace(.sRGB))
                XCTAssertGreaterThan(color.alphaComponent, 0.99)
                XCTAssertLessThan(max(color.redComponent, color.greenComponent, color.blueComponent), 0.05,
                                  "Actual WindowServer pixels may not show glass or a seam")
            }
            XCTAssertLessThan(bitmap.colorAt(x: 0, y: bitmap.pixelsHigh-1)?.alphaComponent ?? 1, 0.1)
        }
        if let windows = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(panel.windowNumber)) as? [[String: Any]],
           let window = windows.first(where: { ($0[kCGWindowNumber as String] as? Int) == panel.windowNumber }),
           let bounds = window[kCGWindowBounds as String] as? [String: Any],
           let quartzY = (bounds["Y"] as? NSNumber)?.doubleValue, screen.frame.origin == .zero {
            XCTAssertEqual(quartzY, 0, accuracy: 0.5)
        }
        panel.appearance = NSAppearance(named: .darkAqua)
        capture("closed")
        fixture.motionFixtureHover(true)
        wait()
        XCTAssertEqual(panel.frame.height, geometry.height+100, accuracy: 1)
        XCTAssertEqual(panel.frame.maxY, screen.frame.maxY, accuracy: 0.5)
        XCTAssertFalse(fixture.motionFixtureUsesDockGlass, "Attached island has exactly one black background")
        XCTAssertEqual(header.frame.height, panel.frame.height, accuracy: 1)
        XCTAssertNil(header.fixtureVisibleValue)
        XCTAssertEqual(header.fixtureVisibleShoulderSymbols, 0)
        let path = try XCTUnwrap(header.fixtureSilhouette)
        let seam = panel.frame.height-geometry.height
        for y in [seam-2, seam, seam+2] {
            XCTAssertTrue(path.contains(CGPoint(x: panel.frame.width/2, y: y)))
        }
        if let bitmap = capture("expanded-dark") { try assertMatteContinuousSeam(bitmap) }
        panel.appearance = NSAppearance(named: .aqua)
        wait(0.25)
        capture("expanded-light")
        func allButtons(_ view: NSView) -> [NSButton] {
            (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(allButtons)
        }
        let cancel = try XCTUnwrap(allButtons(panel.contentView!).first(where: {
            let label = $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return label == "Cancel" || label == "取消"
        }))
        cancel.performClick(nil)
        XCTAssertEqual(fixture.motionFixtureCancelCount, 1)
        fixture.motionFixtureHover(false)
        wait(0.65)
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 1)
        var updates: [Double] = []
        for step in 0..<30 {
            let start = CFAbsoluteTimeGetCurrent()
            fixture.presentNotchProgressFixture(fraction: Double(step)/30)
            updates.append((CFAbsoluteTimeGetCurrent()-start)*1000)
        }
        updates.sort()
        print("NOTCH_QA 30 compact progress updates p50=\(updates[15])ms p95=\(updates[28])ms")
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 1)
        fixture.presentMeterMotionFixture(level: 0.63, symbol: "speaker.wave.2.fill", duration: 1)
        XCTAssertTrue(panel.ignoresMouseEvents)
        wait(0.25)
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 1, "Volume never opens a second lower capsule")
        XCTAssertEqual(header.fixtureVisibleValue, "63%")
        XCTAssertEqual(header.fixtureVisibleShoulderSymbols, 1)
        XCTAssertFalse(fixture.motionFixtureUsesDockGlass)
        capture("volume-63")
        wait(0.9)
        XCTAssertEqual(fixture.motionFixtureMode, "progress")
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 1)
        fixture.presentNotchMediaFixture()
        wait(0.2)
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 1)
        XCTAssertEqual(header.fixtureVisibleShoulderSymbols, 2)
        XCTAssertNil(header.fixtureVisibleValue)
        capture("media-compact")
        fixture.motionFixtureHover(true)
        let expandDeadline = Date().addingTimeInterval(1.0)
        while panel.frame.height <= geometry.height+50 && Date() < expandDeadline { wait(0.03) }
        wait(0.24)
        XCTAssertEqual(panel.frame.height, geometry.height+58,accuracy:1)
        XCTAssertEqual(header.fixtureVisibleShoulderSymbols, 0)
        XCTAssertFalse(fixture.motionFixtureUsesDockGlass)
        if let bitmap = capture("media-light") { try assertMatteContinuousSeam(bitmap) }
        fixture.motionFixtureHover(false)
        wait(0.7)
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 1)
        fixture.presentNotchMeetingFixture()
        wait(0.2)
        fixture.motionFixtureHover(true)
        wait()
        XCTAssertGreaterThan(panel.frame.height, geometry.height+60)
        fixture.motionFixtureHover(false)
        wait(0.7)
        XCTAssertEqual(panel.frame.height, geometry.height, accuracy: 1)
        // The real user may change their own foreground during a fixture.
        // The fixture itself must never become the foreground or key window.
        let endFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if endFront != front {
            XCTAssertNotEqual(endFront, ProcessInfo.processInfo.processIdentifier)
            print("NOTCH_QA foreground changed externally during nonactivating fixture")
        }
        XCTAssertFalse(panel.isKeyWindow)
        fixture.dismissMotionFixture()
        XCTAssertFalse(panel.isVisible)
    }
}

@MainActor
private final class MockDriver: NativeIslandProgressDriver {
    var accept = true
    var starts = 0
    var ends = 0
    var token: String?
    var last: NativeIslandProgressSnapshot?
    var lost: (() -> Void)?
    var isAvailable: Bool { true }
    var hasPendingCleanup: Bool { false }
    func start(token: String, snapshot: NativeIslandProgressSnapshot, lost: @escaping () -> Void) -> Bool {
        starts += 1
        guard accept else { return false }
        self.token = token; last = snapshot; self.lost = lost
        return true
    }
    func update(_ snapshot: NativeIslandProgressSnapshot) { last = snapshot }
    func end() { ends += 1 }
    func recoverOrphans() {}
    func finishForTermination() async {}
}

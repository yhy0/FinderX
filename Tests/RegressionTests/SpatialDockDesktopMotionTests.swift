import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockDesktopMotionTests: XCTestCase {
    func testDesktopMovementUsesLocalOrderingAndIgnoresOtherDisplays() {
        let origin = SpatialDockSnapshot(windows: [], blockedDisplays: [], activeSpaceIDs: [1: 81, 2: 4])
        var next = SpatialDockSnapshot(windows: [], blockedDisplays: [], activeSpaceIDs: [1: 7, 2: 4],
                                       desktopOrder: [1: [81, 42, 7], 2: [4, 19]])
        XCTAssertEqual(next.movement(on: 1, from: origin), .next)
        XCTAssertNil(next.movement(on: 2, from: origin))
        XCTAssertNil(next.movement(on: 1, from: nil))
        next.desktopOrder[1] = [7, 81]
        XCTAssertEqual(next.movement(on: 1, from: origin), .previous)
        next.desktopOrder[1] = [7]
        XCTAssertEqual(next.movement(on: 1, from: origin), .neutral)
        let blocked = SpatialDockSnapshot(windows: [], blockedDisplays: [1], activeSpaceIDs: next.activeSpaceIDs)
        XCTAssertNil(blocked.movement(on: 1, from: origin))
    }

    @MainActor
    func testProgressiveMembershipBatchDoesNotReplaySpaceReflection() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_RAIL_LIVE"] == "1", !FinderMotion.shouldReduceMotion else {
            throw XCTSkip("Opt-in native Dock progressive membership fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = SpatialDockPanel(displayID: try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let icon = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil).flatMap(SpatialDockIconRaster.image)
        func render(_ ids: [pid_t], movement: SpatialDockDesktopMovement? = nil, animated: Bool = true) {
            let rail = ids.map { SpatialDockRailItem.dynamic(.init(pid: $0, windows: []), name: "Fixture") }
                + [.init(id: .trash, section: .resources, title: "Trash")]
            panel.renderRail(rail, media: nil, on: screen, icon: { _ in icon }, animatedMembership: animated, desktopMovement: movement)
        }
        render([80001], animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        panel.setScopeInteractionEnabled(false)
        render([80001, 80002], movement: .next)
        panel.setScopeInteractionEnabled(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.40))
        let firstIdentity = try XCTUnwrap(panel.bar.membershipObjectID(for: 80001))
        XCTAssertFalse(panel.bar.hasScopeReflection)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        render([80001, 80002, 80003])
        XCTAssertEqual(panel.bar.membershipObjectID(for: 80001), firstIdentity)
        XCTAssertNotNil(panel.bar.membershipObjectID(for: 80003))
        XCTAssertFalse(panel.bar.hasScopeReflection, "Deferred membership is not another desktop movement")
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
    }

    @MainActor
    func testLiveDesktopChangesRetargetAndReleaseTransientLayers() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_RAIL_LIVE"] == "1",
              #available(macOS 14.0, *), !FinderMotion.shouldReduceMotion else {
            throw XCTSkip("Opt-in desktop transition fixture using a nonactivating panel")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = SpatialDockPanel(displayID: try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let bar = panel.bar
        let track = SpatialMediaTrack(source: .qqMusic, title: "Fixture", artist: "Sample", playing: true,
                                      duration: nil, position: nil, updatedAt: ProcessInfo.processInfo.systemUptime)
        let icon = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil).flatMap(SpatialDockIconRaster.image)
        let wide: [pid_t] = [1, 2, 3, 4, 5, 6, 7]
        let short: [pid_t] = [1, 2, 8]
        func render(_ ids: [pid_t], _ movement: SpatialDockDesktopMovement? = nil) {
            let rail = ids.map { SpatialDockRailItem.dynamic(.init(pid: $0 + 80000, windows: []), name: "Fixture") }
                + [.init(id: .trash, section: .resources, title: "Trash")]
            if movement != nil {
                panel.setScopeInteractionEnabled(false)
                XCTAssertTrue(panel.panel.ignoresMouseEvents)
            }
            panel.renderRail(rail, media: track, on: screen, musicPinned: true, icon: { _ in icon },
                             animatedMembership: movement != nil, desktopMovement: movement)
            panel.setScopeInteractionEnabled(true)
        }
        func wait(_ seconds: TimeInterval) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        func musicX() -> CGFloat { panel.panel.frame.minX + (bar.activityFrame?.midX ?? -1000) }
        render(wide)
        wait(0.35)
        let playerID = try XCTUnwrap(bar.subviews.flatMap(\.subviews).first { $0 is SpatialDockMediaPill })
        let common = try XCTUnwrap(bar.membershipObjectID(for: 80001))
        let departing = try XCTUnwrap(bar.membershipObjectID(for: 80003))
        let startWidth = bar.visibleGlassFrame.width
        let startX = musicX()
        let originalWindowWidth = panel.panel.frame.width
        render(short, .next)
        XCTAssertTrue(panel.panel.ignoresMouseEvents)
        XCTAssertEqual(panel.panel.frame.width, originalWindowWidth, accuracy: 1)
        XCTAssertEqual(bar.retiringTileCount, 5)
        XCTAssertNil(bar.membershipObjectID(for: 80003))
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
           !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            XCTAssertTrue(bar.hasScopeReflection)
        }
        wait(0.075)
        let partial = bar.visibleGlassFrame.width
        let partialX = musicX()
        XCTAssertGreaterThan(startWidth, partial + 1)
        XCTAssertGreaterThan(startX, partialX + 1)
        render(wide, .previous)
        XCTAssertEqual(bar.membershipObjectID(for: 80003), departing)
        wait(0.50)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        XCTAssertFalse(bar.hasScopeReflection)
        XCTAssertEqual(bar.retiringTileCount, 0)
        XCTAssertEqual(bar.visibleGlassFrame.width, startWidth, accuracy: 1)
        XCTAssertEqual(musicX(), startX, accuracy: 1)
        render(short, .next)
        wait(0.50)
        XCTAssertLessThan(bar.visibleGlassFrame.width, partial)
        XCTAssertLessThan(musicX(), partialX)
        XCTAssertLessThan(panel.panel.frame.width, originalWindowWidth)
        XCTAssertEqual(bar.membershipObjectID(for: 80001), common)
        XCTAssertTrue(bar.subviews.flatMap(\.subviews).contains { $0 === playerID })
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        XCTAssertEqual(bar.retiringTileCount, 0)
        render([2, 1, 8], .previous)
        XCTAssertTrue(panel.panel.ignoresMouseEvents, "A reorder changes hit targets even when the IDs are unchanged")
        wait(0.48)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        XCTAssertEqual(bar.membershipObjectID(for: 80001), common)
        render([2, 1, 8])
        XCTAssertFalse(bar.hasScopeReflection, "A normal refresh must not replay the desktop animation")

        let meter = MotionLabFrameMeter()
        defer { meter.stop() }
        var report: MotionLabFrameReport?
        var motions = 0, shielded = 0, changes = 0
        var widths = Set<Int>()
        var previousWidth = bar.visibleGlassFrame.width
        var nextAt = CACurrentMediaTime() + 0.1
        var renderMS: [Double] = []
        let started = meter.start(view: bar, requestedFPS: min(120, screen.maximumFramesPerSecond),
                                  seconds: 6, onSample: { now, _, _ in
            if now >= nextAt, motions < 14 {
                let forward = motions.isMultiple(of: 2)
                let start = CACurrentMediaTime()
                render(forward ? wide : short, forward ? .previous : .next)
                renderMS.append((CACurrentMediaTime() - start) * 1000)
                if panel.panel.ignoresMouseEvents { shielded += 1 }
                motions += 1
                nextAt = now + ((5...8).contains(motions) ? 0.105 : 0.43)
            }
            let width = bar.visibleGlassFrame.width
            if abs(previousWidth - width) > 0.5 { changes += 1 }
            previousWidth = width
            widths.insert(Int(width.rounded()))
        }, completion: { report = $0 })
        XCTAssertTrue(started)
        let deadline = Date().addingTimeInterval(8)
        while report == nil, Date() < deadline {
            autoreleasepool { wait(0.02) }
        }
        let result = try XCTUnwrap(report)
        wait(0.50)
        XCTAssertEqual(motions, 14)
        XCTAssertEqual(shielded, motions)
        XCTAssertGreaterThan(widths.count, 5)
        XCTAssertGreaterThan(changes, motions * 2)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        XCTAssertFalse(bar.hasScopeReflection)
        XCTAssertEqual(bar.retiringTileCount, 0)
        XCTAssertEqual(bar.membershipObjectID(for: 80001), common)
        XCTAssertTrue(bar.subviews.flatMap(\.subviews).contains { $0 === playerID })
        XCTAssertTrue(bar.presentationIconFrames.allSatisfy { abs($0.midY - 32) < 0.5 })
        XCTAssertEqual(bar.activityFrame?.midY ?? 0, 32, accuracy: 0.5)
        let sorted = renderMS.sorted()
        let p95 = sorted.isEmpty ? 0 : sorted[Int(ceil(0.95 * Double(sorted.count))) - 1]
        print(String(format: "SPATIAL_DESKTOP_MOTION %d changes %d animated frames %d glass widths %dHz %.2f callback/s P95 %.2fms max %.2fms render P95 %.3fms CPU %.2f%%",
                     motions, changes, widths.count, result.targetFPS, result.fps, result.p95Milliseconds,
                     result.maxMilliseconds, p95, result.resources?.cpuPercent ?? -1))
    }
}

import AppKit
import XCTest
@testable import FinderX

/// 顶部液态玻璃结果胶囊：文件操作后显示路径面包屑，并在同一条胶囊里提供撤销 / 在访达中显示 / 关闭。
/// 只使用独立的 HUD fixture 与合成路径，不触碰共享 HUD、真实文件或系统访达。
@MainActor
final class HUDActionPillTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func content(undo: (() -> Void)? = nil, reveal: [URL] = [],
                         breadcrumb: String = "Clients › Juniper Studio › 2026") -> HUDFileResultContent {
        HUDFileResultContent(
            symbol: "arrow.right.circle.fill",
            title: L("已移至", "Moved to"),
            breadcrumb: breadcrumb,
            countText: nil,
            accent: .controlAccentColor,
            undoTitle: undo == nil ? nil : L("撤销移动", "Undo Move"),
            onUndo: undo,
            revealURLs: reveal,
            revealTitle: L("在访达中显示", "Show in Finder")
        )
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testBreadcrumbKeepsLeafAndCollapsesDeepMiddle() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let shallow = URL(fileURLWithPath: "/Users/tester/Clients/Juniper Studio/2026", isDirectory: true)
        XCTAssertEqual(HUDPathBreadcrumb.components(for: shallow, home: home), ["~", "Clients", "Juniper Studio", "2026"])
        XCTAssertEqual(HUDPathBreadcrumb.compact(HUDPathBreadcrumb.components(for: shallow, home: home)),
                       "~ › Clients › Juniper Studio › 2026")

        let deep = URL(fileURLWithPath: "/Users/tester/Clients/Juniper Studio/2026/Q4/Contracts/Signed", isDirectory: true)
        let compact = HUDPathBreadcrumb.compact(HUDPathBreadcrumb.components(for: deep, home: home))
        XCTAssertEqual(compact, "~ › … › Contracts › Signed")
        XCTAssertTrue(compact.hasSuffix("Signed"), "The destination folder stays visible")

        let volume = URL(fileURLWithPath: "/Volumes/Backup/Archive", isDirectory: true)
        XCTAssertEqual(HUDPathBreadcrumb.components(for: volume, home: home), ["Backup", "Archive"])

        let files = [URL(fileURLWithPath: "/tmp/a/x.txt"), URL(fileURLWithPath: "/tmp/a/b/y.txt")]
        XCTAssertEqual(HUDPathBreadcrumb.commonDirectory(of: files)?.path, "/tmp/a")
    }

    func testActionablePillShowsBreadcrumbUndoAndRevealWithoutClippingAndTriggersCallbacks() throws {
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        var undoCount = 0
        var closeObserved = false
        fixture.presentFileResultFixture(content(undo: { undoCount += 1 },
                                                 reveal: [URL(fileURLWithPath: "/tmp/finderx-hud-pill/report.pdf")]))
        let pill = try XCTUnwrap(fixture.motionFixtureActionPill)
        let panel = try XCTUnwrap(fixture.motionFixturePanel)
        panel.contentView?.layoutSubtreeIfNeeded()
        pill.layoutSubtreeIfNeeded()

        XCTAssertEqual(fixture.motionFixtureMode, "fileResult")
        XCTAssertTrue(fixture.motionFixtureIsVisible)
        XCTAssertFalse(fixture.motionFixtureIgnoresMouseEvents, "Action buttons must receive clicks")
        XCTAssertTrue(pill.messageLabel.stringValue.contains("Juniper Studio › 2026"), pill.messageLabel.stringValue)
        XCTAssertFalse(pill.undoButton.isHidden)
        XCTAssertFalse(pill.revealButton.isHidden)
        XCTAssertFalse(pill.closeButton.isHidden)

        for control in [pill.iconView, pill.messageLabel, pill.undoButton, pill.revealButton, pill.closeButton] as [NSView] {
            let frame = control.convert(control.bounds, to: pill)
            XCTAssertGreaterThan(frame.width, 0, "\(control) collapsed")
            XCTAssertTrue(pill.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(control) clipped: \(frame) in \(pill.bounds)")
            XCTAssertGreaterThanOrEqual(frame.minY, -0.5)
            XCTAssertLessThanOrEqual(frame.maxY, pill.bounds.height + 0.5)
        }
        let ordered = [pill.iconView, pill.messageLabel, pill.undoButton, pill.revealButton, pill.closeButton] as [NSView]
        for (left, right) in zip(ordered, ordered.dropFirst()) {
            XCTAssertLessThanOrEqual(left.convert(left.bounds, to: pill).maxX, right.convert(right.bounds, to: pill).minX + 0.5,
                                     "Controls overlap")
        }
        XCTAssertEqual(pill.bounds.height, HUDActionPillView.height, accuracy: 0.5)
        XCTAssertLessThanOrEqual(panel.frame.width, 640, "Pill stays narrow")

        // Reveal uses the injected callback so the test never opens Finder.
        var revealed = 0
        pill.onReveal = { revealed += 1 }
        pill.onClose = { closeObserved = true }
        pill.revealButton.performClick(nil)
        XCTAssertEqual(revealed, 1)
        XCTAssertTrue(closeObserved, "Reveal dismisses the pill")

        closeObserved = false
        pill.undoButton.performClick(nil)
        XCTAssertEqual(undoCount, 1)
        XCTAssertFalse(pill.undoButton.isEnabled, "Undo disables after one click")
        pill.undoButton.performClick(nil)
        XCTAssertEqual(undoCount, 1, "Repeated clicks do not undo twice")
        XCTAssertTrue(closeObserved)
    }

    func testCloseButtonDismissesActionPill() throws {
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        fixture.presentFileResultFixture(content())
        let pill = try XCTUnwrap(fixture.motionFixtureActionPill)
        XCTAssertTrue(pill.undoButton.isHidden, "No undo action means no Undo button")
        XCTAssertTrue(pill.revealButton.isHidden, "No result URL means no Show in Finder button")
        pill.closeButton.performClick(nil)
        XCTAssertFalse(fixture.motionFixtureIsVisible)
    }

    func testHoverPausesAutoDismissUntilPointerLeaves() throws {
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        fixture.presentFileResultFixture(content(undo: {}), duration: 1.0)
        XCTAssertTrue(fixture.motionFixtureDismissScheduled)

        fixture.motionFixtureActionPillHover(true)
        XCTAssertTrue(fixture.motionFixtureActionPillHovered)
        XCTAssertFalse(fixture.motionFixtureDismissScheduled, "Hover cancels the pending auto-dismiss")
        spin(1.6)
        XCTAssertTrue(fixture.motionFixtureIsVisible, "Pill stays while the pointer is over it")
        XCTAssertEqual(fixture.motionFixtureMode, "fileResult")

        fixture.motionFixtureActionPillHover(false)
        XCTAssertFalse(fixture.motionFixtureActionPillHovered)
        XCTAssertTrue(fixture.motionFixtureDismissScheduled, "Leaving resumes the countdown")
        spin(2.0)
        XCTAssertFalse(fixture.motionFixtureIsVisible, "Pill dismisses after the pointer leaves")
    }

    func testActionPillAutoDismissesWithoutHover() throws {
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        let presentedAt = ProcessInfo.processInfo.systemUptime
        fixture.presentFileResultFixture(content(), duration: 1.0)
        XCTAssertTrue(fixture.motionFixtureIsVisible)
        XCTAssertTrue(fixture.motionFixtureDismissScheduled)

        // Main-queue timers can run late on a loaded CI runner. Wait for the
        // real auto-dismiss path, failing only if it never completes.
        let deadline = ProcessInfo.processInfo.systemUptime + 10.0
        while fixture.motionFixtureIsVisible, ProcessInfo.processInfo.systemUptime < deadline {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            RunLoop.main.run(until: Date().addingTimeInterval(max(0.001, min(0.025, remaining))))
        }
        XCTAssertFalse(fixture.motionFixtureIsVisible,
            "Pill did not auto-dismiss (hovered: \(fixture.motionFixtureActionPillHovered), dismissal scheduled: \(fixture.motionFixtureDismissScheduled))")
        if !fixture.motionFixtureIsVisible {
            XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - presentedAt, 1.0,
                "Pill must remain visible for its full display duration")
        }
    }

    func testNonActionableStatusPillKeepsCompactLayoutAndIgnoresMouse() throws {
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        fixture.presentStatusToastFixture(symbol: "eye.fill", title: L("已显示隐藏文件", "Hidden Files Shown"), duration: 4)
        let panel = try XCTUnwrap(fixture.motionFixturePanel)
        XCTAssertEqual(fixture.motionFixtureMode, "status")
        XCTAssertTrue(fixture.motionFixtureIgnoresMouseEvents, "Plain status pills stay click-through")
        let statusWidth = panel.frame.width
        XCTAssertLessThanOrEqual(statusWidth, 368.5)
        XCTAssertEqual(panel.frame.height, 40, accuracy: 0.5)
        let controls = try XCTUnwrap(fixture.motionFixtureStatusControls)
        XCTAssertEqual(controls.title.stringValue, L("已显示隐藏文件", "Hidden Files Shown"))
        if let pill = fixture.motionFixtureActionPill {
            XCTAssertTrue(pill.isHidden || pill.superview == nil, "Action controls never appear on plain status pills")
        }

        fixture.presentFileResultFixture(content(undo: {}))
        XCTAssertEqual(fixture.motionFixtureMode, "fileResult")
        fixture.presentStatusToastFixture(symbol: "eye.slash.fill", title: L("已隐藏隐藏文件", "Hidden Files Hidden"), duration: 4)
        XCTAssertEqual(fixture.motionFixtureMode, "status")
        XCTAssertTrue(fixture.motionFixtureIgnoresMouseEvents)
        XCTAssertEqual(panel.frame.height, 40, accuracy: 0.5)
        if let pill = fixture.motionFixtureActionPill {
            XCTAssertTrue(pill.isHidden || pill.superview == nil)
        }
    }

    func testDeepBreadcrumbStaysSingleLineAndBounded() throws {
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        let deep = (1...12).map { "Very Long Folder Name Number \($0)" }.joined(separator: " › ")
        fixture.presentFileResultFixture(content(undo: {}, reveal: [URL(fileURLWithPath: "/tmp/x")], breadcrumb: deep))
        let pill = try XCTUnwrap(fixture.motionFixtureActionPill)
        let panel = try XCTUnwrap(fixture.motionFixturePanel)
        panel.contentView?.layoutSubtreeIfNeeded()
        pill.layoutSubtreeIfNeeded()
        XCTAssertEqual(pill.messageLabel.lineBreakMode, .byTruncatingMiddle)
        XCTAssertLessThanOrEqual(pill.messageLabel.frame.width, HUDActionPillView.maxTextWidth + 4.5)
        XCTAssertLessThanOrEqual(panel.frame.width, 640)
        XCTAssertEqual(panel.frame.height, 40, accuracy: 0.5)
        let close = pill.closeButton.convert(pill.closeButton.bounds, to: pill)
        XCTAssertTrue(pill.bounds.insetBy(dx: -0.5, dy: -0.5).contains(close))
    }
}


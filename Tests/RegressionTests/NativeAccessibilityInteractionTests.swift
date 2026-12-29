#if DEBUG
import AppKit
import XCTest
@testable import FinderX

final class NativeAccessibilityInteractionTests: XCTestCase {
    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor
    func testWorkspaceTabExposesSelectedRoleAndGuardedCloseAndRename() throws {
        _ = NSApplication.shared
        let tab = WorkspaceTabPillView(title: "Fixture", symbol: "folder", colorTag: .none,
                                       isPinned: false, canClose: true)
        var selections = 0, closes = 0, renames = 0
        tab.onSelect = { selections += 1 }
        tab.onClose = { closes += 1 }
        tab.onRename = { renames += 1 }
        XCTAssertTrue(tab.isAccessibilityElement())
        XCTAssertEqual(tab.accessibilityRole(), .radioButton)
        XCTAssertEqual(tab.accessibilityLabel(), "Fixture")
        XCTAssertFalse(tab.isAccessibilitySelected())
        XCTAssertTrue(tab.accessibilityPerformPress())
        XCTAssertEqual(selections, 1)
        tab.setActive(true, animated: false)
        XCTAssertTrue(tab.isAccessibilitySelected())
        XCTAssertEqual(tab.accessibilityValue() as? NSNumber, NSNumber(value: true))
        let close = try XCTUnwrap(tab.accessibilityCustomActions()?.first { $0.name == L("关闭标签页", "Close Tab") })
        let rename = try XCTUnwrap(tab.accessibilityCustomActions()?.first { $0.name == L("重命名标签页", "Rename Tab") })
        XCTAssertTrue(rename.handler?() ?? false)
        XCTAssertEqual(renames, 1)
        XCTAssertTrue(close.handler?() ?? false)
        XCTAssertEqual(closes, 1)
        tab.applyState(title: "Pinned fixture", isPinned: true)
        XCTAssertEqual(tab.accessibilityLabel(), "Pinned fixture")
        XCTAssertEqual(tab.accessibilityHelp(), L("已固定标签页", "Pinned Tab"))
        XCTAssertFalse(tab.accessibilityCustomActions()?.contains { $0.name == close.name } ?? true)
        XCTAssertFalse(close.handler?() ?? true, "A stale close action cannot close a pinned tab")
        XCTAssertEqual(closes, 1)
        tab.beginInlineRename(currentText: "Pinned fixture", placeholder: "Fixture", onCommit: {_ in})
        XCTAssertFalse(tab.isAccessibilityElement(), "The native text field remains accessible for rename")
        XCTAssertFalse(tab.accessibilityPerformPress())
        XCTAssertFalse(rename.handler?() ?? true)
        let field = try XCTUnwrap(descendants(tab).compactMap { $0 as? NSTextField }.first { !$0.isHidden && $0.isEditable })
        XCTAssertEqual(field.accessibilityLabel(), L("重命名标签页", "Rename Tab"))
    }

    @MainActor
    func testWorkspaceTabGroupChangesSelectedChildThroughActualHost() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-AX-Workspace-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "FinderX.AXFixture." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = WorkspaceTabHostViewController(sessionDefaults: defaults, sessionHomeDirectory: root)
        defer { host.stopBackgroundTasks() }
        _ = host.view
        host.createNewWorkspaceTab()
        let group = try XCTUnwrap(descendants(host.view).first { $0.accessibilityRole() == .tabGroup })
        let pills = descendants(group).compactMap { $0 as? WorkspaceTabPillView }
        XCTAssertGreaterThanOrEqual(pills.count, 2)
        let before = try XCTUnwrap(pills.first { $0.isAccessibilitySelected() })
        let next = try XCTUnwrap(pills.first { $0 !== before })
        XCTAssertTrue(next.accessibilityPerformPress())
        XCTAssertTrue(next.isAccessibilitySelected())
        XCTAssertFalse(before.isAccessibilitySelected())
        XCTAssertTrue(group.accessibilitySelectedChildren()?.contains { ($0 as? NSView) === next } ?? false)
    }

    @MainActor
    func testGlassMenuAXPressRespectsDisabledAndCannotExecuteTwice() throws {
        _ = NSApplication.shared
        var command = 0, disabled = 0
        let menu = GlassMorphMenu.accessibilityFixture(items: [
            .action(title: "Fixture", subtitle: "Secondary", isSelected: true, handler: { command += 1 }),
            .action(title: "Unavailable", isEnabled: false, handler: { disabled += 1 })
        ])
        defer { menu.dismiss(animated: false) }
        let rows = menu.accessibilityFixtureRows
        let enabled = try XCTUnwrap(rows.first)
        let unavailable = try XCTUnwrap(rows.last)
        XCTAssertTrue(enabled.isAccessibilityElement())
        XCTAssertEqual(enabled.accessibilityRole(), .menuItem)
        XCTAssertEqual(enabled.accessibilityLabel(), "Fixture")
        XCTAssertEqual(enabled.accessibilityHelp(), "Secondary")
        XCTAssertTrue(enabled.isAccessibilityEnabled())
        XCTAssertTrue(enabled.isAccessibilitySelected())
        XCTAssertFalse(unavailable.isAccessibilityEnabled())
        XCTAssertFalse(unavailable.accessibilityPerformPress())
        XCTAssertTrue(enabled.accessibilityPerformPress())
        XCTAssertFalse(enabled.accessibilityPerformPress(), "A dismissing row cannot execute the command again")
        let end = Date().addingTimeInterval(0.15)
        while command == 0, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(command, 1)
        XCTAssertEqual(disabled, 0)
    }

    @MainActor
    func testMusicCompactAXTransportProgressAndStaleIdentityGuards() throws {
        _ = NSApplication.shared
        let pill = SpatialDockMediaPill(frame: CGRect(x: 0, y: 0, width: 160, height: 44))
        defer { pill.releaseResources() }
        func track(_ source: SpatialMediaSource = .music, title: String = "Fixture", bundle: String? = nil) -> SpatialMediaTrack {
            .init(source: source, title: title, artist: "Synthetic", playing: false,
                  duration: 90, position: 3, updatedAt: ProcessInfo.processInfo.systemUptime, appBundleID: bundle)
        }
        var commands: [SpatialMediaCommand] = []
        pill.onCommand = { _, command in commands.append(command) }
        pill.apply(track(), expanded: false)
        let previous = try XCTUnwrap(pill.accessibilityCustomActions()?.first { $0.name == L("上一首", "Previous") })
        let next = try XCTUnwrap(pill.accessibilityCustomActions()?.first { $0.name == L("下一首", "Next") })
        let back = try XCTUnwrap(pill.accessibilityCustomActions()?.first { $0.name == L("后退 10 秒", "Back 10 Seconds") })
        let forward = try XCTUnwrap(pill.accessibilityCustomActions()?.first { $0.name == L("前进 10 秒", "Forward 10 Seconds") })
        XCTAssertTrue((pill.accessibilityValue() as? String)?.contains("0:03 / 1:30") ?? false)
        XCTAssertTrue(previous.handler?() ?? false)
        XCTAssertTrue(next.handler?() ?? false)
        XCTAssertTrue(back.handler?() ?? false)
        XCTAssertTrue(forward.handler?() ?? false)
        XCTAssertEqual(commands.prefix(3), [.previous, .next, .seek(0)])
        guard let last = commands.last, case .seek(let position) = last else { return XCTFail("No accessible seek delivered") }
        XCTAssertEqual(position, 10, accuracy: 0.001)
        pill.apply(track(title: "Next fixture"), expanded: false)
        XCTAssertFalse(previous.handler?() ?? true)
        XCTAssertFalse(forward.handler?() ?? true)
        pill.apply(track(.qqMusic), expanded: false)
        XCTAssertFalse(pill.accessibilityCustomActions()?.contains { $0.name == forward.name } ?? true)
        pill.apply(track(.system), expanded: false)
        XCTAssertFalse(pill.accessibilityCustomActions()?.contains { $0.name == previous.name } ?? true)
        XCTAssertEqual(commands.count, 4)
    }

    @MainActor
    func testSharedFallbackPillPreservesFocusedButtonAndNeverStealsSearchFocus() throws {
        _ = NSApplication.shared
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 180))
        let bar = SpaceCategoryPillBar(titles: ["One", "Two", "Three"], forcedFallbackMaterial: .frostedGlass)
        bar.frame = NSRect(x: 20, y: 90, width: 300, height: 30)
        let search = NSSearchField(frame: NSRect(x: 20, y: 20, width: 220, height: 30))
        host.addSubview(bar)
        host.addSubview(search)
        let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func button(_ index: Int) throws -> NSButton {
            try XCTUnwrap(descendants(bar).compactMap { $0 as? NSButton }.first { $0.tag == index })
        }
        bar.select(index: 1, animated: false)
        XCTAssertTrue(window.makeFirstResponder(try button(2)))
        let old = try button(2)
        bar.updateTitles(["一", "二", "三"])
        let current = try button(2)
        XCTAssertFalse(current === old)
        XCTAssertTrue(window.firstResponder === current)
        XCTAssertEqual(bar.selectedIndex, 1, "Focus restoration is not selection")
        XCTAssertTrue(window.makeFirstResponder(search))
        let editor = search.currentEditor()
        bar.updateTitles(["Uno", "Dos", "Tres"])
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(bar.selectedIndex, 1)
    }
}
#endif

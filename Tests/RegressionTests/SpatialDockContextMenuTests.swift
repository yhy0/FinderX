import AppKit
import XCTest
@testable import FinderX

final class SpatialDockContextMenuTests: XCTestCase {
    @MainActor
    func testNativeRestoreIsExclusiveToDockBackgroundRightClick() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel = SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let group = SpatialDockAppGroup(pid: 9001, windows: [])
        let entry = SpatialDockRailItem.dynamic(group, name: "Fixture")
        let track = try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Fixture",artist:"Sample",state:"playing",durationMS:1000,positionMS:0,now:ProcessInfo.processInfo.systemUptime))
        panel.renderRail([entry], media:track, on:screen, activities:[.playing(track)], icon:{ _ in nil })
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        var routed: SpatialDockContextMenuScope?
        panel.bar.selectItem = { _,_,menu in if menu { routed = .item } }
        panel.bar.activityMenu = { kind,_ in routed = kind == nil ? .dockBackground : .item }
        func rightClick(_ point:NSPoint) throws {
            let location = panel.bar.convert(point,to:nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with:.rightMouseDown,location:location,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
            panel.bar.rightMouseDown(with:event)
        }
        let tile = try XCTUnwrap(panel.bar.membershipFrames[entry.id])
        try rightClick(NSPoint(x:tile.midX,y:tile.midY))
        XCTAssertEqual(routed,.item)
        XCTAssertFalse(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:true))
        routed = nil
        let activity = try XCTUnwrap(panel.bar.activityFrames[.music])
        try rightClick(NSPoint(x:activity.midX,y:activity.midY))
        XCTAssertEqual(routed,.item)
        XCTAssertFalse(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:true))
        routed = nil
        let glass = panel.bar.visibleGlassFrame
        let empty = NSPoint(x:glass.minX+2,y:glass.midY)
        XCTAssertTrue(glass.contains(empty))
        XCTAssertFalse(tile.contains(empty))
        try rightClick(empty)
        XCTAssertEqual(routed,.dockBackground)
        XCTAssertTrue(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:true))
        XCTAssertFalse(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:false))
        XCTAssertFalse(SpatialDockContextMenuScope.item.showsNativeDockRestore(hidesNativeDock:false))
    }

    func testMenuPopUpPositionCentersAboveIconAndClampsToScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let menuSize = CGSize(width: 240, height: 220)

        // Centered icon above dock: bottom edge should sit cleanly 10pt above anchor.y
        let midAnchor = CGPoint(x: 720, y: 76)
        let midOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: midAnchor,
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(midOrigin.x, 720 - 120, accuracy: 0.5)
        XCTAssertEqual(midOrigin.y - menuSize.height, 86, accuracy: 0.5)

        // Near left edge: clamps to minX + margin
        let leftOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 40, y: 76),
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(leftOrigin.x, 8, accuracy: 0.5)

        // Near right edge: clamps so right edge stays inside screen - margin
        let rightOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 1420, y: 76),
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(rightOrigin.x, 1440 - 8 - 240, accuracy: 0.5)

        // Very tall menu: clamps top edge to visibleFrame.maxY - margin
        let tallOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 720, y: 76),
            menuSize: CGSize(width: 240, height: 860),
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(tallOrigin.y, 900 - 8, accuracy: 0.5)
    }

    @MainActor
    func testMenuPlacementMeasuresVisibleAlternateRowsInsteadOfModelHeight() {
        _ = NSApplication.shared
        func make(_ titles: [String], withAlternates: Bool) -> NSMenu {
            let menu = NSMenu(title: "Fixture")
            menu.autoenablesItems = false
            for (index, title) in titles.enumerated() {
                if index == 1 || index == 2 || index == 4 { menu.addItem(.separator()) }
                menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
                if withAlternates && (index == 2 || index == 3) {
                    let alternate = NSMenuItem(title: index == 2 ? "Hide Others" : "Force Quit",
                                               action: nil, keyEquivalent: "")
                    alternate.isAlternate = true
                    alternate.keyEquivalentModifierMask = .option
                    menu.addItem(alternate)
                }
            }
            menu.update()
            return menu
        }
        let ordinary = ["Open", "Options", "Hide", "Quit", "Restore Dock"]
        let withOption = ["Open", "Options", "Hide Others", "Force Quit", "Restore Dock"]
        let menu = make(ordinary, withAlternates: true)
        let visible = SpatialDockContextMenuPosition.visibleMenuSize(menu, modifiers: [])
        XCTAssertEqual(visible.height, make(ordinary, withAlternates: false).size.height, accuracy: 0.5)
        XCTAssertEqual(visible.width, make(ordinary, withAlternates: false).size.width, accuracy: 0.5)
        let option = SpatialDockContextMenuPosition.visibleMenuSize(menu, modifiers: .option)
        XCTAssertEqual(option.height, visible.height, accuracy: 0.5)
        XCTAssertEqual(option.width, make(withOption, withAlternates: false).size.width, accuracy: 0.5)
        XCTAssertEqual(menu.items.filter(\.isAlternate).count, 2, "Measuring should not remove real alternate actions")
        let anchor = CGPoint(x: 400, y: 100)
        let top = SpatialDockContextMenuPosition.popUpTopLeftInScreen(anchorInScreen: anchor, menuSize: visible,
                                                                      visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        XCTAssertEqual(top.y - visible.height - anchor.y, SpatialDockContextMenuPosition.defaultGap, accuracy: 0.5)
    }

    func testRecentDocumentsArchiveParsingPreservesOrderDedupesAndRejectsCorruptData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpatialDockRecentTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileA = root.appendingPathComponent("Alpha.txt")
        let fileB = root.appendingPathComponent("Beta.md")
        try Data("a".utf8).write(to: fileA)
        try Data("b".utf8).write(to: fileB)

        let bookmarkA = try fileA.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let bookmarkB = try fileB.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)

        let rootObj: [String: Any] = [
            "items": [
                ["Bookmark": bookmarkA, "Name": "Alpha.txt"],
                ["Bookmark": bookmarkA, "Name": "Alpha-dup.txt"],
                ["Bookmark": bookmarkB, "Name": "Beta.md"]
            ]
        ]
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.encode(rootObj, forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()

        let parsed = SpatialDockRecentDocuments.parseArchiveData(archiver.encodedData, limit: 8)
        XCTAssertEqual(parsed.map(\.lastPathComponent), ["Alpha.txt", "Beta.md"])

        let limited = SpatialDockRecentDocuments.parseArchiveData(archiver.encodedData, limit: 1)
        XCTAssertEqual(limited.map(\.lastPathComponent), ["Alpha.txt"])

        XCTAssertTrue(SpatialDockRecentDocuments.parseArchiveData(Data("not a plist".utf8)).isEmpty)
    }

    func testModernRecentDocumentsTakePrecedenceAndClearedHistoryStaysCleared() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("old.txt")
        let new = root.appendingPathComponent("current-project", isDirectory: true)
        try Data().write(to: old)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: false)
        func archive(_ urls: [URL], format: String) throws {
            let items = try urls.map { ["Bookmark": try $0.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)] }
            let data = try NSKeyedArchiver.archivedData(withRootObject: ["items": items], requiringSecureCoding: true)
            try data.write(to: root.appendingPathComponent("com.fixture.editor." + format))
        }
        try archive([old], format: "sfl3")
        XCTAssertEqual(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).map(\.lastPathComponent), ["old.txt"])
        try archive([new], format: "sfl4")
        XCTAssertTrue(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 0, baseDirectory: root).isEmpty)
        XCTAssertEqual(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).map(\.lastPathComponent), ["current-project"])
        try archive([], format: "sfl4")
        XCTAssertTrue(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).isEmpty)
        try Data("corrupt".utf8).write(to: root.appendingPathComponent("com.fixture.editor.sfl4"))
        XCTAssertTrue(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).isEmpty)
    }

    func testReadOnlyCurrentVSCodeRecentDocumentFormat() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_RECENTS_LIVE"] == "1" else {
            throw XCTSkip("Opt-in read-only current system VS Code recent list")
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments")
        let archive = root.appendingPathComponent("com.microsoft.vscode.sfl4")
        guard FileManager.default.fileExists(atPath: archive.path) else { throw XCTSkip("No VS Code .sfl4 on this system") }
        guard SpatialDockRecentDocuments.defaultLimit > 0 else { throw XCTSkip("Recent items disabled by system settings") }
        let start = ProcessInfo.processInfo.systemUptime
        let result = SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.microsoft.VSCode", baseDirectory: root)
        XCTAssertFalse(result.isEmpty, "Current .sfl4 recents should be recognized")
        XCTAssertLessThanOrEqual(result.count, SpatialDockRecentDocuments.defaultLimit)
        print(String(format: "Native current-format VS Code recent documents: %d entries, %.2fms (names omitted)", result.count, (ProcessInfo.processInfo.systemUptime - start)*1000))
    }

    func testAutomaticNewWindowOnlyAcceptsExplicitStandardEnabledPressAction() {
        func eligible(_ title: String, role: String? = "AXMenuItem", enabled: Bool? = true,
                      actions: [String] = ["AXPress"]) -> Bool {
            SpatialDockQuickActions.isEligibleNewWindowAction(title: title, role: role,
                                                             enabled: enabled, actionNames: actions)
        }
        for title in ["New Window", " New Finder Window ", "NEW BROWSER WINDOW", "New Terminal Window", "新建窗口", "新建访达窗口", "新建终端窗口"] {
            XCTAssertTrue(eligible(title), title)
        }
        for title in ["New Window…", "New Window...", "New Tab", "New Private Window", "New Incognito Window", "New Document", "New Note", "Close Window", "新建文稿", "新建标签页", "新建无痕窗口", "新建窗口选项", ""] {
            XCTAssertFalse(eligible(title), title)
        }
        XCTAssertFalse(eligible("New Window", enabled: false))
        XCTAssertFalse(eligible("New Window", enabled: nil))
        XCTAssertFalse(eligible("New Window", role: nil))
        XCTAssertFalse(eligible("New Window", role: "AXButton"))
        XCTAssertFalse(eligible("New Window", actions: []))
        XCTAssertFalse(eligible("New Window", actions: ["AXShowMenu"]))
        XCTAssertTrue(eligible("New Window", actions: ["AXShowMenu", "AXPress"]))
    }

    func testQuickActionTitleClassificationAndSelfDiscovery() {
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建窗口"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Window"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建无痕式窗口"), 1)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Private Window"), 1)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建标签页"), 2)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Tab"), 2)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建文稿…"), 3)
        XCTAssertNil(SpatialDockQuickActions.priority(for: "打印…"))
        XCTAssertNil(SpatialDockQuickActions.priority(for: "Close Window"))

        let ownActions = SpatialDockQuickActions.discover(pid: getpid())
        XCTAssertEqual(ownActions.map(\.itemTitle), ["newWindow", "newTab"])
    }
}

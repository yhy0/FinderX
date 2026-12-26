import AppKit
import XCTest
@testable import FinderX

final class SpatialDockContextMenuTests: XCTestCase {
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

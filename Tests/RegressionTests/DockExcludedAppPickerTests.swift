import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import FinderX

@MainActor
final class DockExcludedAppPickerTests: XCTestCase {
    private func allViews(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap { allViews($0) }
    }

    private func addButton(_ view: SystemEnhancementsSettingsView) throws -> NSButton {
        try XCTUnwrap(allViews(view.dock).compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("addDockExcludedAppClicked")
        })
    }

    private func makeApp() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = root.appendingPathComponent("PickerFixture.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "test.finderx.pickerfixture",
            "CFBundleDisplayName": "Picker Fixture Display",
            "CFBundlePackageType": "APPL"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return app
    }

    func testPickerAddsSelectedAppOnceAndCancelAddsNothing() throws {
        _ = NSApplication.shared
        let original = AppSettings.shared.dockClickExcludedApps
        defer { AppSettings.shared.dockClickExcludedApps = original }
        AppSettings.shared.dockClickExcludedApps = []

        let suite = "FinderX.DockExcludedAppPicker." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let view = SystemEnhancementsSettingsView(activityStore: SpatialDockActivityStore(defaults: defaults))
        let button = try addButton(view)
        let app = try makeApp()

        var opens = 0
        var pending: (@MainActor (NSApplication.ModalResponse, URL?) -> Void)?
        view.dockExcludedAppPanelPresenter = { panel, host, finish in
            opens += 1
            XCTAssertNil(host)
            XCTAssertEqual(panel.directoryURL?.path, "/Applications")
            XCTAssertEqual(panel.allowedContentTypes, [.application])
            XCTAssertTrue(panel.canChooseFiles)
            XCTAssertFalse(panel.canChooseDirectories)
            XCTAssertFalse(panel.allowsMultipleSelection)
            pending = finish
        }
        func click() { _ = button.sendAction(button.action, to: button.target) }
        func showsApp() -> Bool {
            allViews(view.dock).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Picker Fixture Display" }
        }

        click()
        click()
        XCTAssertEqual(opens, 1)
        XCTAssertNil(NSApp.modalWindow)
        try XCTUnwrap(pending)(.cancel, app)
        XCTAssertEqual(AppSettings.shared.dockClickExcludedApps, [])
        XCTAssertFalse(showsApp())

        click()
        XCTAssertEqual(opens, 2)
        let first = try XCTUnwrap(pending)
        first(.OK, app)
        let expected = [DockClickExcludedApp(name: "Picker Fixture Display", bundleIdentifier: "test.finderx.pickerfixture", path: app.path)]
        XCTAssertEqual(AppSettings.shared.dockClickExcludedApps, expected)
        XCTAssertTrue(showsApp())

        click()
        XCTAssertEqual(opens, 3)
        try XCTUnwrap(pending)(.OK, app)
        XCTAssertEqual(AppSettings.shared.dockClickExcludedApps, expected)

        click()
        XCTAssertEqual(opens, 4)
        try XCTUnwrap(pending)(.abort, nil)
        XCTAssertEqual(AppSettings.shared.dockClickExcludedApps, expected)
    }
}

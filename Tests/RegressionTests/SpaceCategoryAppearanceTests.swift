import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SpaceCategoryAppearanceTests: XCTestCase {
    @MainActor
    func testFrostedCompatibilityTrackLayoutSelectionAndDynamicItems() throws {
        _ = NSApplication.shared
        let bar = SpaceCategoryPillBar(titles: ["Overview", "Large Files", "旧下载"], forcedFallbackMaterial: .frostedGlass)
        bar.updateItems([("Overview", "chart.pie"), ("Large Files", "doc"), ("旧下载", nil)])
        let dimensions = bar.intrinsicContentSize
        XCTAssertGreaterThan(dimensions.width, 150)
        XCTAssertEqual(dimensions.height, 26)
        bar.frame = NSRect(origin: .zero, size: dimensions)
        bar.layoutSubtreeIfNeeded()
        let views = descendants(of: bar)
        let glass = try XCTUnwrap(views.compactMap { $0 as? GlassSurfaceView }.first)
        XCTAssertEqual(glass.resolvedMaterial, .frostedGlass)
        XCTAssertTrue(views.contains { $0 is NSVisualEffectView })
        XCTAssertFalse(views.contains { $0 is NSSegmentedControl })
        let buttons = views.compactMap { $0 as? NSButton }.sorted { $0.tag < $1.tag }
        XCTAssertEqual(buttons.count, 3)
        XCTAssertTrue(buttons.allSatisfy { $0.contentTintColor == .labelColor })
        XCTAssertTrue(buttons.allSatisfy { $0.frame.width >= 40 && $0.frame.height > 0 })
        let indicator = try XCTUnwrap(views.compactMap { $0 as? GlassSelectionCapsuleView }.first)
        XCTAssertEqual(indicator.frame, buttons[0].frame)

        var callbacks: [Int] = []
        bar.onSelect = { callbacks.append($0) }
        bar.select(index: 1, animated: false)
        XCTAssertEqual(indicator.frame, buttons[1].frame)
        XCTAssertTrue(callbacks.isEmpty)
        buttons[2].performClick(nil)
        XCTAssertEqual(bar.selectedIndex, 2)
        XCTAssertEqual(indicator.frame, buttons[2].frame)
        XCTAssertEqual(callbacks, [2])
        buttons[2].performClick(nil)
        XCTAssertEqual(callbacks, [2])

        bar.updateTitles(["Only"])
        bar.frame.size = bar.intrinsicContentSize
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.selectedIndex, 0)
        XCTAssertEqual(descendants(of: bar).compactMap { $0 as? NSButton }.count, 1)
        bar.updateTitles([])
        XCTAssertTrue(indicator.isHidden)
        bar.select(index: 99, animated: false)
        XCTAssertEqual(bar.selectedIndex, 0)
        bar.updateTitles(["Recovered"])
        XCTAssertFalse(indicator.isHidden)
        XCTAssertEqual(callbacks, [2])
    }

    @MainActor
    func testExplicitSolidDoesNotInstallGlassEffect() throws {
        _ = NSApplication.shared
        let bar = SpaceCategoryPillBar(titles: ["One", "Two"], forcedFallbackMaterial: .solid)
        let views = descendants(of: bar)
        XCTAssertEqual(views.compactMap { $0 as? GlassSurfaceView }.first?.resolvedMaterial, .solid)
        XCTAssertFalse(views.contains { $0 is NSVisualEffectView })
        XCTAssertFalse(views.contains { $0 is NSSegmentedControl })
    }

    @MainActor
    func testOptInCategoryAppearanceFixture() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_CATEGORY_GLASS_QA"] == "1",
              CGPreflightScreenCaptureAccess() else { throw XCTSkip("Opt-in native window fixture") }
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(x: 250, y: 220, width: 760, height: 220),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        panel.title = "FinderX Category Material Fixture"
        let root = try XCTUnwrap(panel.contentView)
        let titles = ["全部", "大文件", "旧下载", "重复文件", "安装包"]
        for (index, material) in [AppBackgroundMaterial.frostedGlass, .solid].enumerated() {
            let bar = SpaceCategoryPillBar(titles: titles, forcedFallbackMaterial: material)
            root.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
                bar.topAnchor.constraint(equalTo: root.topAnchor, constant: CGFloat(45 + index * 70))
            ])
            bar.select(index: 1, animated: false)
        }
        for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            panel.appearance = NSAppearance(named: appearance)
            panel.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-l", String(panel.windowNumber), "/tmp/finderx-category-\(name).png"]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
        }
    }

    @MainActor
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }
}

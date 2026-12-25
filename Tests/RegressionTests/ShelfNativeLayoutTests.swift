import AppKit
import XCTest
@testable import FinderX

final class ShelfNativeLayoutTests: XCTestCase {
    @MainActor
    func testActualCompactDropTargetBoundsAndStateInBothAppearances() throws {
        _ = NSApplication.shared
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 236, height: 108),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.appearance = NSAppearance(named: appearance)
            let glass = GlassSurfaceView(role: .floatingPanel, cornerRadius: 16)
            panel.contentView = glass
            let target = ShelfCompactDropTargetView()
            target.translatesAutoresizingMaskIntoConstraints = false
            let content = glass.contentContainer
            content.addSubview(target)
            NSLayoutConstraint.activate([
                target.topAnchor.constraint(equalTo: content.topAnchor),
                target.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                target.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                target.trailingAnchor.constraint(equalTo: content.trailingAnchor)
            ])
            for targeted in [false, true] {
                target.setTargeted(targeted)
                glass.layoutSubtreeIfNeeded()
                XCTAssertEqual(target.bounds.size.width, 236, accuracy: 1)
                XCTAssertEqual(target.bounds.size.height, 108, accuracy: 1)
                let iconRect = target.icon.convert(target.icon.bounds, to: target)
                let textRect = target.title.convert(target.title.bounds, to: target)
                XCTAssertTrue(target.bounds.contains(iconRect))
                XCTAssertTrue(target.bounds.contains(textRect))
                XCTAssertFalse(iconRect.intersects(textRect))
                XCTAssertEqual(target.title.stringValue, targeted ? L("松手暂存", "Drop to Shelf") : L("拖到这里暂存", "Drag Files Here"))
                if let captureDir = ProcessInfo.processInfo.environment["FINDERX_SHELF_CAPTURE_DIR"],
                   let rep = glass.bitmapImageRepForCachingDisplay(in: glass.bounds) {
                    glass.cacheDisplay(in: glass.bounds, to: rep)
                    let dir = URL(fileURLWithPath: captureDir, isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let name = "\(appearance.rawValue)-\(targeted ? "targeted" : "ready").png"
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try png.write(to: dir.appendingPathComponent(name))
                    }
                }
            }
            panel.orderOut(nil)
        }
    }

    @MainActor
    func testShelfRowActionsStayStableAndPreservePinnedIndicator() {
        let cell = ShelfItemCellView(frame: NSRect(x: 0, y: 0, width: 300, height: 48))
        cell.nameLabel.stringValue = "Long synthetic screenshot filename for layout verification.png"
        cell.metaLabel.stringValue = "Fixture · 128 KB"
        cell.setPresentation(pinned: false, selected: false)
        cell.layoutSubtreeIfNeeded()
        let inactive = cell.nameLabel.convert(cell.nameLabel.bounds, to: cell)
        XCTAssertTrue(cell.pinButton.isHidden)
        XCTAssertTrue(cell.removeButton.isHidden)
        cell.setSelected(true)
        cell.layoutSubtreeIfNeeded()
        XCTAssertFalse(cell.pinButton.isHidden)
        XCTAssertFalse(cell.removeButton.isHidden)
        let selected = cell.nameLabel.convert(cell.nameLabel.bounds, to: cell)
        XCTAssertEqual(selected.width, inactive.width, accuracy: 1)
        XCTAssertTrue(cell.bounds.contains(cell.pinButton.convert(cell.pinButton.bounds, to: cell)))
        XCTAssertTrue(cell.bounds.contains(cell.removeButton.convert(cell.removeButton.bounds, to: cell)))
        cell.setPresentation(pinned: true, selected: false)
        XCTAssertFalse(cell.pinButton.isHidden)
        XCTAssertTrue(cell.removeButton.isHidden)
    }
}

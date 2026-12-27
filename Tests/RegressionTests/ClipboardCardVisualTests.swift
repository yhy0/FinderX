#if DEBUG
import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class ClipboardCardVisualTests: XCTestCase {
    private let longLine = "靶场镜像坏掉（1题）： synthetic darkunion1 4 SELECT id, status FROM fixture WHERE id = '0123456789abcdef' AND enabled = true; " +
        "https://example.invalid/" + String(repeating: "abcdefghijklmnopqrstuvwxyz0123456789", count: 10)

    private func makeItem(kind: ClipboardContentKind = .text, text: String) -> ClipboardItem {
        let id = UUID().uuidString
        return ClipboardItem(eventID: id, contentID: id, uniqueHash: id, kind: kind,
            pasteboardTypeRaw: NSPasteboard.PasteboardType.string.rawValue,
            storageKind: .inline, inlineText: text, filePath: nil, previewText: text, ocrText: nil,
            byteSize: text.utf8.count, lineCount: 1, sourceAppName: "Synthetic Clipboard",
            sourceBundleID: "invalid.finderx.clipboard.visual", sourceAppPath: "",
            createdAt: Date(), isPinned: false, categoryTag: "")
    }

    @MainActor
    private func assertSelected(_ state: ClipboardCardVisualState, idle: ClipboardCardVisualState? = nil,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(state.cardSize, CGSize(width: 248, height: 236), file: file, line: line)
        XCTAssertTrue(state.actionsVisible, file: file, line: line)
        XCTAssertEqual(state.footerAlpha, 1, accuracy: 0.001, file: file, line: line)
        XCTAssertFalse(state.actionsFrame.intersects(state.footerFrame),
                       "Action pill may never overlay metadata", file: file, line: line)
        XCTAssertFalse(state.actionsFrame.intersects(state.bodyFrame),
                       "Action pill may never obscure the user's text", file: file, line: line)
        XCTAssertGreaterThan(state.bodyFrame.height, 75, file: file, line: line)
        XCTAssertEqual(state.kindColor.alphaComponent, 1, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(state.detailColor.alphaComponent, 1, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(state.shortcutColor.alphaComponent, 1, accuracy: 0.001, file: file, line: line)
        if let idle {
            XCTAssertEqual(state.footerFrame, idle.footerFrame, "Selection must not move footer", file: file, line: line)
            XCTAssertLessThan(state.bodyFrame.height, idle.bodyFrame.height, file: file, line: line)
        }
    }

    @MainActor
    func testNativeCardWrapsLongOneLineAndKeepsFooterWhileSelectedAndReused() {
        _ = NSApplication.shared
        let original = makeItem(text: longLine)
        let fixture = ClipboardDrawerController.makeCardVisualFixture(item: original)
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            fixture.view.appearance = NSAppearance(named: name)
            fixture.setSelected(false)
            let idle = fixture.state
            XCTAssertFalse(idle.actionsVisible)
            XCTAssertEqual(idle.footerAlpha, 1)
            XCTAssertTrue(idle.wraps)
            XCTAssertTrue(idle.truncatesLastVisibleLine)
            XCTAssertEqual(idle.text, longLine)
            XCTAssertGreaterThan(idle.textCellSize.height, 65, "Native layout must form several actual lines")
            fixture.setSelected(true)
            let selected = fixture.state
            assertSelected(selected, idle: idle)
            XCTAssertTrue(selected.wraps)
            XCTAssertTrue(selected.truncatesLastVisibleLine)
            XCTAssertGreaterThan(selected.textCellSize.height, 65)
            XCTAssertEqual(selected.text, original.previewText)
            XCTAssertEqual(selected.detail, original.footerSummary())
            // Reuse a selected item for another content kind; its view must
            // keep controls and metadata independent without carrying text.
            fixture.configure(makeItem(kind: .color, text: "#5A8EF7"))
            fixture.setSelected(true)
            let color = fixture.state
            assertSelected(color)
            XCTAssertFalse(color.textVisible)
            XCTAssertTrue(color.visibleBodyFrames.allSatisfy {
                // NSTextField's alignment rect excludes 2pt horizontal
                // cell insets on each side. Vertically it must fit exactly.
                color.bodyFrame.insetBy(dx: -3, dy: -1).contains($0)
            }, "Color swatch and code must fit above the separate control row: body=\(color.bodyFrame) visible=\(color.visibleBodyFrames)")
            fixture.configure(original)
            fixture.setSelected(false)
            let recovered = fixture.state
            XCTAssertFalse(recovered.actionsVisible)
            XCTAssertEqual(recovered.footerAlpha, 1)
            XCTAssertEqual(recovered.bodyFrame, idle.bodyFrame)
            XCTAssertEqual(recovered.text, longLine)
        }
    }

    @MainActor
    func testActualClipboardDrawerSelectionAndWindowPixelsInBothAppearances() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_CLIPBOARD_VISUAL_QA"] == "1" else {
            throw XCTSkip("Opt-in actual nonactivating clipboard drawer screenshot")
        }
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderXClipboardExpandedFixture-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = ClipboardDatabase(storageDirectory: directory)
        for index in 0..<3 {
            let text = index == 2 ? longLine : "SELECT id, status, created_at FROM synthetic_items WHERE category = 'fixture-\(index)' AND " + String(repeating: "status = 'ready' OR ", count: 9)
            let payload = ClipboardDatabase.CapturePayload(uniqueHash: "visual-\(index)", kind: .text,
                pasteboardTypeRaw: NSPasteboard.PasteboardType.string.rawValue, rawData: Data(text.utf8),
                inlineText: text, previewText: text, lineCount: 1, sourceAppName: "Synthetic Source \(index)",
                sourceBundleID: "invalid.finderx.fixture.visual", sourceAppPath: "", fileExtension: "txt")
            XCTAssertNotNil(db.insertCapture(payload))
        }
        let drawer = ClipboardDrawerController.makePerformanceFixture(database: db)
        defer { drawer.performanceDispose() }
        func wait(_ seconds: TimeInterval = 0.3) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        drawer.show()
        let deadline = Date().addingTimeInterval(6)
        while (drawer.performanceState.loading || drawer.performanceState.loaded != 3 ||
                drawer.performanceState.transitionActive) && Date() < deadline { wait(0.03) }
        XCTAssertEqual(drawer.performanceState.loaded, 3)
        XCTAssertEqual(drawer.performanceState.selectedIndex, 0)
        let window = try XCTUnwrap(drawer.performanceHostView?.window)
        window.sharingType = .readOnly // Only this disposable fixture.
        XCTAssertTrue(window.ignoresMouseEvents)
        let backdrop = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.level = window.level
        backdrop.ignoresMouseEvents = true
        backdrop.hidesOnDeactivate = false
        backdrop.isOpaque = true
        backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        backdrop.contentView = NSView(frame: CGRect(origin: .zero, size: window.frame.size))
        backdrop.contentView?.wantsLayer = true
        defer { backdrop.orderOut(nil); backdrop.close() }

        func actualCapture(_ fileName: String, card: ClipboardCardVisualState) throws -> NSBitmapImageRep? {
            guard CGPreflightScreenCaptureAccess(),
                  let path = ProcessInfo.processInfo.environment["FINDERX_CLIPBOARD_VISUAL_CAPTURE_DIR"] else {
                return nil
            }
            let output = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let raw = directory.appendingPathComponent(UUID().uuidString + ".png")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", raw.path]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: raw)))
            let image = try XCTUnwrap(bitmap.cgImage)
            // Crop only the synthetic production card; no other user windows.
            let cardInWindow = card.view.convert(card.view.bounds, to: nil)
            let sx = CGFloat(image.width) / window.frame.width
            let sy = CGFloat(image.height) / window.frame.height
            let crop = CGRect(x: cardInWindow.minX * sx, y: (window.frame.height - cardInWindow.maxY) * sy,
                              width: cardInWindow.width * sx, height: cardInWindow.height * sy).integral
            let cropped = try XCTUnwrap(image.cropping(to: crop))
            let result = NSBitmapImageRep(cgImage: cropped)
            try XCTUnwrap(result.representation(using: .png, properties: [:]))
                .write(to: output.appendingPathComponent(fileName + ".png"))
            return result
        }

        for (appearance, dark) in [(NSAppearance.Name.darkAqua, true), (.aqua, false)] {
            backdrop.backgroundColor = dark
                ? NSColor(srgbRed: 0.24, green: 0.30, blue: 0.43, alpha: 1)
                : NSColor(srgbRed: 0.86, green: 0.90, blue: 0.96, alpha: 1)
            backdrop.contentView?.layer?.backgroundColor = backdrop.backgroundColor.cgColor
            backdrop.order(.below, relativeTo: window.windowNumber)
            window.appearance = NSAppearance(named: appearance)
            wait(0.45)
            let selected = try XCTUnwrap(drawer.visualFixtureCard(at: 0))
            assertSelected(selected)
            XCTAssertTrue(selected.wraps)
            XCTAssertTrue(selected.truncatesLastVisibleLine)
            XCTAssertGreaterThan(selected.textCellSize.height, 65)
            if let image = try actualCapture(dark ? "selected-dark" : "selected-light", card: selected) {
                func assertReadability(_ frame: CGRect, label: String) {
                    let sx = CGFloat(image.pixelsWide) / selected.cardSize.width
                    let sy = CGFloat(image.pixelsHigh) / selected.cardSize.height
                    let area = CGRect(x: frame.minX * sx, y: (selected.cardSize.height - frame.maxY) * sy,
                                      width: frame.width * sx, height: frame.height * sy).integral
                    var luminances: [CGFloat] = []
                    for y in max(0, Int(area.minY))..<min(image.pixelsHigh, Int(area.maxY)) {
                        for x in max(0, Int(area.minX))..<min(image.pixelsWide, Int(area.maxX)) {
                            guard let pixel = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                                  pixel.alphaComponent > 0.98 else { continue }
                            luminances.append(LiquidGlassTokens.DockActivitySurface.luminance(pixel))
                        }
                    }
                    luminances.sort()
                    XCTAssertGreaterThan(luminances.count, 50, "Rendered footer pixel sample must exist")
                    guard luminances.count > 50 else { return }
                    let background = luminances[luminances.count / 2]
                    let foreground = luminances[Int(CGFloat(luminances.count - 1) * (dark ? 0.97 : 0.03))]
                    let ratio = (max(background, foreground) + 0.05) / (min(background, foreground) + 0.05)
                    print("CLIPBOARD_CARD_QA \(dark ? "dark" : "light") \(label) actual pixels contrast \(ratio)")
                    // Pixel percentile includes antialiasing: the semantic
                    // ink itself is opaque; sample the actual rendered glyphs.
                    XCTAssertGreaterThanOrEqual(ratio, 4.5)
                }
                assertReadability(selected.kindFrame, label: "kind")
                assertReadability(selected.detailFrame, label: "metadata")
            }
            drawer.performanceKey(124)
            wait()
            XCTAssertEqual(drawer.performanceState.selectedIndex, 1)
            let former = try XCTUnwrap(drawer.visualFixtureCard(at: 0))
            XCTAssertFalse(former.actionsVisible)
            XCTAssertEqual(former.footerFrame, selected.footerFrame)
            XCTAssertEqual(former.footerAlpha, 1)
            _ = try actualCapture(dark ? "unselected-dark" : "unselected-light", card: former)
            drawer.performanceKey(123)
            wait()
            XCTAssertEqual(drawer.performanceState.selectedIndex, 0)
        }
    }
}
#endif

import AppKit
import XCTest
@testable import FinderX

final class ShelfCountdownPaletteTests: XCTestCase {
    @MainActor
    func testShelfProviderAndNativeCountdownPaletteStayInSync() throws {
        _ = NSApplication.shared
        let center = NotificationCenter()
        var countdown: FileShelfCountdownState? = .running(61)
        var itemCount = 1
        let provider = SpatialDockTransferShelfProvider(center: center, readTransfer: { nil },
            readShelfCount: { itemCount }, readShelfCountdown: { countdown })
        var snapshot: SpatialDockActivitySnapshot?
        provider.onChange = { snapshot = $0.first(where: { $0.kind == .shelf }) }
        provider.start()
        defer { provider.stop() }
        let pill = SpatialDockActivityPill(frame: .zero)
        defer { pill.releaseResources() }
        let header = ShelfCountdownPillButton(frame: CGRect(x: 0, y: 0, width: 92, height: 20))
        let detail = try XCTUnwrap(pill.subviews.compactMap { $0 as? NSTextField }.last)
        let primary = try XCTUnwrap(pill.subviews.compactMap { $0 as? NSTextField }.first)
        let samples: [(FileShelfCountdownState, FileShelfCountdownTone, ShelfCountdownPillButton.VisualState)] = [
            (.running(61), .accent, .counting(urgent: false)),
            (.running(60), .warning, .counting(urgent: true)),
            (.paused(60), .warning, .paused),
            (.paused(nil), .warning, .paused),
            (.running(300), .accent, .counting(urgent: false)),
            (.pinned, .neutral, .never),
            (.keeping, .neutral, .never),
            (.running(0), .warning, .counting(urgent: true))
        ]
        for appearanceName: NSAppearance.Name in [.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: appearanceName))
            pill.appearance = appearance
            header.appearance = appearance
            for (state, expectedTone, headerState) in samples {
                countdown = state
                center.post(name: .fileShelfCountdownDidTick, object: nil)
                let rendered = try XCTUnwrap(snapshot)
                XCTAssertEqual(rendered.shelfCountdownTone, expectedTone)
                XCTAssertFalse(rendered.urgency, "Countdown color must not reorder activities")
                XCTAssertEqual(state.tone, expectedTone)
                header.visualState = headerState
                header.title = try XCTUnwrap(rendered.compactDetail)
                let headerColor = try resolved(header.contentTintColor, in: appearance)
                let expectedHeader = try resolved(ShelfCountdownPalette.headerInk(for: expectedTone, in: appearance), in: appearance)
                assertColor(headerColor, expectedHeader)
                if expectedTone != .neutral {
                    let dark = appearanceName == .darkAqua
                    let surface = try resolved(NSColor(calibratedWhite: dark ? 0.15 : 0.93, alpha: 1), in: appearance)
                    let fill = try resolved(header.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)), in: appearance)
                    let alpha = fill.alphaComponent
                    let background = NSColor(srgbRed: fill.redComponent*alpha+surface.redComponent*(1-alpha),
                        green: fill.greenComponent*alpha+surface.greenComponent*(1-alpha),
                        blue: fill.blueComponent*alpha+surface.blueComponent*(1-alpha), alpha: 1)
                    let collapsedInk = try resolved(ShelfCountdownPalette.collapsedInk(for: expectedTone), in: appearance)
                    let headerRatio = contrast(headerColor, background)
                    let collapsedRatio = contrast(collapsedInk, surface)
                    print("SHELF_HEADER_QA \(appearanceName.rawValue) \(state) header=\(String(format:"%.2f",headerRatio)) collapsed=\(String(format:"%.2f",collapsedRatio))")
                    XCTAssertGreaterThanOrEqual(headerRatio, 4.5)
                    XCTAssertGreaterThanOrEqual(collapsedRatio, 4.5)
                    if expectedTone == .warning {
                        XCTAssertGreaterThan(headerColor.redComponent, headerColor.blueComponent)
                        XCTAssertGreaterThan(collapsedInk.redComponent, collapsedInk.blueComponent)
                    }
                }
                for expanded in [false, true] {
                    let width: CGFloat = expanded ? 196 : 108
                    pill.place(baseCenter: width/2, center: width/2, width: width, immediate: true)
                    pill.apply(rendered, expanded: expanded)
                    let actual = try resolved(detail.textColor, in: appearance)
                    XCTAssertEqual(pill.frame.size, CGSize(width: width, height: 44))
                    XCTAssertGreaterThan(try resolved(primary.textColor, in: appearance).redComponent, 0.95)
                    if expectedTone == .neutral {
                        assertColor(actual.withAlphaComponent(1), NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                    } else {
                        let shell = try resolved(pill.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)), in: appearance)
                        var expectedDockTint: NSColor?
                        appearance.performAsCurrentDrawingAppearance {
                            expectedDockTint = ShelfCountdownPalette.dockTint(for: expectedTone, over: shell)
                        }
                        let expected = try XCTUnwrap(expectedDockTint)
                        assertColor(actual, try resolved(expected, in: appearance))
                        let alpha = shell.alphaComponent
                        let brightestBackdrop = NSColor(srgbRed: shell.redComponent * alpha + 1-alpha,
                            green: shell.greenComponent * alpha + 1-alpha,
                            blue: shell.blueComponent * alpha + 1-alpha, alpha: 1)
                        let ratio = (luminance(actual)+0.05)/(luminance(brightestBackdrop)+0.05)
                        XCTAssertGreaterThanOrEqual(ratio, 4.49, "Small countdown ink under \(appearanceName.rawValue)")
                        XCTAssertEqual(actual.alphaComponent, 1, accuracy: 0.001)
                        if expectedTone == .warning { XCTAssertGreaterThan(actual.redComponent, actual.blueComponent) }
                    }
                }
            }
        }
        countdown = nil
        center.post(name: .fileShelfCountdownDidTick, object: nil)
        XCTAssertNil(snapshot?.shelfCountdownTone, "Unavailable countdown is never presented as an active deadline")
        itemCount = 0
        center.post(name: .fileShelfDidChange, object: nil)
        XCTAssertNil(snapshot)
        print("SHELF_COUNTDOWN_QA real provider ticks, native Shelf/Dock views, Aqua/Dark Aqua, compact/expanded, contrast >= 4.5")
    }

    /// Optional component visual reference rendered offscreen. It does not
    /// open the user's actual shelf, order a window onscreen or touch files.
    @MainActor
    func testOffscreenNativeShelfAndDockCountdownAppearance() throws {
        guard let output = ProcessInfo.processInfo.environment["FINDERX_SHELF_COLOR_CAPTURE_DIR"] else {
            throw XCTSkip("Opt-in offscreen native component capture")
        }
        _ = NSApplication.shared
        let destination = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let states: [(FileShelfCountdownState,ShelfCountdownPillButton.VisualState,String)] = [
            (.running(71), .counting(urgent: false), "01:11"),
            (.running(60), .counting(urgent: true), "01:00"),
            (.paused(60), .paused, "01:00"),
            (.pinned, .never, "Pinned"),
            (.keeping, .never, "Keep")
        ]
        let appearances: [(NSAppearance.Name, String)] = [(.aqua, "light"), (.darkAqua, "dark")]
        for (appearanceName, name) in appearances {
            let size = CGSize(width: 610, height: 150)
            let root = NSView(frame: CGRect(origin: .zero, size: size))
            root.appearance = NSAppearance(named: appearanceName)
            root.wantsLayer = true
            root.layer?.backgroundColor = NSColor(calibratedWhite: name == "light" ? 0.93 : 0.15, alpha: 1).cgColor
            let window = NSWindow(contentRect: root.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = root
            defer { window.close() }
            var pills: [SpatialDockActivityPill] = []
            defer { pills.forEach { $0.releaseResources() } }
            for (index, row) in states.enumerated() {
                let x = CGFloat(index) * 120 + 7
                let header = ShelfCountdownPillButton(frame: CGRect(x: x+10, y: 87, width: 88, height: 20))
                root.addSubview(header)
                NSLayoutConstraint.activate([
                    header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: x+10),
                    header.topAnchor.constraint(equalTo: root.topAnchor, constant: 11),
                    header.widthAnchor.constraint(equalToConstant: 88)
                ])
                header.visualState = row.1
                header.title = row.2
                let symbol: String
                switch row.0 {
                case .running: symbol = "timer"
                case .paused: symbol = "pause.fill"
                case .pinned: symbol = "pin.fill"
                case .keeping: symbol = "infinity"
                }
                header.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:10,weight:.semibold))
                let collapsed = NSTextField(labelWithString: "1 · \(row.2)")
                collapsed.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
                collapsed.alignment = .center
                collapsed.textColor = ShelfCountdownPalette.collapsedInk(for: row.0.tone)
                collapsed.frame = CGRect(x:x,y:77,width:108,height:17)
                root.addSubview(collapsed)
                let provider = SpatialDockTransferShelfProvider(center: NotificationCenter(), readTransfer: { nil },
                    readShelfCount: { 1 }, readShelfCountdown: { row.0 })
                var snapshot: SpatialDockActivitySnapshot?
                provider.onChange = { snapshot = $0.first(where: { $0.kind == .shelf }) }
                provider.start()
                let state = try XCTUnwrap(snapshot)
                provider.stop()
                let pill = SpatialDockActivityPill(frame: .zero)
                root.addSubview(pill); pills.append(pill)
                pill.place(baseCenter: x+54, center: x+54, width: 108, immediate: true)
                pill.apply(state, expanded: false)
            }
            root.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: destination.appendingPathComponent("shelf-countdown-\(name).png"))
        }
    }

    @MainActor
    private func resolved(_ color: NSColor?, in appearance: NSAppearance) throws -> NSColor {
        var result: NSColor?
        appearance.performAsCurrentDrawingAppearance { result = color?.usingColorSpace(.sRGB) }
        return try XCTUnwrap(result)
    }

    private func assertColor(_ actual: NSColor, _ expected: NSColor, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.003, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.003, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.003, file: file, line: line)
        XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: 0.003, file: file, line: line)
    }

    private func luminance(_ color: NSColor) -> CGFloat {
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value/12.92 : pow((value+0.055)/1.055, 2.4)
        }
        return 0.2126*linear(color.redComponent) + 0.7152*linear(color.greenComponent) + 0.0722*linear(color.blueComponent)
    }

    private func contrast(_ ink: NSColor, _ background: NSColor) -> CGFloat {
        let fg = luminance(ink), bg = luminance(background)
        return (max(fg,bg)+0.05)/(min(fg,bg)+0.05)
    }
}

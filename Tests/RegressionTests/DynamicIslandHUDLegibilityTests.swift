import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

/// Verifies the actual HUD color contract, layer geometry and native panel
/// presentation. The optional screen capture uses only an owned synthetic
/// backdrop; no device changes, shared HUD, playback or system input.
final class DynamicIslandHUDLegibilityTests: XCTestCase {
    private func composite(_ ink: NSColor, over background: NSColor) throws -> NSColor {
        let a = try XCTUnwrap(ink.usingColorSpace(.sRGB))
        let b = try XCTUnwrap(background.usingColorSpace(.sRGB))
        return NSColor(srgbRed: a.redComponent * a.alphaComponent + b.redComponent * (1-a.alphaComponent),
                       green: a.greenComponent * a.alphaComponent + b.greenComponent * (1-a.alphaComponent),
                       blue: a.blueComponent * a.alphaComponent + b.blueComponent * (1-a.alphaComponent), alpha: 1)
    }

    private func contrast(_ a: NSColor, _ b: NSColor) throws -> CGFloat {
        let l1 = LiquidGlassTokens.DockActivitySurface.luminance(try composite(a, over: b))
        let l2 = LiquidGlassTokens.DockActivitySurface.luminance(b)
        return (max(l1, l2)+0.05)/(min(l1,l2)+0.05)
    }

    @MainActor
    func testHUDPaletteReadabilityAgainstOppositeAndMixedBackdrops() throws {
        for dark in [false, true] {
            let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
            for solid in [false, true] {
                let palette = DynamicIslandHUDPalette(dark: dark, solid: solid)
                for backdrop: NSColor in [.white, .black, .systemBlue, .systemYellow] {
                    let background = try composite(LiquidGlassTokens.DockActivitySurface(dark: dark, solid: solid).shell, over: backdrop)
                    let filled = palette.meterSegment(fraction: 1, muted: false)
                    let empty = palette.meterSegment(fraction: 0, muted: false)
                    let renderedEmpty = try composite(empty, over: background)
                    XCTAssertGreaterThanOrEqual(try contrast(palette.ink, background), 4.5)
                    if solid {
                        XCTAssertGreaterThanOrEqual(try contrast(filled, renderedEmpty), 3.0)
                    } else {
                        // Normal hardware HUD ink is white over the actual
                        // clear lens, not the activity inset's tinted shell.
                        // Bright-scene legibility is tested by capture below.
                        let white = try XCTUnwrap(filled.usingColorSpace(.sRGB))
                        XCTAssertGreaterThan(white.redComponent, 0.97)
                        XCTAssertGreaterThan(white.greenComponent, 0.97)
                        XCTAssertGreaterThan(white.blueComponent, 0.97)
                        XCTAssertEqual(empty.alphaComponent, 0.27, accuracy: 0.01)
                        XCTAssertEqual(palette.systemMeterEdge, .black)
                    }
                    var warning = NSColor.systemRed
                    appearance.performAsCurrentDrawingAppearance { warning = palette.accent(.systemRed) }
                    XCTAssertGreaterThanOrEqual(try contrast(warning, background), 3.4)
                    XCTAssertEqual(palette.meterSegment(fraction: 1, muted: true), empty)
                }

            }
        }
    }

    #if DEBUG
    @MainActor
    func testActualMeterSegmentGeometryLevelAndAppearanceRecovery() throws {
        _ = NSApplication.shared
        let bar = SegmentedLiquidMeterView(segmentCount: 16)
        bar.frame = CGRect(x: 0, y: 0, width: 202, height: 5)
        bar.appearance = NSAppearance(named: .aqua)
        bar.update(level: 0.5, isMuted: false, animated: false)
        bar.layout()
        let light = bar.testSegmentColors
        XCTAssertEqual(light.count, 16)
        XCTAssertEqual(light.prefix(8).filter { $0.alphaComponent > 0.98 }.count, 8)
        XCTAssertEqual(light.suffix(8).filter { $0.alphaComponent < 0.5 }.count, 8)
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let lightRed = try XCTUnwrap(light.first?.usingColorSpace(.sRGB)).redComponent
        XCTAssertTrue(solid ? lightRed < 0.2 : lightRed > 0.97)
        let frames = bar.testSegmentFrames
        XCTAssertEqual(frames.count, 16)
        XCTAssertEqual(try XCTUnwrap(frames.first).minX, 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(frames.last).maxX, bar.bounds.maxX, accuracy: 0.01)
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(right.minX-left.maxX, 3, accuracy: 0.01)
        }
        bar.appearance = NSAppearance(named: .darkAqua)
        bar.viewDidChangeEffectiveAppearance()
        let dark = bar.testSegmentColors
        XCTAssertGreaterThan(try XCTUnwrap(dark.first?.usingColorSpace(.sRGB)).redComponent, 0.9)
        XCTAssertEqual(dark.prefix(8).filter { $0.alphaComponent > 0.98 }.count, 8)
        bar.update(level: 1, isMuted: true, animated: false)
        XCTAssertTrue(bar.testSegmentColors.allSatisfy { $0.alphaComponent < 0.5 })
        bar.update(level: 1, isMuted: false, animated: false)
        XCTAssertTrue(bar.testSegmentColors.allSatisfy { $0.alphaComponent > 0.98 })
        XCTAssertEqual(bar.testSegmentFrames, frames)
    }

    @MainActor
    func testNativeHUDGlassOpposingBackdropsAndMeterRecovery() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_HUD_GLASS_QA"] == "1" else {
            throw XCTSkip("Opt-in native, isolated HUD fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let frame = CGRect(x: screen.frame.midX-220, y: screen.frame.midY-90, width: 440, height: 180)
        let under = NSPanel(contentRect: frame, styleMask: [.borderless,.nonactivatingPanel],
                            backing: .buffered, defer: false, screen: screen)
        under.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue-1)
        under.hasShadow = false
        under.ignoresMouseEvents = true
        under.isReleasedWhenClosed = false
        under.hidesOnDeactivate = false
        under.collectionBehavior = [.canJoinAllSpaces,.stationary]
        let backdrop = HUDTestBackdrop(frame: CGRect(origin: .zero, size: frame.size))
        under.contentView = backdrop
        // This optical comparison isolates the exact glass body; the separate notch QA
        // exercises the physical black camera bridge and attached layout.
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture(); under.orderOut(nil); under.close() }
        let captureDir = ProcessInfo.processInfo.environment["FINDERX_HUD_CAPTURE_DIR"]
        if let captureDir {
            try FileManager.default.createDirectory(atPath: captureDir, withIntermediateDirectories: true)
        }
        func wait(_ seconds: TimeInterval = 0.35) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        under.orderFrontRegardless()
        fixture.presentMeterMotionFixture(level: 0.625, symbol: "speaker.wave.2.fill")
        let panel = try XCTUnwrap(fixture.motionFixturePanel)
        let meter = try XCTUnwrap(fixture.motionFixtureMeter)
        let icon = try XCTUnwrap(fixture.motionFixtureMeterIcon)
        if #available(macOS 26, *), NSClassFromString("NSGlassEffectView") != nil {
            let dock = FloatingGlassPillView(cornerRadius: 22, systemDockMaterial: true)
            XCTAssertEqual(fixture.motionFixtureGlassStyle, dock.glassView.nativeGlassStyleForTesting,
                           "HUD and Dock must resolve to identical native optical style")
            XCTAssertEqual(fixture.motionFixtureGlassStyle, NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 0 : 1)
        }
        XCTAssertTrue(fixture.motionFixtureUsesDockGlass, "HUD shares the native Dock material")
        XCTAssertTrue(fixture.motionFixtureForegroundSeparate)
        XCTAssertTrue(panel.ignoresMouseEvents, "System meter remains non-interactive")
        var backdropMedians: [String: CGFloat] = [:]
        for (name, look, bright) in [("light-bright", NSAppearance.Name.aqua, true),
                                    ("dark-bright", .darkAqua, true),
                                    ("light-dark", .aqua, false),
                                    ("dark-dark", .darkAqua, false)] {
            backdrop.bright = bright
            backdrop.needsDisplay = true
            panel.appearance = NSAppearance(named: look)
            panel.setFrameOrigin(CGPoint(x: frame.midX-panel.frame.width/2, y: frame.midY-panel.frame.height/2))
            under.orderFrontRegardless()
            panel.orderFrontRegardless()
            panel.contentView?.layoutSubtreeIfNeeded()
            wait(0.45)
            let dark = look == .darkAqua
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let ink = try XCTUnwrap(icon.contentTintColor)
            panel.effectiveAppearance.performAsCurrentDrawingAppearance {
                let resolved = ink.usingColorSpace(.sRGB)
                XCTAssertNotNil(resolved)
                XCTAssertTrue(solid && !dark ? (resolved?.redComponent ?? 1)<0.2 : (resolved?.redComponent ?? 0)>0.9)
            }
            XCTAssertEqual(meter.testSegmentColors.prefix(10).filter { $0.alphaComponent > 0.98 }.count, 10)
            XCTAssertTrue(frame.contains(panel.frame))
            // Capture only the owned panel rectangle over our controlled
            // background. A screen capture permission is optional; geometry
            // and actual appearance assertions still execute without it.
            if let captureDir, CGPreflightScreenCaptureAccess(), frame.contains(panel.frame),
               screen.frame.origin == .zero {
                let crop = panel.frame.integral
                let region = "\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
                let destination = captureDir + "/hud-" + name + ".png"
                let task = Process(); task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x","-R",region,destination]
                try task.run(); task.waitUntilExit()
                XCTAssertEqual(task.terminationStatus, 0)
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: URL(fileURLWithPath: destination))))
                let meterRect = meter.convert(meter.bounds, to: panel.contentView)
                let screenOffset = CGPoint(x: panel.frame.minX-crop.minX, y: panel.frame.minY-crop.minY)
                let first = try XCTUnwrap(meter.testSegmentFrames.first)
                let sample = CGPoint(x: meterRect.minX+first.midX+screenOffset.x, y: meterRect.midY+screenOffset.y)
                let sx = CGFloat(bitmap.pixelsWide)/crop.width
                let sy = CGFloat(bitmap.pixelsHigh)/crop.height
                func pixel(_ p: CGPoint) throws -> NSColor {
                    // Screen captures are top-down. Keep a central sample
                    // away from segment and capsule antialiasing edges.
                    return try XCTUnwrap(bitmap.colorAt(x: Int(p.x*sx), y: Int((crop.height-p.y)*sy)))
                }
                let actualInk = try pixel(sample)
                let localBackdrop = try pixel(CGPoint(x: sample.x, y: sample.y+8))
                let measured = try contrast(actualInk, localBackdrop)
                // On a clear lens, a light fill can sit on a light scene
                // (or vice versa). The contrasting physical-pixel perimeter
                // is part of the meter glyph itself and must remain visible.
                let edgeYs = [sample.y - first.height/2 + 0.25, sample.y + first.height/2 - 0.25]
                let edgeContrast = try edgeYs.map { try contrast(pixel(CGPoint(x: sample.x, y: $0)), localBackdrop) }.max() ?? 0
                print("HUD_GLASS_QA \(name) filled/background=\(String(format: "%.2f", measured)) edge/background=\(String(format: "%.2f", edgeContrast))")
                XCTAssertGreaterThanOrEqual(max(measured, edgeContrast), 3, "Actual rendered meter fill or keyline must remain legible")
                // Sample two native screenshot bands clear of the meter ink,
                // icon and capsule bevel. The controlled backdrop contains
                // bold black/white text; high local luminance contrast here
                // exposes visible ghost text even when the meter itself is
                // technically readable.
                var backgroundLuminances: [CGFloat] = []
                let w = CGFloat(bitmap.pixelsWide), h = CGFloat(bitmap.pixelsHigh)
                let upper = Array(Int(h * 0.20)..<Int(h * 0.37))
                let lower = Array(Int(h * 0.63)..<Int(h * 0.80))
                for y in upper + lower {
                    for x in Int(w * 0.21)..<Int(w * 0.92) {
                        if let color = bitmap.colorAt(x: x, y: y) {
                            backgroundLuminances.append(LiquidGlassTokens.DockActivitySurface.luminance(color))
                        }
                    }
                }
                let sorted = backgroundLuminances.sorted()
                XCTAssertFalse(sorted.isEmpty)
                if !sorted.isEmpty {
                    let low = sorted[Int(Double(sorted.count - 1) * 0.05)]
                    let high = sorted[Int(Double(sorted.count - 1) * 0.95)]
                    let ghostContrast = (high+0.05)/(low+0.05)
                    print("HUD_GLASS_QA \(name) backdrop P95/P5 contrast=\(String(format: "%.3f", ghostContrast))")
                    // Exact Dock glass deliberately retains real scene detail.
                    // A bulk scrim would suppress this signal, which is precisely
                    // the prior rejected appearance. Do not make it opaque.
                    backdropMedians[name] = sorted[sorted.count / 2]
                }
            }
        }

        // Unlike a painted solid capsule, the exact Dock glass must
        // respond measurably to the underlying scene in each appearance.
        if backdropMedians.count == 4 && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            for theme in ["light", "dark"] {
                let bright = try XCTUnwrap(backdropMedians[theme + "-bright"])
                let dark = try XCTUnwrap(backdropMedians[theme + "-dark"])
                let delta = bright - dark
                print("HUD_GLASS_QA \(theme) transmitted luminance delta=\(String(format: "%.3f", delta))")
                XCTAssertGreaterThan(delta, 0.25, "Clear Dock glass must retain strong live backdrop transmission, not merely change tint")
            }
        }

        if let captureDir, CGPreflightScreenCaptureAccess(), screen.frame.origin == .zero {
            backdrop.colorScene = true
            backdrop.needsDisplay = true
            panel.appearance = NSAppearance(named: .aqua)
            panel.setFrameOrigin(CGPoint(x: frame.midX-panel.frame.width/2, y: frame.midY-panel.frame.height/2))
            under.orderFrontRegardless()
            panel.orderFrontRegardless()
            panel.contentView?.layoutSubtreeIfNeeded()
            wait(0.45)
            let crop = panel.frame.integral
            let region = "\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
            func capture(_ name: String, region: String) throws -> NSBitmapImageRep {
                let destination = captureDir + "/" + name + ".png"
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x", "-R", region, destination]
                try task.run(); task.waitUntilExit()
                XCTAssertEqual(task.terminationStatus, 0)
                return try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: URL(fileURLWithPath: destination))))
            }
            let hud = try capture("hud-color-scene", region: region)
            // Capture the real surrounding synthetic backdrop only.
            let contextRegion = "\(Int(frame.minX)),\(Int(screen.frame.maxY-frame.maxY)),\(Int(frame.width)),\(Int(frame.height))"
            _ = try capture("hud-color-context", region: contextRegion)
            let reference = NSPanel(contentRect: panel.frame, styleMask: [.borderless,.nonactivatingPanel],
                                    backing: .buffered, defer: false, screen: screen)
            reference.isOpaque = false; reference.backgroundColor = .clear
            reference.hasShadow = panel.hasShadow; reference.ignoresMouseEvents = true
            reference.level = panel.level; reference.collectionBehavior = panel.collectionBehavior
            reference.hidesOnDeactivate = false; reference.isReleasedWhenClosed = false
            reference.appearance = panel.appearance
            let root = NSView(frame: CGRect(origin: .zero, size: crop.size)); root.wantsLayer = true
            let dock = FloatingGlassPillView(cornerRadius: 22, systemDockMaterial: true)
            dock.glassView.usesPhysicalPixelOutline = true
            dock.layer?.allowsEdgeAntialiasing = true
            dock.glassView.layer?.allowsEdgeAntialiasing = true
            dock.frame = root.bounds; dock.autoresizingMask = [.width,.height]
            root.addSubview(dock); reference.contentView = root
            panel.orderOut(nil)
            under.orderFrontRegardless(); reference.orderFrontRegardless()
            wait(0.45)
            let bareDock = try capture("dock-reference-color-scene", region: region)
            _ = try capture("dock-reference-color-context", region: contextRegion)
            reference.orderOut(nil); reference.close()
            under.orderFrontRegardless(); panel.orderFrontRegardless()
            XCTAssertEqual(hud.pixelsWide, bareDock.pixelsWide)
            XCTAssertEqual(hud.pixelsHigh, bareDock.pixelsHigh)
            // Ink-free bands: this must be the same optical scene, not a
            // different scrim that happens to get readability metrics right.
            var delta: CGFloat = 0
            var n = 0
            for y in [Int(Double(hud.pixelsHigh) * 0.24), Int(Double(hud.pixelsHigh) * 0.75)] {
                for x in stride(from: Int(Double(hud.pixelsWide) * 0.25), to: Int(Double(hud.pixelsWide) * 0.92), by: 4) {
                    if let a = hud.colorAt(x: x, y: y), let b = bareDock.colorAt(x: x, y: y),
                       let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) {
                        delta += (abs(a.redComponent-b.redComponent) + abs(a.greenComponent-b.greenComponent) + abs(a.blueComponent-b.blueComponent))/3
                        n += 1
                    }
                }
            }
            XCTAssertGreaterThan(n, 0)
            let averageDelta = delta / CGFloat(max(n, 1))
            print("HUD_GLASS_QA shared Dock native reference mean RGB delta=\(String(format: "%.4f", averageDelta))")
            XCTAssertLessThan(averageDelta, 0.08, "Actual optically transmitted scene must match the Dock wrapper")
            backdrop.colorScene = false; backdrop.needsDisplay = true
        }

        // Exercise the exact production speaker/brightness/mute symbols,
        // keeping the same hardware meter views and foreground policy.
        backdrop.colorScene = true
        backdrop.needsDisplay = true
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            panel.appearance = NSAppearance(named: look)
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            for (symbol, muted) in [("speaker.slash.fill", true), ("sun.min.fill", false),
                                    ("sun.max.fill", false), ("speaker.wave.3.fill", false)] {
                fixture.presentMeterMotionFixture(level: 0.625, muted: muted, symbol: symbol)
                wait(0.35) // Allow the production frame animation to settle.
                panel.setFrameOrigin(CGPoint(x: frame.midX-panel.frame.width/2, y: frame.midY-panel.frame.height/2))
                panel.contentView?.layoutSubtreeIfNeeded()
                wait(0.15)
                XCTAssertTrue(fixture.motionFixtureMeter === meter)
                XCTAssertTrue(fixture.motionFixtureMeterIcon === icon)
                XCTAssertEqual(meter.testSegmentColors.prefix(10).filter { $0.alphaComponent > 0.98 }.count, muted ? 0 : 10)
                let tint = try XCTUnwrap(icon.contentTintColor?.usingColorSpace(.sRGB))
                XCTAssertTrue(solid && look == .aqua ? tint.redComponent < 0.2 : tint.redComponent > 0.97)
                if symbol == "sun.max.fill", let captureDir, CGPreflightScreenCaptureAccess(),
                   screen.frame.origin == .zero, frame.contains(panel.frame) {
                    let crop = panel.frame.integral
                    let region = "\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
                    let task = Process()
                    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    task.arguments = ["-x", "-R", region, captureDir + "/hud-brightness-" + (look == .aqua ? "light" : "dark") + ".png"]
                    try task.run(); task.waitUntilExit()
                    XCTAssertEqual(task.terminationStatus, 0)
                }
            }
        }

        // Rapid same-mode changes should reuse native views. A later expiry
        // supersedes the stale timer and reveals the saved progress.
        fixture.presentMotionFixture(step: 0)
        wait(0.30)
        fixture.presentMeterMotionFixture(level: 0.25, duration: 0.18)
        wait(0.08)
        fixture.presentMeterMotionFixture(level: 0.75, duration: 0.30)
        wait(0.17)
        XCTAssertEqual(fixture.motionFixtureMode,"meter")
        XCTAssertTrue(fixture.motionFixtureMeter === meter)
        XCTAssertTrue(fixture.motionFixtureMeterIcon === icon)
        wait(0.35)
        XCTAssertEqual(fixture.motionFixtureMode,"progress")
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(fixture.motionFixturePanel, panel)

        // Exercise a genuine exit interruption with no saved progress.
        // The old animation completion must not hide the newly shown meter.
        fixture.dismissImmediately()
        fixture.presentMeterMotionFixture(level: 0.1, duration: 0.12)
        wait(0.16)
        fixture.presentMeterMotionFixture(level: 0.9)
        wait(0.55)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.alphaValue, 1, accuracy: 0.02)
        XCTAssertEqual(fixture.motionFixtureMode, "meter")
        XCTAssertTrue(fixture.motionFixtureMeter === meter)
    }
    #endif
}

private final class HUDTestBackdrop: NSView {
    var bright = true
    var colorScene = false
    override func draw(_ dirtyRect: NSRect) {
        if colorScene {
            let colors: [NSColor] = [
                NSColor(srgbRed: 0.18, green: 0.42, blue: 0.76, alpha: 1),
                NSColor(srgbRed: 0.56, green: 0.79, blue: 0.93, alpha: 1),
                NSColor(srgbRed: 0.86, green: 0.72, blue: 0.53, alpha: 1),
                NSColor(srgbRed: 0.18, green: 0.58, blue: 0.59, alpha: 1)
            ]
            let width = bounds.width / CGFloat(colors.count)
            for (i, color) in colors.enumerated() {
                color.setFill(); CGRect(x: CGFloat(i)*width, y: 0, width: width, height: bounds.height).fill()
            }
            return
        }
        let base: NSColor = bright ? .white : .black
        let text: NSColor = bright ? .black : .white
        base.setFill(); bounds.fill()
        let phrase = "SYNTHETIC • Finder X HUD • 100%"
        let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: text, .font: NSFont.boldSystemFont(ofSize: 18)]
        for i in 0..<5 {
            (phrase as NSString).draw(at: CGPoint(x: 15, y: CGFloat(i)*35+8), withAttributes: attributes)
        }
        NSColor.systemBlue.setFill()
        CGRect(x: bounds.maxX-65,y: bounds.midY-25,width: 48,height: 50).fill()
    }
}

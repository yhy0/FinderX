import AppKit
import CoreGraphics
import QuartzCore
import XCTest
@testable import FinderX

/// An actual application window controller and toolbar, with disposable workspace
/// data. Visible capture is opt-in and covers only the controlled fixture/backdrop.
final class WorkspaceChromeContinuityTests: XCTestCase {
    @MainActor
    func testFileWindowChromeUsesTheirExistingFullSizeBackdrop() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-Chrome-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "FinderX.ChromeFixture." + UUID().uuidString
        let session = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { session.removePersistentDomain(forName: suite) }
        let tabs = WorkspaceTabHostViewController(sessionDefaults: session, sessionHomeDirectory: root)
        let main = MainWindowController(tabHost: tabs)
        let single = SinglePaneWindowController(directory: root)
        defer {
            tabs.stopBackgroundTasks()
            main.window?.orderOut(nil); main.window?.close()
            single.window?.orderOut(nil); single.window?.close()
        }
        for controller in [main as NSWindowController, single] {
            let window = try XCTUnwrap(controller.window)
            window.isReleasedWhenClosed = false
            XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
            XCTAssertFalse(window.isOpaque)
            XCTAssertEqual(window.toolbarStyle, .unified)
            if #available(macOS 26, *) {
                XCTAssertTrue(window.titlebarAppearsTransparent)
            } else {
                XCTAssertFalse(window.titlebarAppearsTransparent, "Preserve the older AppKit titlebar behaviour")
            }
            window.setContentSize(NSSize(width: 1487, height: 660))
            window.contentView?.layoutSubtreeIfNeeded()
            let toolbarHeight = window.frame.height - window.contentLayoutRect.height
            XCTAssertGreaterThan(toolbarHeight, 20, "Native toolbar controls retain a reserved safe area")
            XCTAssertNotNil(window.toolbar)
        }

        // A conventional window without a full-size material must not become
        // unexpectedly transparent merely because it uses this helper.
        let conventional = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        conventional.isReleasedWhenClosed = false
        defer { conventional.close() }
        WindowChromeHelper.configureFullSizeGlassTitlebar(conventional)
        XCTAssertFalse(conventional.titlebarAppearsTransparent)
    }

    @MainActor
    func testNativeWorkspaceToolbarDuringSidebarAndInspectorTransitions() throws {
        let env = ProcessInfo.processInfo.environment
        guard let directory = env["FINDERX_WORKSPACE_CHROME_CAPTURE_DIR"],
              CGPreflightScreenCaptureAccess(), #available(macOS 26, *) else {
            throw XCTSkip("Opt-in native workspace glass fixture")
        }
        let sessionState = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        guard (sessionState["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue != true else {
            throw XCTSkip("Display locked")
        }
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first, screen.visibleFrame.width >= 1380 else {
            throw XCTSkip("Docked inspector fixture needs a wide display")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-Chrome-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("Chrome continuity fixture\n".utf8).write(to: root.appendingPathComponent("Fixture.txt"))
        for name in ["Documents", "Desktop", "Downloads"] {
            let folder = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("Synthetic fixture".utf8).write(to: folder.appendingPathComponent("Fixture.txt"))
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.language.storageKey] = AppLanguage.zhHans.rawValue
        overrides[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
        overrides[AppSettingsKey.glassTranslucency.storageKey] = 0.85
        overrides[AppSettingsKey.presenceEnabled.storageKey] = false
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let suite = "FinderX.ChromeFixture." + UUID().uuidString
        let session = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { session.removePersistentDomain(forName: suite) }

        let tabs = WorkspaceTabHostViewController(sessionDefaults: session, sessionHomeDirectory: root)
        let controller = MainWindowController(tabHost: tabs)
        let window = try XCTUnwrap(controller.window)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
        XCTAssertEqual(split.splitViewItems.count, 3)
        let sidebar = split.splitViewItems[0], inspector = split.splitViewItems[2]
        let toolbar = try XCTUnwrap(window.toolbar)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue+7)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let visible = screen.visibleFrame
        let size = CGSize(width: min(1487, visible.width-24), height: min(660, visible.height-80))
        let frame = CGRect(x: round(visible.midX-size.width/2), y: round(visible.midY-size.height/2),
                           width: size.width, height: size.height)
        let under = NSPanel(contentRect: frame.insetBy(dx: -12, dy: -20),
                            styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
        under.isOpaque = true
        under.backgroundColor = .systemBlue
        under.hasShadow = false
        under.ignoresMouseEvents = true
        under.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue+6)
        under.collectionBehavior = window.collectionBehavior
        if let canvas = under.contentView {
            canvas.wantsLayer = true
            let gradient = CAGradientLayer()
            gradient.frame = canvas.bounds
            gradient.autoresizingMask = [.layerWidthSizable,.layerHeightSizable]
            gradient.startPoint = CGPoint(x:0,y:0.5)
            gradient.endPoint = CGPoint(x:1,y:0.5)
            gradient.colors = [NSColor(srgbRed:0.95,green:0.20,blue:0.24,alpha:1).cgColor,
                               NSColor(srgbRed:0.12,green:0.68,blue:0.28,alpha:1).cgColor,
                               NSColor(srgbRed:0.16,green:0.30,blue:0.92,alpha:1).cgColor]
            canvas.layer?.addSublayer(gradient)
        }
        defer { tabs.stopBackgroundTasks(); window.orderOut(nil); window.close(); under.orderOut(nil); under.close() }
        window.setFrame(frame, display: true)
        under.orderFrontRegardless()
        window.orderFrontRegardless()
        sidebar.isCollapsed = false
        split.splitView.setPosition(188, ofDividerAt: 0)

        let output = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        func wait(_ seconds: TimeInterval) {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
            window.contentView?.layoutSubtreeIfNeeded()
        }
        func clickSidebar() throws {
            let item = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier == .toggleSidebar || $0.itemIdentifier.rawValue == "toggleSidebar" })
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target ?? split, from: item))
        }
        func clickInspector() throws {
            let item = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier.rawValue == "inspector" })
            let button = try XCTUnwrap(item.view as? NSButton)
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))
        }
        XCTAssertTrue(window.titlebarAppearsTransparent, "The native split transition must not own a separate opaque toolbar background")
        let safeAreaHeight = window.frame.height - window.contentLayoutRect.height
        XCTAssertGreaterThan(safeAreaHeight, 20)
        let originalToolbarIDs = toolbar.items.map(\.itemIdentifier)
        var referenceChroma: CGFloat?
        func capture(_ name: String, left: Bool, right: Bool) throws {
            wait(0.45)
            XCTAssertEqual(!sidebar.isCollapsed, left, name)
            XCTAssertEqual(!inspector.isCollapsed, right, name)
            XCTAssertTrue(window.isVisible)
            let f = window.frame
            let region = "\(Int(f.minX)),\(Int(screen.frame.maxY-f.maxY)),\(Int(f.width)),\(Int(f.height))"
            let url = output.appendingPathComponent("\(name).png")
            let process = Process()
            process.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
            process.arguments = ["-x", "-R", region, url.path]
            try process.run(); process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf:url)))
            let scale = CGFloat(rep.pixelsWide)/f.width
            func rgb(_ x:CGFloat,_ y:CGFloat)->NSColor? {
                rep.colorAt(x:Int(x*scale),y:Int(y*scale))?.usingColorSpace(.sRGB)
            }
            let xs:[CGFloat] = [360,420,480,540,600,660,720]
            let samples = xs.compactMap{ rgb($0,20) }
            XCTAssertEqual(samples.count, xs.count)
            // A native opaque titlebar becomes achromatic over this colored
            // controlled backdrop. The two appearances have different native
            // processing, so use each one's first capture as its own reference.
            let chroma = samples.map{max($0.redComponent,$0.greenComponent,$0.blueComponent)-min($0.redComponent,$0.greenComponent,$0.blueComponent)}
            let mean = chroma.reduce(0,+)/CGFloat(max(1,chroma.count))
            if referenceChroma == nil { referenceChroma = mean }
            XCTAssertGreaterThan(mean, 0.08, "Toolbar must transmit the controlled window backdrop: \(name)")
            XCTAssertGreaterThanOrEqual(mean, (referenceChroma ?? mean) * 0.65, "Toolbar must not flatten when a sidebar opens or closes: \(name)")
            XCTAssertTrue(window.titlebarAppearsTransparent)
            XCTAssertEqual(window.frame.height - window.contentLayoutRect.height, safeAreaHeight, accuracy: 1)
            XCTAssertEqual(toolbar.items.map(\.itemIdentifier), originalToolbarIDs, "Native controls survive split transitions")
            print("CHROME SAMPLE \(name) window=\(f.width)x\(f.height) safeArea=\(safeAreaHeight) meanChroma=\(mean)")
        }
        for (name,appearance) in [("dark",NSAppearance.Name.darkAqua),("light",.aqua)] {
            referenceChroma = nil
            window.appearance = NSAppearance(named: appearance)
            try capture(name+"-left-open", left:true,right:false)
            try clickInspector()
            try capture(name+"-both-open", left:true,right:true)
            try clickSidebar()
            try capture(name+"-right-open", left:false,right:true)
            try clickInspector()
            try capture(name+"-both-closed",left:false,right:false)
            try clickSidebar()
            try capture(name+"-reopened-left",left:true,right:false)
        }
    }
}

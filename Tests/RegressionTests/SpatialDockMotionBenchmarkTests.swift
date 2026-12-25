import AppKit
import QuartzCore
import XCTest
@testable import FinderX

#if DEBUG
/// Opt-in. Shows the actual native companion for a few seconds, then synthetic
/// icon fixtures on the current display. Sends mouse events directly to the
/// fixture view (never posts events, changes cursor, or touches other windows).
final class SpatialDockMotionBenchmarkTests: XCTestCase {
    struct ServerSample {
        let time: Double
        let cpu: Double
        let rssMiB: Double
        static func read() -> Self? {
            guard let pid = ProcessInfo.processInfo.environment["FINDERX_WINDOWSERVER_PID"], Int32(pid) != nil else { return nil }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/ps")
            process.arguments = ["-p", pid, "-o", "time=,rss="]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let line = String(data: data, encoding: .utf8) else { return nil }
            let columns = line.split(whereSeparator: \.isWhitespace)
            guard columns.count == 2, let rss = Double(columns[1]) else { return nil }
            let parts = columns[0].split(separator: "-")
            let days = parts.count == 2 ? (Double(parts[0]) ?? 0) : 0
            let components = parts.last?.split(separator: ":").compactMap { Double($0) } ?? []
            guard components.count >= 2 else { return nil }
            let cpu = components.reduce(0.0) { $0 * 60 + $1 } + days * 86400
            return Self(time: CACurrentMediaTime(), cpu: cpu, rssMiB: rss / 1024)
        }
        static func describe(_ a: Self?, _ b: Self?) -> String {
            guard let a, let b, b.time > a.time, b.cpu >= a.cpu else { return "WindowServer cumulative CPU unavailable" }
            return String(format: "WindowServer SYSTEM-WIDE CPU %.2f%% RSS %.1f -> %.1f MiB",
                          (b.cpu-a.cpu)/(b.time-a.time)*100, a.rssMiB, b.rssMiB)
        }
    }

    @MainActor
    private func idle(_ label: String, seconds: Double) throws {
        let ws1 = ServerSample.read()
        let a = try XCTUnwrap(MotionLabResourceSample.read())
        var peak = a.footprintMiB
        let stop = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < stop {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(min(0.5, max(0, stop-CACurrentMediaTime())))) }
            if let s = MotionLabResourceSample.read() { peak = max(peak, s.footprintMiB) }
        }
        let b = try XCTUnwrap(MotionLabResourceSample.read())
        let ws2 = ServerSample.read()
        let r = try XCTUnwrap(MotionLabResourceReport.calculate(start: a, end: b, sampledPeak: peak))
        print(String(format: "SPATIAL_DOCK_PERF %@ %.2fs CPU %.2f%% footprint %.2f -> %.2f MiB peak %.2f RSS %.2f -> %.2f MiB | %@",
                     label, b.time-a.time, r.cpuPercent, a.footprintMiB, b.footprintMiB, peak, a.rssMiB, b.rssMiB, ServerSample.describe(ws1,ws2)))
    }

    @MainActor
    private func hover(_ label: String, panel: SpatialDockPanel, screen: NSScreen,
                       duration: TimeInterval, motion: Bool) throws {
        let meter = MotionLabFrameMeter()
        var report: MotionLabFrameReport?
        var costs: [Double] = []
        var actualPresentationChanges = 0
        var lastSignature: [CGFloat] = []
        let t0 = CACurrentMediaTime()
        let ws1 = ServerSample.read()
        let rate = min(120, screen.maximumFramesPerSecond)
        guard meter.start(view: panel.bar, requestedFPS: rate, seconds: duration, onSample: { now, _, _ in
            let signature = panel.bar.presentationIconFrames.flatMap { [$0.midX, $0.midY, $0.width, $0.height] }
            if !lastSignature.isEmpty && zip(signature,lastSignature).contains(where: { abs($0-$1) > 0.025 }) { actualPresentationChanges += 1 }
            lastSignature = signature
            if motion {
                let x = panel.bar.bounds.width * (0.5 + 0.43 * sin((now-t0) * .pi * 1.65))
                let point = panel.bar.convert(NSPoint(x: x, y: 35), to: nil)
                if let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: now,
                                                  windowNumber: panel.panel.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: 0, pressure: 0) {
                    let start = CACurrentMediaTime()
                    panel.bar.mouseMoved(with: event)
                    costs.append((CACurrentMediaTime()-start)*1000)
                }
            }
        }, completion: { report = $0 }) else { throw XCTSkip("No native display link") }
        defer { meter.stop() }
        let deadline = Date().addingTimeInterval(duration + 2)
        while report == nil && Date() < deadline { autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        let value = try XCTUnwrap(report)
        XCTAssertGreaterThan(value.frames, 1)
        let r = try XCTUnwrap(value.resources)
        costs.sort()
        let p95 = costs.isEmpty ? 0 : costs[min(costs.count-1, Int(ceil(Double(costs.count)*0.95))-1)]
        print(String(format: "SPATIAL_DOCK_PERF %@ target %dHz %.2f callback fps P95 %.2fms max %.2fms frames %d | pointer updates %d P95 %.3fms max %.3fms presentation changes %d | CPU %.2f%% footprint %.2f -> %.2f MiB peak %.2f RSS %.2f MiB | %@",
                     label, rate, value.fps, value.p95Milliseconds, value.maxMilliseconds, value.frames,
                     costs.count, p95, costs.last ?? 0, actualPresentationChanges,
                     r.cpuPercent, r.initialFootprintMiB, r.finalFootprintMiB, r.peakFootprintMiB, r.finalRSSMiB,
                     ServerSample.describe(ws1,ServerSample.read())))
        if motion { XCTAssertGreaterThan(actualPresentationChanges, 3, "Native tile presentation values must actually move") }
    }

    @MainActor
    private func verifyNativeHover(_ panel: SpatialDockPanel) throws {
        let compact = panel.bar.presentationIconFrames
        XCTAssertFalse(compact.isEmpty)
        XCTAssertEqual(panel.bar.bounds.height, SpatialDockMagnification.baseHeight, accuracy: 1)
        let center = try XCTUnwrap(compact[compact.count/2] as CGRect?)
        let point = panel.bar.convert(NSPoint(x: center.midX, y: center.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: CACurrentMediaTime(), windowNumber: panel.panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0))
        panel.bar.mouseMoved(with: event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let expanded = panel.bar.presentationIconFrames
        let largest = try XCTUnwrap(expanded.max(by: { $0.width < $1.width }))
        let dot = try XCTUnwrap(panel.bar.runningIndicatorFrames.first)
        XCTAssertTrue(panel.bar.magnifying)
        XCTAssertGreaterThan(largest.width, SpatialDockMagnification.iconSide*1.9)
        XCTAssertEqual(largest.minY, SpatialDockMagnification.iconBottom, accuracy: 2)
        XCTAssertEqual(dot.minY, SpatialDockMagnification.dotBottom, accuracy: 1)
        for (a,b) in zip(expanded,expanded.dropFirst()) {
            XCTAssertEqual(b.minX-a.maxX, SpatialDockMagnification.gap, accuracy: 3,
                           "Actual animated icon gap should not scale with the icons")
        }
        for (icon,indicator) in zip(expanded,panel.bar.runningIndicatorFrames) {
            XCTAssertEqual(icon.midX, indicator.midX, accuracy: 2)
        }
        let glass = panel.bar.visibleGlassFrame
        XCTAssertEqual(expanded.first!.minX-glass.minX, SpatialDockMagnification.glassEdgePadding, accuracy: 3)
        XCTAssertEqual(glass.maxX-expanded.last!.maxX, SpatialDockMagnification.glassEdgePadding, accuracy: 3)
        XCTAssertGreaterThan(largest.maxY, SpatialDockMagnification.baseHeight + 25)
        XCTAssertEqual(panel.bar.bounds.height, SpatialDockMagnification.expandedHeight, accuracy: 1)
        print(String(format: "SPATIAL_DOCK_VISUAL resting icon %.1fpt / glass %.1fpt; expanded icon %.1fpt, bottom %.1fpt, dot %.1fpt, panel %.1fpt",
                     center.width, SpatialDockMagnification.baseHeight, largest.width, largest.minY, dot.minY, panel.panel.frame.height))
        // The overhead beside a large tile is transparent and not interactive.
        let blank = NSPoint(x: 4, y: SpatialDockMagnification.expandedHeight - 4)
        XCTAssertNil(panel.bar.hitTest(panel.bar.convert(blank, to: panel.bar.superview)))
    }

    @MainActor
    func testNativeDockResourceReleaseCycles() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_MEMORY"] == "1" else { throw XCTSkip("Opt-in real resource lifecycle") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let id = try XCTUnwrap(SpatialDockController.displayID(screen))
        let raster = SpatialDockIconRaster.image(try XCTUnwrap(NSImage(systemSymbolName: "app", accessibilityDescription: nil)))
        var groups: [SpatialDockAppGroup] = []
        for i in 1...8 {
            groups.append(SpatialDockAppGroup(pid: pid_t(i), windows: [
                SpatialDockWindow(id: UInt32(i), pid: pid_t(i), bounds: CGRect(x:100,y:100,width:400,height:300))
            ]))
        }
        for cycle in 1...6 {
            weak var weakPanel: NSPanel?
            weak var weakBar: SpatialDockBarView?
            autoreleasepool {
                let panel = SpatialDockPanel(displayID: id)
                weakPanel = panel.panel; weakBar = panel.bar
                panel.render(groups, on: screen, icon: { _ in raster }, name: { "Fixture \($0)" })
                panel.close()
            }
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.35)) }
            let sample = try XCTUnwrap(MotionLabResourceSample.read())
            print(String(format: "SPATIAL_DOCK_MEMORY fixture-cycle %d footprint %.2f RSS %.2f weakWindow %@ weakBar %@",
                         cycle,sample.footprintMiB,sample.rssMiB,weakPanel == nil ? "released" : "retained",weakBar == nil ? "released" : "retained"))
            XCTAssertNil(weakBar, "The closed icon bar must not retain textures/views")
        }
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overridden = original; overridden[AppSettingsKey.spatialDockEnabled.storageKey] = false; overridden[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.off.rawValue; overridden[SpatialDockPinsStore.key] = Data("[]".utf8)
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(overridden, forName: domain)
        let controller = SpatialDockController.shared
        defer {
            controller.stop()
            defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain)
        }
        for cycle in 1...6 {
            defaults.removeVolatileDomain(forName:domain)
            var enabled = defaults.volatileDomain(forName:domain)
            enabled[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.allDesktops.rawValue
            enabled[SpatialDockPinsStore.key] = Data("[]".utf8)
            enabled[AppSettingsKey.spatialDockHidesNativeDock.storageKey] = false
            defaults.setVolatileDomain(enabled,forName:domain)
            controller.syncRunningState()
            let limit = Date().addingTimeInterval(1)
            while controller.runtimeSnapshot.visiblePanels == 0 && Date() < limit {
                autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            }
            XCTAssertGreaterThan(controller.runtimeSnapshot.visiblePanels,0)
            controller.stop()
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
            XCTAssertEqual(controller.runtimeSnapshot.visiblePanels,0)
            XCTAssertFalse(controller.runtimeSnapshot.sampling)
            let sample = try XCTUnwrap(MotionLabResourceSample.read())
            print(String(format: "SPATIAL_DOCK_MEMORY real-cycle %d footprint %.2f RSS %.2f",cycle,sample.footprintMiB,sample.rssMiB))
        }
    }

    @MainActor
    func testNativeDockIdleInteractiveAndRelease() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_PERF"] == "1" else { throw XCTSkip("Opt-in native Spatial Dock performance") }
        guard #available(macOS 14.0, *), !FinderMotion.shouldReduceMotion else { throw XCTSkip("Requires display link and motion") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let screenID = try XCTUnwrap(SpatialDockController.displayID(screen))
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.spatialDockEnabled.storageKey] = false
        overrides[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.off.rawValue
        overrides[SpatialDockPinsStore.key] = Data("[]".utf8)
        overrides[AppSettingsKey.backgroundMaterial.storageKey] = AppBackgroundMaterial.liquidGlass.rawValue
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        defer { defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain) }

        let controller = SpatialDockController.shared
        defer { controller.stop() }
        _ = AppSettings.shared
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        try idle("disabled-baseline", seconds: 4)
        defaults.removeVolatileDomain(forName:domain)
            var enabled = defaults.volatileDomain(forName:domain)
            enabled[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.allDesktops.rawValue
            enabled[SpatialDockPinsStore.key] = Data("[]".utf8)
            enabled[AppSettingsKey.spatialDockHidesNativeDock.storageKey] = false
            defaults.setVolatileDomain(enabled,forName:domain)
            controller.syncRunningState()
        let wait = Date().addingTimeInterval(2)
        while controller.runtimeSnapshot.visiblePanels == 0 && Date() < wait { autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        XCTAssertGreaterThan(controller.runtimeSnapshot.visiblePanels, 0)
        try idle("real-visible-idle", seconds: 6)
        controller.stop()
        XCTAssertEqual(controller.runtimeSnapshot.visiblePanels, 0)
        XCTAssertFalse(controller.runtimeSnapshot.sampling)
        XCTAssertFalse(controller.runtimeSnapshot.monitoringMouseUp)
        try idle("real-closed", seconds: 4)
        for cycle in 1...3 {
            defaults.removeVolatileDomain(forName:domain)
            var enabled = defaults.volatileDomain(forName:domain)
            enabled[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.allDesktops.rawValue
            enabled[SpatialDockPinsStore.key] = Data("[]".utf8)
            enabled[AppSettingsKey.spatialDockHidesNativeDock.storageKey] = false
            defaults.setVolatileDomain(enabled,forName:domain)
            controller.syncRunningState()
            let limit = Date().addingTimeInterval(1.3)
            while controller.runtimeSnapshot.visiblePanels == 0 && Date() < limit { autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) } }
            XCTAssertGreaterThan(controller.runtimeSnapshot.visiblePanels, 0)
            controller.stop()
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
            XCTAssertEqual(controller.runtimeSnapshot.visiblePanels, 0)
            XCTAssertFalse(controller.runtimeSnapshot.sampling)
            let memory = try XCTUnwrap(MotionLabResourceSample.read())
            print(String(format: "SPATIAL_DOCK_PERF lifecycle-cycle %d footprint %.2f MiB RSS %.2f MiB", cycle, memory.footprintMiB, memory.rssMiB))
        }

        let paths = [
            "/System/Library/CoreServices/Finder.app", "/System/Applications/Mail.app",
            "/System/Applications/Safari.app", "/System/Applications/Notes.app",
            "/System/Applications/Calendar.app", "/System/Applications/Utilities/Terminal.app",
            "/System/Applications/Photos.app", "/System/Applications/Preview.app"
        ]
        let icons = paths.map { SpatialDockIconRaster.image(NSWorkspace.shared.icon(forFile: $0)) }
        for count in [8, 24] {
            let panel = SpatialDockPanel(displayID: screenID)
            defer { panel.close() }
            var groups: [SpatialDockAppGroup] = []
            for i in 1...count {
                let pid = pid_t(i)
                let item = SpatialDockWindow(id: UInt32(i), pid: pid, bounds: CGRect(x: 100,y:100,width:400,height:300))
                groups.append(SpatialDockAppGroup(pid: pid, windows: [item]))
            }
            panel.render(groups, on: screen, icon: { icons[(Int($0)-1) % icons.count] }, name: { "Fixture \($0)" })
            RunLoop.main.run(until: Date().addingTimeInterval(0.45))
            XCTAssertTrue(panel.panel.isVisible)
            try verifyNativeHover(panel)
            try hover("\(count)-icons-callback-baseline", panel: panel, screen: screen, duration: 3, motion: false)
            try hover("\(count)-icons-sweep", panel: panel, screen: screen, duration: 5, motion: true)
            panel.close()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        try idle("after-fixtures-closed", seconds: 4)
    }
}
#endif

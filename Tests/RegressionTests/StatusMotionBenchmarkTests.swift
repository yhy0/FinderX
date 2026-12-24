import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Opt-in real-view rendering tests. No Finder X app launch, user telemetry, input
/// tracking, file/port scanning, fan control, audio taps or settings mutations.
/// Run: FINDERX_MOTION_BENCHMARK=1 swift test --filter StatusMotionBenchmarkTests
#if DEBUG
final class StatusMotionBenchmarkTests: XCTestCase {
    @MainActor
    private func requireScreen() throws -> NSScreen {
        guard ProcessInfo.processInfo.environment["FINDERX_MOTION_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in visible status benchmark")
        }
        guard #available(macOS 14.0, *), !FinderMotion.shouldReduceMotion else {
            throw XCTSkip("Native display link requires macOS 14+, motion enabled")
        }
        _ = NSApplication.shared
        return try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    }

    private func snapshot(step: Int, processes: Int = 160) -> SystemTelemetrySnapshot {
        let delta = step % 37
        let list = (0..<processes).map { i in
            SystemProcessUsage(pid: Int32(200_000 + i), name: "fixture-process-\(i)", executablePath: "/__FinderX_MotionFixture__/NoSuchProcess", cpuPercent: Double((i * 7 + delta) % 100) / 3.0, memoryBytes: Int64(1048576 * (2 + (i * 13 + delta) % 700)))
        }
        let history = (0..<24).map { Double(($0 * 11 + step * 3) % 81) }
        return SystemTelemetrySnapshot(
            chipModel: "Fixture", osVersionString: "Test OS", cpuCoreCount: 12,
            healthScore: 93 - delta, healthLabel: "Fixture", healthHint: "Synthetic sample",
            cpuPercent: Double(20 + delta), cpuUserPercent: Double(10 + delta), cpuSystemPercent: 10,
            perCoreCPUUsage: (0..<12).map { Double(($0 * 11 + step * 9) % 100) }, cpuHistory: history,
            gpuPercent: Double(30 + delta), gpuTempCelsius: 50, gpuHistory: history,
            memoryUsedBytes: 8_000_000_000 + Int64(delta * 10_000_000), memoryTotalBytes: 16_000_000_000,
            memoryAppBytes: 4_000_000_000, memoryWiredBytes: 2_000_000_000, memoryCompressedBytes: 1_000_000_000,
            memoryFraction: 0.5 + Double(delta) / 100, memoryPressure: .normal, memoryHistory: history,
            swapUsedBytes: 0, swapTotalBytes: 1_000_000_000,
            diskAvailableBytes: 430_000_000_000 + Int64(delta * 100_000_000), diskTotalBytes: 1_000_000_000_000,
            diskUsedFraction: 0.56, diskReadBytesPerSec: 10_000_000, diskWriteBytesPerSec: 2_000_000,
            diskHealth: nil, networkType: "Fixture Wi-Fi", netDownBytesPerSec: Double(20_000 + delta * 300),
            netUpBytesPerSec: Double(10_000 + delta * 70), netHistory: history,
            cpuTempCelsius: 55 + Double(delta) / 3, fanRPM: 1800 + delta * 10, fanMinRPM: 1200, fanMaxRPM: 5000,
            fanPercent: 30 + delta, fanCount: 1, fans: [], fanControlMode: .auto, fanTargetPercent: nil,
            fanControlAuthRequired: false, fanHelperInstalled: false, fanControlStatusMessage: nil, thermalState: .nominal,
            batteryPercent: 70 + delta / 3, isCharging: false, isExternalPowerConnected: false,
            batteryCycleCount: 80, batteryHealthPercent: 92, batteryPowerWatts: 7.5 + Double(delta) / 5,
            adapterWatts: nil, systemPowerWatts: nil, loadAverage1m: 2.2,
            uptimeSeconds: 12345, totalProcessCount: list.count, topCPUProcesses: Array(list.prefix(8)),
            topMemoryProcesses: Array(list.reversed().prefix(8)), allProcesses: list)
    }

    @MainActor
    private func panel(for view: NSView, screen: NSScreen, size: CGSize, title: String) -> NSPanel {
        let frame = screen.visibleFrame
        let width = min(size.width, frame.width - 40), height = min(size.height, frame.height - 80)
        let panel = NSPanel(contentRect: NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
        panel.title = title
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.orderFrontRegardless()
        view.layoutSubtreeIfNeeded()
        return panel
    }

    @MainActor
    private func measure(_ name: String, view: NSView, screen: NSScreen, seconds: TimeInterval,
                         interval: TimeInterval? = nil, observeRaster: Bool = false,
                         action: ((Int) -> Void)? = nil) throws {
        let meter = MotionLabFrameMeter()
        var report: MotionLabFrameReport?
        var step = 0
        var maxSetup = 0.0
        var rasterUpdates = 0
        var lastContents = view.layer?.contents as AnyObject?
        let timer = interval.map { duration in
            Timer(timeInterval: duration, repeats: true) { _ in
                MainActor.assumeIsolated {
                    step += 1
                    let start = CACurrentMediaTime()
                    action?(step)
                    maxSetup = max(maxSetup, (CACurrentMediaTime() - start) * 1000)
                }
            }
        }
        let rate = min(120, screen.maximumFramesPerSecond)
        guard meter.start(view: view, requestedFPS: rate, seconds: seconds, onSample: { _, _, _ in
            if observeRaster, let image = view.layer?.contents as AnyObject?, image !== lastContents {
                lastContents = image
                rasterUpdates += 1
            }
        }, completion: { report = $0 }) else { throw XCTSkip("Display link unavailable") }
        defer { timer?.invalidate(); meter.stop() }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        let deadline = Date().addingTimeInterval(seconds + 2)
        while report == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let result = try XCTUnwrap(report)
        XCTAssertGreaterThan(result.frames, 1)
        let r = try XCTUnwrap(result.resources)
        print(String(format: "FinderX status fixture %@ target %dHz: %.2f callback fps P95 %.2fms max %.2fms | updates %d max synchronous %.2fms | CPU %.1f%% one core footprint %.1f -> %.1f MiB sampled peak %.1f MiB RSS %.1f MiB | observed raster swaps %d", name, rate, result.fps, result.p95Milliseconds, result.maxMilliseconds, step, maxSetup, r.cpuPercent, r.initialFootprintMiB, r.finalFootprintMiB, r.peakFootprintMiB, r.finalRSSMiB, rasterUpdates))
    }

    func testCompactProjectionNeverKeepsFullTable() {
        let full = snapshot(step: 1, processes: 160)
        let compact = full.compactProjection()
        XCTAssertEqual(full.allProcesses.count, 160)
        XCTAssertTrue(compact.allProcesses.isEmpty)
        XCTAssertEqual(compact.topCPUProcesses, full.topCPUProcesses)
        XCTAssertEqual(compact.topMemoryProcesses, full.topMemoryProcesses)
        XCTAssertEqual(compact.totalProcessCount, full.totalProcessCount)
        XCTAssertEqual(compact.cpuHistory, full.cpuHistory)
    }

    @MainActor
    func testNativeDashboardRendering() throws {
        let screen = try requireScreen()
        let view = SystemStatusDashboardView(frame: NSRect(x: 0, y: 0, width: 1060, height: 660))
        let p = panel(for: view, screen: screen, size: view.frame.size, title: "Finder X · Status synthetic fixture")
        defer { view.stopMonitoring(); p.orderOut(nil); p.contentView = nil; p.close() }
        view.renderMotionFixture(snapshot(step: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        try measure("dashboard-idle", view: view, screen: screen, seconds: 3.0)
        // Telemetry cadence is 2 seconds; retain process data in synthetic model (no actual system scan).
        try measure("dashboard-telemetry", view: view, screen: screen, seconds: 4.5, interval: 2.0) { i in
            view.renderMotionFixture(self.snapshot(step: i))
        }
        // High-frequency query/filter and visual changes without accessing a real process or port.
        try measure("dashboard-filter-stress", view: view, screen: screen, seconds: 3.5, interval: 0.52) { i in
            view.renderMotionFixture(self.snapshot(step: i + 10, processes: 300))
            view.applySearchFilter(i % 2 == 0 ? "fixture-process-1" : "")
        }
    }

    @MainActor
    func testNativeSystemWidgetRendering() throws {
        let screen = try requireScreen()
        let widget = SystemMonitorWidgetPanel(motionFixture: snapshot(step: 0, processes: 8))
        widget.level = .floating
        widget.collectionBehavior = [.ignoresCycle]
        widget.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - widget.frame.width / 2, y: screen.visibleFrame.midY - widget.frame.height / 2))
        widget.orderFrontRegardless()
        defer { widget.stopAndClose(); widget.close() }
        let view = try XCTUnwrap(widget.contentView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        try measure("compact-widget-update", view: view, screen: screen, seconds: 4.5, interval: 2.0) { i in
            widget.renderMotionFixture(self.snapshot(step: i, processes: 8))
        }
    }

    @MainActor
    func testNativePetRasterCadence() throws {
        let screen = try requireScreen()
        let fixture = PixelPetMotionFixture(theme: .zodiacDragon, style: .layeredPaper, size: CGSize(width: 260, height: 200))
        let p = panel(for: fixture.view, screen: screen, size: fixture.view.frame.size, title: "Finder X · Pet synthetic canvas")
        defer { p.orderOut(nil); p.contentView = nil; p.close(); fixture.releaseContext() }
        fixture.step(0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        try measure("pet-active-8Hz", view: fixture.view, screen: screen, seconds: 4.0, interval: 0.125, observeRaster: true) { i in
            fixture.step(i)
        }
        try measure("pet-sleep-1.67Hz", view: fixture.view, screen: screen, seconds: 4.0, interval: 0.6, observeRaster: true) { i in
            fixture.step(i, sleeping: true)
        }
        // Callback cadence measures main-thread opportunities, not pet animation FPS.
        // observed raster swaps records replaced CGImage identities sampled by the display link.
    }
}
#endif

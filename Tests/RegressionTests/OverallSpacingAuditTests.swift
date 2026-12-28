import AppKit
import XCTest
@testable import FinderX

#if DEBUG
/// Opt-in measurement of actual AppKit geometry. This is a diagnostic audit,
/// not a claim that a geometric ratio or a count of ellipses establishes taste.
final class OverallSpacingAuditTests: XCTestCase {
    private struct Metrics {
        var rowGaps: [CGFloat] = []
        var columnGaps: [CGFloat] = []
        var overlaps = 0
        var controls = 0
        var overflow = 0
        var truncated = 0
    }

    @MainActor
    private func visible(_ view: NSView) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        // A nested scroll document intentionally exceeds its viewport; its
        // row content is covered by dedicated table/list acceptance tests.
        if view is NSScrollView { return [view] }
        return [view] + view.subviews.flatMap(visible)
    }

    @MainActor
    private func measure(_ root: NSView) -> Metrics {
        var result = Metrics()
        // Measure actual gaps, not merely configured stack spacing. Exclude
        // flexible empty spacers and native scroller/document internals.
        for view in visible(root) {
            if let stack = view as? NSStackView {
                let arranged = stack.arrangedSubviews.filter {
                    !$0.isHiddenOrHasHiddenAncestor && $0.superview != nil &&
                    $0.bounds.width > 0 && $0.bounds.height > 0 &&
                    !(type(of: $0) == NSView.self && $0.subviews.isEmpty)
                }
                let horizontal = stack.orientation == .horizontal
                let frames = arranged.map { $0.convert($0.bounds,to:stack) }.sorted {
                    horizontal ? $0.minX < $1.minX : $0.minY < $1.minY
                }
                for (a,b) in zip(frames,frames.dropFirst()) {
                    let gap = horizontal ? b.minX-a.maxX : b.minY-a.maxY
                    if gap < -1 { result.overlaps += 1 }
                    else if gap <= 48 {
                        if horizontal { result.columnGaps.append(gap) }
                        else { result.rowGaps.append(gap) }
                    }
                }
            }
            if let rolling = view as? RollingNumberLabel,
               !rolling.stringValue.isEmpty, rolling.intrinsicContentSize.width > rolling.bounds.width+8,
               rolling.bounds.height>0 { result.truncated += 1 }
            if let control = view as? NSControl {
                result.controls += 1
                let rect=control.convert(control.bounds,to:root)
                if rect.minX < -2 || rect.maxX > root.bounds.maxX+2 ||
                   rect.minY < -2 || rect.maxY > root.bounds.maxY+2 {
                    result.overflow += 1
                    print("SPACING_OVERFLOW control=\(type(of:control)) rect=\(rect) root=\(type(of:root)) bounds=\(root.bounds)")
                }
                if let label=control as? NSTextField,
                   !label.isEditable, !label.stringValue.isEmpty, label.cell?.wraps != true,
                   label.intrinsicContentSize.width > label.bounds.width+8, label.bounds.height>0 {
                    // Intentional middle/tail truncation is not always a
                    // defect; report the count for human review.
                    result.truncated += 1
                }
            }
        }
        return result
    }

    private func histogram(_ values: [CGFloat]) -> String {
        let grouped=Dictionary(grouping:values.map { Int($0.rounded()) },by:{$0})
        return grouped.keys.sorted().map { "\($0):\(grouped[$0]!.count)" }.joined(separator:",")
    }

    private struct AuditRow: Codable {
        let page: String
        let language: String
        let appearance: String
        let requestedWidth: Int
        let actualWidth: Int
        let fittingWidth: Int
        let controls: Int
        let overflow: Int
        let overlaps: Int
        let clippedLabels: Int
        let horizontalGaps: [Int]
        let verticalGaps: [Int]
    }

    @MainActor
    private func report(_ page: String, width: CGFloat, appearance: String, language: String, root: NSView) -> AuditRow {
        var m=measure(root)
        func add(_ nested: Metrics) {
            m.controls += nested.controls
            m.overflow += nested.overflow
            m.overlaps += nested.overlaps
            m.truncated += nested.truncated
            m.rowGaps += nested.rowGaps
            m.columnGaps += nested.columnGaps
        }
        if !page.hasPrefix("settings-") {
            // Scroll documents containing forms/cards have their own viewport.
            // Measure the whole laid-out document rather than hiding errors
            // behind a scroll container. Tables/editors intentionally manage
            // their own row or text geometry in dedicated regression tests.
            for scroll in visible(root).compactMap({$0 as? GlassScrollView}) {
                guard let doc=scroll.documentView,
                      !(doc is NSTableView), !(doc is NSTextView), doc.bounds.width>0, doc.bounds.height>0 else {continue}
                if !scroll.hasHorizontalScroller && doc.bounds.width > scroll.contentView.bounds.width+2 {
                    m.overflow += 1
                    print("SPACING_SCROLL_OVERFLOW doc=\(type(of:doc)) width=\(doc.bounds.width) viewport=\(scroll.contentView.bounds.width)")
                }
                add(measure(doc))
            }
        }
        DesignSystemComplianceAudit.record(root,context:"matrix-\(page)-\(language)-\(appearance)-\(Int(width))")
        print("SPACING_AUDIT page=\(page) lang=\(language) appearance=\(appearance) width=\(Int(width)) actual=\(Int(root.bounds.width.rounded())) fit=\(Int(ceil(root.fittingSize.width))) controls=\(m.controls) overflow=\(m.overflow) overlaps=\(m.overlaps) clippedLabels=\(m.truncated) hGaps=\(histogram(m.columnGaps)) vGaps=\(histogram(m.rowGaps))")
        return AuditRow(page:page,language:language,appearance:appearance,requestedWidth:Int(width),
                        actualWidth:Int(root.bounds.width.rounded()),fittingWidth:Int(ceil(root.fittingSize.width)),
                        controls:m.controls,overflow:m.overflow,overlaps:m.overlaps,clippedLabels:m.truncated,
                        horizontalGaps:m.columnGaps.map{Int($0.rounded())},verticalGaps:m.rowGaps.map{Int($0.rounded())})
    }

    static func representativeStatusSnapshot() -> SystemTelemetrySnapshot {
        let history=(0..<24).map { Double(($0*11)%81) }
        var list: [SystemProcessUsage] = []
        for i in 0..<12 {
            let pid = Int32(200_000 + i)
            let cpu = Double(i * 7)
            let bytes = Int64(30 + i * 15) * 1_048_576
            let item = SystemProcessUsage(pid: pid, name: "fixture process \(i)",
                                          executablePath: "/__FinderX_Fixture__/Process", cpuPercent: cpu, memoryBytes: bytes)
            list.append(item)
        }
        return SystemTelemetrySnapshot(
            chipModel:"Apple M4 Pro",osVersionString:"macOS 27.3.1",cpuCoreCount:14,
            healthScore:63,healthLabel:L("偏高","Elevated"),healthHint:L("CPU 负载偏高","Elevated CPU load"),
            cpuPercent:100,cpuUserPercent:83,cpuSystemPercent:17,perCoreCPUUsage:Array(repeating:100,count:14),cpuHistory:history,
            gpuPercent:53,gpuTempCelsius:68,gpuHistory:history,
            memoryUsedBytes:38_490_000_000,memoryTotalBytes:48_000_000_000,
            memoryAppBytes:25_000_000_000,memoryWiredBytes:8_000_000_000,memoryCompressedBytes:5_000_000_000,
            memoryFraction:0.80,memoryPressure:.normal,memoryHistory:history,swapUsedBytes:15_740_000_000,swapTotalBytes:20_000_000_000,
            diskAvailableBytes:138_030_000_000,diskTotalBytes:994_660_000_000,diskUsedFraction:0.86,
            diskReadBytesPerSec:2_700_000,diskWriteBytesPerSec:4_900_000,diskHealth:nil,networkType:"Wi-Fi",
            netDownBytesPerSec:35_000,netUpBytesPerSec:303_200,netHistory:history,
            cpuTempCelsius:92,fanRPM:5165,fanMinRPM:1200,fanMaxRPM:6000,fanPercent:80,fanCount:1,fans:[],
            fanControlMode:.auto,fanTargetPercent:nil,fanControlAuthRequired:false,fanHelperInstalled:false,fanControlStatusMessage:nil,
            thermalState:.nominal,batteryPercent:100,isCharging:true,isExternalPowerConnected:true,batteryCycleCount:36,
            batteryHealthPercent:97,batteryPowerWatts:7.5,adapterWatts:140,systemPowerWatts:65.9,loadAverage1m:60.90,
            uptimeSeconds:302_400,totalProcessCount:list.count,topCPUProcesses:list,topMemoryProcesses:list,allProcesses:list)
    }

    @MainActor
    func testOverallSpacingMatrixOnNativeMaintenanceAndSettingsViews() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPACING_AUDIT"] == "1" else {
            throw XCTSkip("Opt-in actual AppKit view geometry audit, no visible user windows or system mutations")
        }
        _=NSApplication.shared
        let defaults=UserDefaults.standard, domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        defer { defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain) }
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let captureDir=ProcessInfo.processInfo.environment["FINDERX_SPACING_CAPTURE_DIR"].map { URL(fileURLWithPath:$0,isDirectory:true) }
        if let captureDir { try FileManager.default.createDirectory(at:captureDir,withIntermediateDirectories:true) }
        let appearances:[NSAppearance.Name]=[.aqua,.darkAqua]
        let pages=["status","junk","space","uninstaller","leftovers","startup","widgets","agents","presence"]
        var rows: [AuditRow] = []
        for language in AppLanguage.allCases {
            for (index,page) in pages.enumerated() {
                var overrides=original
                overrides[AppSettingsKey.language.storageKey]=language.rawValue
                overrides[AppSettingsKey.backgroundMaterial.storageKey]=AppBackgroundMaterial.liquidGlass.rawValue
                overrides[AppSettingsKey.presenceEnabled.storageKey]=false
                overrides["FinderX.SpaceCleanupSectionIndex"]=index
                defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
                let controller=SpaceCleanupTabViewController(initialURL:root)
                let window=NSWindow(contentViewController:controller)
                window.isReleasedWhenClosed=false
                defer {controller.stopAllScans();window.orderOut(nil);window.close()}
                let view=controller.view
                let status=visible(view).compactMap { $0 as? SystemStatusDashboardView }.first
                status?.renderMotionFixture(Self.representativeStatusSnapshot())
                for appearance in appearances {
                    window.appearance=NSAppearance(named:appearance)
                    for width:CGFloat in [652,862,1299] {
                        window.setContentSize(NSSize(width:width,height:820))
                        for _ in 0..<3 {
                            window.contentView?.layoutSubtreeIfNeeded()
                            controller.viewDidLayout()
                            window.contentView?.layoutSubtreeIfNeeded()
                        }
                        rows.append(report(page,width:width,appearance:appearance.rawValue,language:language.rawValue,root:view))
                        XCTAssertEqual(view.bounds.width,width,accuracy:1,"Actual page width: \(page) \(language.rawValue) \(appearance.rawValue)")
                        if let status {
                            let cards=status.metricCardsForLayoutFixture
                            let widths=cards.map { Int($0.bounds.width.rounded()) }.sorted()
                            let grid=measure(status.metricGridForLayoutFixture)
                            let availableHeight=status.bounds.height
                            let gridHeight=status.metricGridForLayoutFixture.bounds.height
                            let expectedViewport=min(gridHeight,max(0,availableHeight-176-LiquidGlassTokens.Spacing.related))
                            XCTAssertEqual(status.metricScrollForLayoutFixture.contentView.bounds.height,expectedViewport,accuracy:1,
                                           "Metric viewport must not collapse when the real tab lays out: \(language.rawValue) \(appearance.rawValue) \(width)")
                            XCTAssertGreaterThanOrEqual(status.processCardForLayoutFixture.bounds.height,175,"Process pane must remain usable")
                            XCTAssertEqual(grid.truncated,0,"Synthetic primary and secondary metric fields must be readable")
                            print("SPACING_STATUS_CARDS lang=\(language.rawValue) appearance=\(appearance.rawValue) width=\(Int(width)) cards=\(cards.count) widths=\(widths) columns=\(status.metricColumnsForLayoutFixture) clipped=\(grid.truncated) viewport=\(Int(status.metricScrollForLayoutFixture.contentView.bounds.height)) gridHeight=\(Int(status.metricGridForLayoutFixture.bounds.height)) tableHeight=\(Int(status.processCardForLayoutFixture.bounds.height))")
                        }
                        if language == .zhHans, (page=="status" || page=="space"), (width==652 || width==1299), let captureDir,
                           let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                            view.cacheDisplay(in:view.bounds,to:rep)
                            if let png=rep.representation(using:.png,properties:[:]) {
                                try png.write(to:captureDir.appendingPathComponent("\(page)-\(Int(width))-\(appearance.rawValue).png"))
                            }
                        }
                    }
                }
            }
            let settings=SettingsWindowController()
            let window=try XCTUnwrap(settings.window)
            defer {window.orderOut(nil)}
            let nav=try XCTUnwrap(window.contentViewController as? SettingsNavigationController)
            for appearance in appearances {
                window.appearance=NSAppearance(named:appearance)
                for width:CGFloat in [780,900,1080] {
                    window.setContentSize(NSSize(width:width,height:680))
                    for route in SettingsRoute.allCases {
                        nav.selectPage(route,animated:false)
                        window.contentView?.layoutSubtreeIfNeeded()
                        nav.view.layoutSubtreeIfNeeded()
                        let scroll=try XCTUnwrap(nav.scroll(for:route))
                        let doc=try XCTUnwrap(scroll.documentView)
                        rows.append(report("settings-"+route.rawValue,width:width,appearance:appearance.rawValue,language:language.rawValue,root:doc))
                    }
                }
            }
        }
        XCTAssertEqual(rows.count,2*9*2*3 + 2*SettingsRoute.allCases.count*2*3)
        if let captureDir {
            let encoder=JSONEncoder()
            encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
            try encoder.encode(rows).write(to:captureDir.appendingPathComponent("geometry.json"),options:.atomic)
        }
        print("SPACING_AUDIT_TOTAL cases=\(rows.count)")
    }
}
#endif

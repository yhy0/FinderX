import AppKit
import XCTest
@testable import FinderX

#if DEBUG
/// Record actual laid-out table/outline columns, not their preferred widths.
/// Scroll documents deliberately exceed their viewport vertically; column
/// geometry is measured against the actual horizontal clip.
@MainActor
enum TableLayoutAudit {
    struct Sample: Codable {
        var ids: [String]
        var widths: [CGFloat]
        var available: CGFloat
        var end: CGFloat
        var blank: CGFloat
        var overflow: CGFloat
        var horizontal: Bool
        var rows: Int
        var titleCount: Int
        var inspectedValues: Int
        var truncatedValues: Int
        var missingFullValues: Int
        var findings: [String]
    }

    static func samples(_ root: NSView, auditData: Bool = false) -> [Sample] {
        var result: [Sample] = []
        func walk(_ view: NSView) {
            guard !view.isHiddenOrHasHiddenAncestor else { return }
            if let scroll = view as? NSScrollView,
               let table = scroll.documentView as? NSTableView {
                let available = scroll.contentView.bounds.width
                guard available > 0 else { return }
                let visible = table.tableColumns.enumerated().filter { !$0.element.isHidden }
                guard !visible.isEmpty else { return }
                let end = visible.map { table.rect(ofColumn: $0.offset).maxX }.max() ?? 0
                var inspected=0,truncated=0,missing=0
                var findings:[String]=[]
                if auditData, table.numberOfRows>0 {
                    // Sample rows actually mounted by the native table.
                    // Deliberately don't traverse potentially thousands of
                    // unloaded rows or trigger data retrieval for real apps.
                    let visibleRows=table.rows(in:scroll.documentVisibleRect)
                    let lastVisible = visibleRows.location == NSNotFound ? 0 : min(table.numberOfRows-1,max(0,visibleRows.location + max(0,visibleRows.length-1)))
                    let rows = Array(Set([0,lastVisible])).sorted()
                    for row in rows where row>=0 && row<table.numberOfRows {
                        for col in visible {
                            guard let cell=table.view(atColumn:col.offset,row:row,makeIfNecessary:true) else{continue}
                            cell.layoutSubtreeIfNeeded()
                            func inspect(_ v:NSView, tooltip:String?) {
                                guard !v.isHiddenOrHasHiddenAncestor else{return}
                                let hint=v.toolTip ?? tooltip
                                if let label=v as? NSTextField,!label.isEditable,!label.stringValue.isEmpty,
                                   label.cell?.wraps != true,label.bounds.width>0 {
                                    inspected += 1
                                    if label.intrinsicContentSize.width > label.bounds.width+8 {
                                        truncated += 1
                                        // A prompt preview flattens newlines to spaces while
                                        // its tooltip preserves the original multiline text.
                                        // Compare whitespace-normalized text, not formatting.
                                        func normalized(_ value:String)->String {
                                            value.split(whereSeparator:{ $0.isWhitespace }).joined(separator:" ")
                                        }
                                        if !(hint.map{normalized($0).contains(normalized(label.stringValue))} ?? false) {
                                            missing += 1
                                            if findings.count<8{findings.append("\(col.element.identifier.rawValue): \(label.stringValue.prefix(80))")}
                                        }
                                    }
                                }
                                v.subviews.forEach{inspect($0,tooltip:hint)}
                            }
                            inspect(cell,tooltip:nil)
                        }
                    }
                }
                result.append(Sample(ids: visible.map { $0.element.identifier.rawValue },
                                     widths: visible.map { $0.element.width },
                                     available: available, end: end, blank: max(0,available-end),
                                     overflow: max(0,end-available),
                                     horizontal: scroll.hasHorizontalScroller, rows: table.numberOfRows,
                                     titleCount: visible.filter { !$0.element.title.isEmpty }.count,
                                     inspectedValues:inspected,truncatedValues:truncated,missingFullValues:missing,findings:findings))
                return
            }
            view.subviews.forEach(walk)
        }
        walk(root)
        return result
    }

    static func record(_ root: NSView, context: String) {
        let samples = samples(root,auditData:true)
        guard !samples.isEmpty else { return }
        for s in samples {
            XCTAssertLessThanOrEqual(s.blank,12, "\(context) \(s.ids) unused trailing viewport")
            if !s.horizontal {
                XCTAssertLessThanOrEqual(s.overflow,2, "\(context) \(s.ids) columns inaccessible")
            }
            XCTAssertEqual(s.missingFullValues,0,"\(context) truncated data requires full tooltip: \(s.findings)")
            print("TABLE_GEOMETRY context=\(context) ids=\(s.ids.joined(separator:",")) viewport=\(s.available) end=\(s.end) blank=\(s.blank) overflow=\(s.overflow) horizontal=\(s.horizontal) rows=\(s.rows) widths=\(s.widths)")
        }
        if let path = ProcessInfo.processInfo.environment["FINDERX_DESIGN_COMPLIANCE_DIR"] {
            let dir=URL(fileURLWithPath:path).appendingPathComponent("tables",isDirectory:true)
            do {
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                let filename=context.replacingOccurrences(of:"[^a-zA-Z0-9_.-]+",with:"-",options:.regularExpression)
                try JSONEncoder().encode(samples).write(to:dir.appendingPathComponent(String(filename.prefix(180))+".json"),options:.atomic)
            } catch { XCTFail("Table audit artifact: \(error)") }
        }
    }
}

final class TableLayoutAuditTests: XCTestCase {
    @MainActor
    func testAppUninstallerRealColumnsAcrossSplitAndWindowResize() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-table-fixture-"+UUID().uuidString)
        let bundle = root.appendingPathComponent("Synthetic.app")
        let items = [AppAssociatedItem(url:bundle,category:.appBundle,bytes:1_760_000_000,modified:nil,isDirectory:true)]
            + AppAssociatedItem.Category.allCases.filter { $0 != .appBundle }.enumerated().map { index,category in
                AppAssociatedItem(url:root.appendingPathComponent("Related-long-synthetic-folder-name-\(index)"),category:category,bytes:Int64((index+1)*10_000_000),modified:nil,isDirectory:true)
            }
        let app = InstalledAppInfo(url:bundle,name:"Synthetic App",bundleID:"invalid.fixture",version:"1.0",modified:nil,appBytes:1_760_000_000,associatedItems:items)
        let view = AppUninstallerView(frame:NSRect(x:0,y:0,width:1380,height:700))
        let win = NSWindow(contentRect:view.bounds,styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        win.isReleasedWhenClosed=false
        win.contentView=view
        defer {view.stopScan();win.close()}
        view.installTableLayoutFixture([app])
        func descendants(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(descendants)}
        let split=try XCTUnwrap(descendants(view).compactMap{$0 as? NSSplitView}.first)
        for (wi,width) in [CGFloat(1380),1000,620,1380].enumerated() {
            win.setContentSize(NSSize(width:width,height:700))
            view.layoutSubtreeIfNeeded()
            for (fi,fraction) in [CGFloat(0.36),0.5,0.65,0.36].enumerated() {
                let left = max(200,min(width-300,floor(width*fraction)))
                split.setPosition(left,ofDividerAt:0)
                for _ in 0..<3 {view.layoutSubtreeIfNeeded()}
                let context="uninstaller width=\(width) split=\(left)"
                let samples = TableLayoutAudit.samples(view)
                XCTAssertEqual(samples.count,2,context)
                TableLayoutAudit.record(view,context:context+"-cycle-\(wi)-\(fi)")
                for s in samples {
                    print("UNINSTALL_TABLE \(context) ids=\(s.ids) widths=\(s.widths) clip=\(s.available) blank=\(s.blank) overflow=\(s.overflow)")
                    XCTAssertLessThanOrEqual(s.blank,12,context+" trailing empty area")
                    XCTAssertLessThanOrEqual(s.overflow,2,context+" essential trailing column")
                    XCTAssertGreaterThan(s.rows,0,context)
                }
            }
        }
    }

    @MainActor
    private func descendants(_ root:NSView)->[NSView] { [root]+root.subviews.flatMap(descendants) }

    @MainActor
    private func auditLoaded(_ view:NSView, name:String, widths:[CGFloat]=[620,830,1267,620]) throws {
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:1267,height:700),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        win.isReleasedWhenClosed=false;win.contentView=view
        defer {win.orderOut(nil);win.close()}
        for appearance:NSAppearance.Name in [.aqua,.darkAqua] {
            win.appearance=NSAppearance(named:appearance)
            for (i,width) in widths.enumerated() {
                win.setContentSize(NSSize(width:width,height:700))
                for _ in 0..<3 {view.layoutSubtreeIfNeeded()}
                let context="loaded-\(name)-\(appearance.rawValue)-\(width)-\(i)"
                let samples=TableLayoutAudit.samples(view)
                XCTAssertFalse(samples.isEmpty,context)
                for s in samples {XCTAssertGreaterThan(s.rows,0,context+" "+s.ids.joined(separator:","))}
                TableLayoutAudit.record(view,context:context)
                // The trailing control/size column must actually be in
                // the clip, not merely configured in the model.
                for table in descendants(view).compactMap({$0 as? NSTableView}) where !table.isHiddenOrHasHiddenAncestor && table.numberOfRows>0 {
                    let cols=table.tableColumns.enumerated().filter{!$0.element.isHidden}
                    guard let last=cols.last,let scroll=table.enclosingScrollView else{continue}
                    if !scroll.hasHorizontalScroller {
                        XCTAssertLessThanOrEqual(table.rect(ofColumn:last.offset).maxX,scroll.contentView.bounds.width+2,context)
                        XCTAssertNotNil(table.view(atColumn:last.offset,row:0,makeIfNecessary:true),context)
                    }
                }
            }
        }
    }

    @MainActor
    func testStartupSelectionIdentityAndHiddenScopeAcrossFilterResizeAndCancel() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-startup-selection-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func item(_ suffix: String) throws -> StartupItem {
            let url = root.appendingPathComponent("fixture-\(suffix).plist")
            try Data("disposable".utf8).write(to: url)
            return StartupItem(id: suffix, label: "invalid.fixture.\(suffix)",
                displayName: "Synthetic service \(suffix)", scope: .userAgent, itemURL: url,
                hostAppURL: nil, executablePath: nil, commandSummary: "fixture", triggerSummary: "fixture",
                modificationDate: nil, state: .configured, fileIdentity: try XCTUnwrap(StartupFileIdentity.read(url)))
        }
        let a = try item("alpha"), b = try item("beta")
        let view = StartupItemsView(frame: NSRect(x: 0, y: 0, width: 1267, height: 700))
        let win = NSWindow(contentRect: view.bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = view
        defer {
            if let sheet = win.attachedSheet { win.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
            win.orderOut(nil); win.close()
        }
        view.installTableLayoutFixture([a, b])
        view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTableView }.first)
        let index = table.column(withIdentifier: NSUserInterfaceItemIdentifier("check"))
        func checkbox(_ row: Int) throws -> NSButton {
            let cell = try XCTUnwrap(table.view(atColumn: index, row: row, makeIfNecessary: true))
            return try XCTUnwrap(descendants(cell).compactMap { $0 as? NSButton }.first)
        }
        let trash = try XCTUnwrap(descendants(view).compactMap { $0 as? NSButton }.first {
            $0.title == L("移到废纸篓", "Move to Trash")
        })
        let first = try checkbox(0)
        XCTAssertTrue(first.isEnabled)
        first.performClick(nil)
        XCTAssertEqual(first.state, .on)
        XCTAssertTrue(trash.isEnabled)
        view.applySearchFilter("beta")
        XCTAssertEqual(table.numberOfRows, 1)
        for width: CGFloat in [620, 830, 1267] {
            win.setContentSize(NSSize(width: width, height: 700))
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(try checkbox(0).state, .off, "Reused row must not inherit another item's check")
            let summary = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTextField }.first {
                $0.stringValue.contains(L("隐藏 1", "1 hidden"))
            })
            XCTAssertTrue(summary.toolTip?.contains(L("清理仍包含", "remain selected for cleanup")) == true)
            XCTAssertGreaterThan(summary.bounds.width, 0)
        }
        XCTAssertTrue(trash.isEnabled)
        trash.performClick(nil)
        let sheet = try XCTUnwrap(win.attachedSheet)
        let contents = descendants(try XCTUnwrap(sheet.contentView)).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "\n")
        XCTAssertTrue(contents.contains(a.label), contents)
        XCTAssertFalse(contents.contains(b.label), contents)
        XCTAssertTrue(contents.contains(L("被当前筛选隐藏", "hidden by the current filter")), contents)
        win.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.itemURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.itemURL.path))
        view.applySearchFilter("")
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(try checkbox(0).state, .on)
        XCTAssertEqual(try checkbox(1).state, .off)
    }

    @MainActor
    func testAllLoadedMaintenanceTablesAtWideNarrowAndRecovery() throws {
        _=NSApplication.shared
        let defaults=UserDefaults.standard, domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-TableData-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        for language in AppLanguage.allCases {
            var overrides=original;overrides[AppSettingsKey.language.storageKey]=language.rawValue
            overrides[AppSettingsKey.presenceEnabled.storageKey]=false
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
            let junk=JunkCleanupView(frame:NSRect(x:0,y:0,width:1267,height:700))
            let junkItems=(0..<12).map { i in
                JunkItem(id:"fixture-\(i)",category:.developerCaches,name:"Long synthetic cache \(i)",detail:"Synthetic",url:root.appendingPathComponent("cache-\(i)"),bytes:Int64(i+1)*1_000_000_000,fileCount:12,safety:.safe,defaultSelected:true,emptiesContentsDirectly:false,modified:nil)
            }
            junk.installCLIPreviewFixture(junkItems)
            try auditLoaded(junk,name:"junk-\(language.rawValue)")
            XCTAssertEqual(junk.testCLISelectedIDs,Set(junkItems.map(\.id)))
            let orphan=OrphanLeftoversView(frame:.zero)
            orphan.installTableLayoutFixture((0..<12).map { i in
                OrphanLeftoverItem(url:root.appendingPathComponent("orphan-\(i)"),name:"Long synthetic leftover \(i)",group:i%2==0 ? .library:.homeHidden,locationLabel:"Synthetic Folder / Long Path",bytes:Int64(i+1)*1_000_000_000,modified:Date(timeIntervalSince1970:1_700_000_000),isDirectory:true,isSafeAutoSelect:false)
            })
            try auditLoaded(orphan,name:"orphan-\(language.rawValue)")
            let startup=StartupItemsView(frame:.zero)
            startup.installTableLayoutFixture((0..<12).map { i in
                StartupItem(id:"startup-\(i)",label:"com.fixture.service.long.\(i)",displayName:"Synthetic service \(i)",scope:.userAgent,itemURL:root.appendingPathComponent("fixture-\(i).plist"),hostAppURL:nil,executablePath:nil,commandSummary:"/synthetic/executable --long-argument=fixture",triggerSummary:"Run at load with a long synthetic trigger",modificationDate:nil,state:.configured)
            })
            try auditLoaded(startup,name:"startup-\(language.rawValue)",widths:[620,740,830,1267,620])
            let status=SystemStatusDashboardView(frame:.zero)
            let snapshot=OverallSpacingAuditTests.representativeStatusSnapshot()
            status.renderMotionFixture(snapshot)
            try auditLoaded(status,name:"processes-\(language.rawValue)")
            status.renderTableMotionFixture(ports:(0..<12).map { i in
                ListeningPortEntry(id:"port-\(i)",port:8000+i,protocolName:"TCP",bindAddress:"fe80::1234:5678:90ab:cdef",endpointDisplay:"[fe80::1234:5678:90ab:cdef]:\(8000+i)",pid:200_000+Int32(i),processName:"Synthetic listener \(i)",userName:"fixture",executablePath:"/synthetic/executable",revealURL:root,isSystemCritical:false)
            })
            try auditLoaded(status,name:"ports-\(language.rawValue)")
            status.renderMotionFixture(snapshot)
            status.setTableModeForLayoutFixture(2)
            try auditLoaded(status,name:"developer-\(language.rawValue)")
            status.stopMonitoring()
            let agentRoot=FileManager.default.temporaryDirectory.appendingPathComponent("FinderXAgentHubExpandedFixture-"+UUID().uuidString)
            let agent=try AgentHubView.makePerformanceFixture(root:agentRoot)
            defer{try? FileManager.default.removeItem(at:agentRoot)}
            for mode in [1,2,3,4,0] {
                agent.performanceSwitchTab(mode)
                let deadline=Date().addingTimeInterval(5)
                while agent.performanceState.rows == 0 && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
                try auditLoaded(agent,name:"agent-\(language.rawValue)-mode\(mode)")
            }
            agent.performanceDispose()
        }
    }

    @MainActor
    func testSpaceAndDirectoryDiffUseRealDisposableRows() throws {
        _=NSApplication.shared
        let defaults=UserDefaults.standard, domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var overrides=original;overrides["FinderX.SpaceCleanupSectionIndex"]=2
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-TableCompare-"+UUID().uuidString)
        let left=root.appendingPathComponent("left"),right=root.appendingPathComponent("right")
        for folder in [left,right] {try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}
        defer{try? FileManager.default.removeItem(at:root)}
        for i in 0..<10 {
            let name="Long synthetic comparison name \(i).txt"
            try Data("left".utf8).write(to:left.appendingPathComponent(name))
            try Data("right-difference".utf8).write(to:right.appendingPathComponent(name))
        }
        let duplicate=Data(repeating:0x5a,count:16*1024)
        try duplicate.write(to:left.appendingPathComponent("duplicate-a.bin"))
        try duplicate.write(to:left.appendingPathComponent("duplicate-b.bin"))
        let oldInstaller=left.appendingPathComponent("old-synthetic.dmg")
        try Data(repeating:0x61,count:8*1024).write(to:oldInstaller)
        try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-365*86400)],ofItemAtPath:oldInstaller.path)
        let project=left.appendingPathComponent("project")
        let dependencies=project.appendingPathComponent("node_modules")
        try FileManager.default.createDirectory(at:dependencies,withIntermediateDirectories:true)
        try Data("{}".utf8).write(to:project.appendingPathComponent("package.json"))
        try Data(repeating:0x62,count:8*1024).write(to:dependencies.appendingPathComponent("fixture.js"))
        let page=SpaceCleanupTabViewController(initialURL:left,duplicatePolicy:DuplicateSpacePolicy(home:root))
        let window=NSWindow(contentViewController:page);window.isReleasedWhenClosed=false
        defer{page.setTabActive(false);page.stopAllScans();window.close()}
        page.setTabActive(true)
        let scan=try XCTUnwrap(descendants(page.view).compactMap{$0 as? NSButton}.first{$0.title == L("开始分析空间","Start Space Analysis")})
        scan.performClick(nil)
        let deadline=Date().addingTimeInterval(8)
        func spaceTable()->NSTableView? { descendants(page.view).compactMap{$0 as? NSTableView}.first }
        while ((spaceTable()?.numberOfRows ?? 0)==0 || !page.tableLayoutScanReady) && Date()<deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            page.view.layoutSubtreeIfNeeded();page.viewDidLayout()
        }
        let table=try XCTUnwrap(spaceTable())
        XCTAssertGreaterThan(table.numberOfRows,0,"real disposable scan")
        XCTAssertTrue(page.tableLayoutScanReady)
        let diff=DirectoryDiffTabViewController(leftURL:left,rightURL:right)
        let diffWindow=NSWindow(contentViewController:diff);diffWindow.isReleasedWhenClosed=false
        defer{diff.stopComparison(silent:true);diffWindow.close()}
        diff.runComparison()
        let diffTable=try XCTUnwrap(descendants(diff.view).compactMap{$0 as? NSTableView}.first)
        let diffDeadline=Date().addingTimeInterval(8)
        while diffTable.numberOfRows==0 && Date()<diffDeadline{RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        XCTAssertGreaterThan(diffTable.numberOfRows,0,"real disposable directory comparison")
        for (name,win,vc) in [("space",window,page as NSViewController),("directoryDiff",diffWindow,diff as NSViewController)] {
            for mode in (name=="space" ? Array(0..<6):[0]) {
                if name=="space"{page.setCategoryForTableLayoutFixture(mode)}
                for (i,width) in [CGFloat(652),862,1299,652].enumerated() {
                    win.setContentSize(NSSize(width:width,height:700))
                    for _ in 0..<4 {vc.view.layoutSubtreeIfNeeded();vc.viewDidLayout()}
                    let samples=TableLayoutAudit.samples(vc.view)
                    XCTAssertFalse(samples.isEmpty,name)
                    TableLayoutAudit.record(vc.view,context:"loaded-\(name)-mode\(mode)-\(i)-\(width)")
                }
            }
        }
    }

    @MainActor
    func testDesktopWidgetTablesKeepNumericColumnVisible() throws {
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-WidgetTable-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let itemURL=root.appendingPathComponent("A long synthetic file name.txt")
        try Data("fixture".utf8).write(to:itemURL)
        let item=try XCTUnwrap(FileItem(url:itemURL))
        let box=DesktopBoxWidgetPanel(tableLayoutFixture:[item],directory:root)
        let process=SystemMonitorWidgetPanel.processTableLayoutFixture(OverallSpacingAuditTests.representativeStatusSnapshot())
        defer{box.close();process.close()}
        for (name,window) in [("box",box as NSPanel),("processWidget",process)] {
            let content=try XCTUnwrap(window.contentView)
            for appearance:NSAppearance.Name in [.aqua,.darkAqua] {
                window.appearance=NSAppearance(named:appearance)
                for _ in 0..<3{content.layoutSubtreeIfNeeded()}
                let samples=TableLayoutAudit.samples(content)
                XCTAssertFalse(samples.isEmpty,name)
                for sample in samples{XCTAssertGreaterThan(sample.rows,0,name)}
                TableLayoutAudit.record(content,context:"loaded-\(name)-\(appearance.rawValue)")
            }
        }
    }


    @MainActor
    func testShelfTableKeepsOneColumnAcrossPanelResize() throws {
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-ShelfTable-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let service=try XCTUnwrap(FileShelfService.beginPerformanceFixture(root:root,tableLayoutOnly:true))
        defer{FileShelfService.endPerformanceFixture(service)}
        let shelf=try XCTUnwrap(FileShelfController.beginPerformanceFixture(tableLayoutOnly:true))
        defer{FileShelfController.endPerformanceFixture(shelf)}
        let urls=try (0..<6).map { i -> URL in
            let url=root.appendingPathComponent("Synthetic long shelf file \(i).txt")
            try Data("fixture".utf8).write(to:url);return url
        }
        XCTAssertEqual(service.add(urls:urls),6)
        let win=try XCTUnwrap(shelf.tableLayoutFixtureWindow())
        let view=try XCTUnwrap(win.contentView)
        for (i,width) in [CGFloat(286),324,520,286].enumerated() {
            win.setContentSize(NSSize(width:width,height:392))
            for _ in 0..<3{view.layoutSubtreeIfNeeded()}
            let samples=TableLayoutAudit.samples(view)
            XCTAssertEqual(samples.first?.ids,["shelfItem"])
            XCTAssertEqual(samples.first?.rows,6)
            TableLayoutAudit.record(view,context:"loaded-shelf-\(i)-\(width)")
        }
    }

}
#endif

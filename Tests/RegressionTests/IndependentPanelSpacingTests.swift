import AppKit
import XCTest
@testable import FinderX

#if DEBUG
final class IndependentPanelSpacingTests: XCTestCase {
    @MainActor private func flatten(_ view: NSView) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        if view is NSScrollView { return [view] }
        return [view] + view.subviews.flatMap(flatten)
    }

    @MainActor private func audit(_ window: NSWindow, name: String) {
        guard let root = window.contentView else { XCTFail("Missing content"); return }
        for _ in 0..<3 { root.layoutSubtreeIfNeeded() }
        let all = flatten(root)
        if name.hasPrefix("maintenance"),
           let scroll = all.compactMap({$0 as? NSScrollView}).first,
           let table = scroll.documentView as? NSTableView {
            scroll.tile()
            XCTAssertLessThanOrEqual(table.tableColumns[0].width,scroll.contentView.bounds.width+2,"Run/Audit actions must remain inside the viewport")
            let visible = table.rows(in:table.visibleRect)
            for row in visible.location..<NSMaxRange(visible) where row>=0 && row<table.numberOfRows {
                if let cell = table.view(atColumn:0,row:row,makeIfNecessary:true) {
                    cell.layoutSubtreeIfNeeded()
                    for button in flatten(cell).compactMap({$0 as? NSButton}) where !button.title.isEmpty {
                        XCTAssertLessThanOrEqual(button.convert(button.bounds,to:table).maxX, scroll.contentView.bounds.maxX+2, "Maintenance action outside visible width")
                    }
                }
            }
        }

        let buttons = all.compactMap { $0 as? NSButton }.filter { !$0.title.isEmpty && $0.bounds.width > 0 && $0.bounds.height > 0 }
        DesignSystemComplianceAudit.record(root,context:"panel-\(name)")
        print("PANEL_MATRIX \(name) \(root.bounds.size) buttons=\(buttons.map(\.title))")
        if name.hasPrefix("lock"),
           let scroll = all.compactMap({$0 as? NSScrollView}).first,
           let table = scroll.documentView as? NSTableView {
            scroll.tile()
            let totalColumns = table.tableColumns.reduce(CGFloat(0)) {$0 + $1.width}
            XCTAssertLessThanOrEqual(totalColumns + table.intercellSpacing.width * CGFloat(table.tableColumns.count),scroll.contentView.bounds.width+2,"File lock actions must remain inside the viewport")
            if table.numberOfRows > 0, let cell = table.view(atColumn:3,row:0,makeIfNecessary:true) {
                cell.layoutSubtreeIfNeeded()
                let actions = flatten(cell).compactMap {$0 as? NSButton}
                XCTAssertEqual(actions.count,2)
                for button in actions {
                    XCTAssertLessThanOrEqual(button.convert(button.bounds,to:table).maxX, scroll.contentView.bounds.maxX+2, "Lock action outside visible width")
                }
            }
        }
        if let path = ProcessInfo.processInfo.environment["FINDERX_MODAL_CAPTURE_DIR"] {
            let dir = URL(fileURLWithPath:path,isDirectory:true)
            try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            if let rep=root.bitmapImageRepForCachingDisplay(in:root.bounds) {
                root.cacheDisplay(in:root.bounds,to:rep)
                let safe = name.replacingOccurrences(of:"[^a-zA-Z0-9_.-]+",with:"-",options:.regularExpression)
                try? rep.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent("panel-"+safe+".png"))
            }
        }
        for button in buttons {
            let frame = button.convert(button.bounds, to: root)
            XCTAssertGreaterThanOrEqual(frame.minX, -3, "\(name): \(button.title) \(frame)")
            XCTAssertLessThanOrEqual(frame.maxX, root.bounds.width+3, "\(name): \(button.title) \(frame)")
            XCTAssertGreaterThanOrEqual(frame.minY, -3, "\(name): \(button.title) \(frame)")
            XCTAssertLessThanOrEqual(frame.maxY, root.bounds.height+3, "\(name): \(button.title) \(frame)")
            // The production breadcrumb deliberately compresses path
            // segments. Preserve the full path tooltip instead of imposing
            // a full-name width on a window with a narrow file browser.
            var ancestor = button.superview
            while ancestor != nil && !(ancestor is BreadcrumbBarView) { ancestor = ancestor?.superview }
            if ancestor is BreadcrumbBarView, let tooltip = button.toolTip, tooltip.hasPrefix("/") {
                XCTAssertFalse(tooltip.isEmpty)
            } else {
                XCTAssertGreaterThanOrEqual(button.bounds.width+8, button.intrinsicContentSize.width, "\(name) clipped \(button.title)")
            }
        }
        for stack in all.compactMap({ $0 as? NSStackView }) {
            let frames = stack.arrangedSubviews.filter { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width>0 && $0.bounds.height>0 && !(type(of:$0) == NSView.self && $0.subviews.isEmpty) }.map { $0.convert($0.bounds, to:stack) }.sorted { stack.orientation == .horizontal ? $0.minX < $1.minX : $0.minY < $1.minY }
            for (a,b) in zip(frames,frames.dropFirst()) {
                let gap = stack.orientation == .horizontal ? b.minX-a.maxX : b.minY-a.maxY
                XCTAssertGreaterThanOrEqual(gap,-2,"\(name): arranged overlap \(a) \(b)")
            }
        }
    }

    @MainActor private func runSizes(_ window:NSWindow, name:String, sizes:[NSSize], appearance:NSAppearance.Name) {
        window.appearance=NSAppearance(named:appearance)
        for size in sizes {
            window.setContentSize(size)
            audit(window,name:"\(name) \(appearance.rawValue) requested \(size)")
            XCTAssertEqual(window.contentView!.bounds.width,size.width,accuracy:2,"\(name) forced width")
            XCTAssertEqual(window.contentView!.bounds.height,size.height,accuracy:3,"\(name) forced height")
        }
        if let short = sizes.first, window.styleMask.contains(.resizable) {
            window.setContentSize(short)
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(window.contentView!.bounds.height, short.height, accuracy: 3, "\(name) must shrink again")
            audit(window,name:"\(name) \(appearance.rawValue) requested \(short)")
        }
    }

    @MainActor
    func testIndependentPanelsNativeWidthMatrix() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName:domain)
        defer { defaults.removeVolatileDomain(forName:domain); defaults.setVolatileDomain(original,forName:domain) }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-layout-fixture-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:target,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:target) }
        for language in AppLanguage.allCases {
            var overrides=original
            overrides[AppSettingsKey.language.storageKey]=language.rawValue
            overrides[AppSettingsKey.backgroundMaterial.storageKey]=AppBackgroundMaterial.liquidGlass.rawValue
            overrides[AppSettingsKey.presenceEnabled.storageKey]=false
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
            for appearance:NSAppearance.Name in [.aqua,.darkAqua] {
                let maintenance=SystemMaintenanceSheetController()
                let maintenanceWindow=try XCTUnwrap(maintenance.window)
                runSizes(maintenanceWindow,name:"maintenance \(language.rawValue)",sizes:[.init(width:620,height:460),.init(width:720,height:560),.init(width:1000,height:720)],appearance:appearance)
                let lockSizes:[NSSize]=[.init(width:500,height:320),.init(width:580,height:390),.init(width:850,height:620)]
                let holder=FileLockHolder(pid:200_000,processName:"Synthetic process",userName:"fixture",executablePath:"/fixture/executable",openPaths:[target.path],isSystemCritical:false,isCurrentApp:false)
                let targets:[LockInspectionTarget]=[.fileOrFolder(target),.volume(url:target,name:String(repeating:"Long volume name ",count:8))]
                for lockTarget in targets {
                    let controller=FileLockInspectorWindowController.layoutAuditFixture(target:lockTarget)
                    let window=try XCTUnwrap(controller.window)
                    controller.layoutAuditRender(holders:[],scanning:true)
                    runSizes(window,name:"lock scanning \(language.rawValue) volume=\(lockTarget.isVolume)",sizes:lockSizes,appearance:appearance)
                    controller.layoutAuditRender(holders:[holder],scanning:false)
                    runSizes(window,name:"lock result \(language.rawValue) volume=\(lockTarget.isVolume)",sizes:lockSizes,appearance:appearance)
                    window.close()
                }
                maintenanceWindow.close()
                let single=SinglePaneWindowController(directory:target,launchVisibleFrame:NSRect(x:0,y:0,width:1400,height:900))
                let singleWindow=try XCTUnwrap(single.window)
                runSizes(singleWindow,name:"single pane \(language.rawValue)",sizes:[.init(width:640,height:420),.init(width:900,height:600),.init(width:1250,height:800)],appearance:appearance)
                XCTAssertEqual(single.pane.currentDirectory.standardizedFileURL,target.standardizedFileURL)
                singleWindow.close()

                // Fixed-size sheet: both actual production heights, not arbitrary resizing.
                let host=NSWindow(contentRect:NSRect(x:0,y:0,width:840,height:620),styleMask:[.titled],backing:.buffered,defer:false)
                host.isReleasedWhenClosed=false
                let support=CleanupSupportSheetController(hostWindow:host,totalFreedBytes:42_000_000_000,totalCleanupCount:11)
                support.sheetPanel.appearance=NSAppearance(named:appearance)
                audit(support.sheetPanel,name:"support closed \(language.rawValue) \(appearance.rawValue)")
                support.layoutAuditReveal()
                audit(support.sheetPanel,name:"support revealed \(language.rawValue) \(appearance.rawValue)")
                support.sheetPanel.close();host.close()
                for itemName:String? in [String(repeating:language == .en ? "Long file name " : "长文件名称", count:12),nil] {
                    let editor=FinderTagEditor()
                    let (alert,field)=editor.makeAlert(itemName:itemName,count:8,tags:["fixture","test"])
                    alert.window.appearance=NSAppearance(named:appearance)
                    alert.layout()
                    audit(alert.window,name:"tag editor \(language.rawValue) \(appearance.rawValue) multi=\(itemName==nil)")
                    XCTAssertEqual(alert.buttons.count,2)
                    XCTAssertEqual((field.objectValue as? [String])?.count,2)
                    XCTAssertGreaterThanOrEqual(field.frame.width,370)
                    withExtendedLifetime(editor) {}
                }
            }
        }
    }
}
#endif

import AppKit
import XCTest
@testable import FinderX

#if DEBUG
final class DesignSystemComplianceTests: XCTestCase {
    @MainActor private func descendants(_ view: NSView) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor else {return []}
        return [view]+view.subviews.flatMap(descendants)
    }

    @MainActor
    func testBreadcrumbPointerTargetsLongPathNarrowWidthAndEditingRecovery() throws {
        _=NSApplication.shared
        let base=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-Breadcrumb-\(UUID().uuidString)",isDirectory:true)
        let deep=base.appendingPathComponent("Alpha/Beta/Gamma/中文 long directory name",isDirectory:true)
        try FileManager.default.createDirectory(at:deep,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:base)}
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:28),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer {window.orderOut(nil);window.close()}
        let bar=BreadcrumbBarView(frame:NSRect(x:0,y:0,width:640,height:28))
        bar.autoresizingMask=[.width,.height]
        window.contentView=bar
        bar.update(url:deep)
        for appearance:NSAppearance.Name in [.aqua,.darkAqua,.accessibilityHighContrastAqua,.accessibilityHighContrastDarkAqua] {
            window.appearance=NSAppearance(named:appearance)
            for width:CGFloat in [640,326,180,110,74,50,640] {
                window.setContentSize(NSSize(width:width,height:28))
                bar.frame=NSRect(x:0,y:0,width:width,height:28)
                for _ in 0..<4 {bar.layoutSubtreeIfNeeded()}
                let buttons=descendants(bar).compactMap{$0 as? NSButton}.filter{$0.accessibilityIdentifier() != "breadcrumb.editPath"}
                XCTAssertGreaterThanOrEqual(buttons.count,width >= 110 ? 3 : (width >= 56 ? 1 : 0))
                for b in buttons {
                    let rect=b.convert(b.bounds,to:bar)
                    XCTAssertGreaterThanOrEqual(rect.width,23.5,"\(appearance.rawValue) \(width) \(b.title)")
                    XCTAssertGreaterThanOrEqual(rect.height,23.5,"\(appearance.rawValue) \(width) \(b.title)")
                    XCTAssertTrue(bar.bounds.insetBy(dx:-1,dy:-1).contains(rect))
                    XCTAssertFalse((b.accessibilityLabel() ?? "").isEmpty)
                }
                let blank = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "breadcrumb.editPath" })
                let lastX = buttons.map { $0.convert($0.bounds, to: bar).maxX }.max() ?? 0
                XCTAssertGreaterThanOrEqual(width - lastX, 27.5, "Always reserve a real edit region")
                let blankPoint = bar.convert(NSPoint(x: width - 14, y: 14), to: bar.superview)
                XCTAssertTrue(bar.hitTest(blankPoint) === blank, "Long paths cannot occlude the edit target")
                blank.performClick(nil)
                let input = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSTextField }.first { $0.isEditable })
                XCTAssertEqual(input.stringValue, deep.path)
                XCTAssertTrue(bar.control(input,textView:NSTextView(),doCommandBy:#selector(NSResponder.cancelOperation(_:))))
                XCTAssertTrue(input.isHidden)
                let report=DesignSystemComplianceAudit.inspect(bar,context:"breadcrumb-\(appearance.rawValue)-\(width)")
                XCTAssertEqual(report.crowdedCompactTargets,0)
                DesignSystemComplianceAudit.record(bar,context:"breadcrumb-\(appearance.rawValue)-\(width)")
            }
        }
        bar.beginEditingPath()
        let editor=try XCTUnwrap(descendants(bar).compactMap{$0 as? NSTextField}.first{$0.isEditable})
        XCTAssertEqual(editor.stringValue,deep.path)
        XCTAssertTrue(bar.control(editor,textView:NSTextView(),doCommandBy:#selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(editor.isHidden)
        XCTAssertTrue(descendants(bar).compactMap{$0 as? NSButton}.contains{$0.toolTip==deep.path})
    }

    @MainActor
    func testBreadcrumbRealPanePointerHitTesting() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-BreadcrumbHit-" + UUID().uuidString, isDirectory: true)
        let deep = root.appendingPathComponent("Synthetic/中文合成目录/Chapter001/Leaf", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pane = FilePaneViewController(paneIndex: 0, initialURL: deep, folderSizesEnabled: { false })
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 420), styleMask: [.titled,.resizable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.contentViewController = pane
        defer { pane.setUpdatesPaused(true); win.contentViewController = nil; win.close() }
        for width: CGFloat in [1100, 800, 500, 350, 1100] {
            win.setContentSize(NSSize(width: width,height: 420))
            pane.view.frame=NSRect(x:0,y:0,width:width,height:420)
            for _ in 0..<4 { pane.view.layoutSubtreeIfNeeded() }
            let bar = try XCTUnwrap(descendants(pane.view).compactMap { $0 as? BreadcrumbBarView }.first)
            let buttons = descendants(bar).compactMap { $0 as? NSButton }.filter { $0.toolTip?.hasPrefix("/") == true && $0.title != "▸" }
            for button in buttons {
                XCTAssertTrue(bar.bounds.insetBy(dx:-0.5,dy:-0.5).contains(button.convert(button.bounds,to:bar)))
                let point = button.convert(NSPoint(x: button.bounds.midX,y: button.bounds.midY), to: pane.view.superview)
                let hit = pane.view.hitTest(point)
                print("BREADCRUMB_HIT width=\(width) bar=\(bar.bounds.width) title=\(button.title) frame=\(button.convert(button.bounds,to:bar)) hit=\(String(describing:hit))")
                XCTAssertTrue(hit === button || hit?.isDescendant(of: button) == true, "Visible crumb must receive click, not the edit overlay")
            }
        }
    }

    @MainActor
    func testBreadcrumbRealPointerImmediateNavigationBlankEditAndCancellation() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-BreadcrumbGestures-" + UUID().uuidString)
        let deep = root.appendingPathComponent("Alpha/Beta/Gamma/Leaf", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pane = FilePaneViewController(paneIndex: 0, initialURL: deep, folderSizesEnabled: { false })
        let win = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1100,height: 420),styleMask: [.titled,.resizable],backing: .buffered,defer: false)
        win.isReleasedWhenClosed = false; win.contentViewController = pane
        defer { pane.setUpdatesPaused(true); win.contentViewController = nil; win.close() }
        func settle() { for _ in 0..<3 { pane.view.layoutSubtreeIfNeeded() } }
        win.setContentSize(NSSize(width: 1100, height: 420))
        settle()
        let bar = try XCTUnwrap(descendants(pane.view).compactMap { $0 as? BreadcrumbBarView }.first)
        let ancestor = deep.deletingLastPathComponent().deletingLastPathComponent()
        func crumb(_ url: URL) throws -> NSButton {
            let button = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSButton }.first { $0.toolTip == url.path && $0.title != "▸" })
            let point = button.convert(NSPoint(x: button.bounds.midX,y: button.bounds.midY), to: pane.view.superview)
            let hit = try XCTUnwrap(pane.view.hitTest(point) as? NSButton)
            print("BREADCRUMB_GESTURE target=\(button.title) actual=\(hit.title) bar=\(bar.bounds) button=\(button.frame) hit=\(hit.frame)")
            XCTAssertTrue(hit === button)
            return hit
        }
        func editor() -> NSTextField? { descendants(bar).compactMap { $0 as? NSTextField }.first { $0.isEditable } }
        func click(_ button: NSButton, count: Int, location: NSPoint? = nil) throws {
            let loc = location ?? button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:nil)
            let point = pane.view.superview?.convert(loc,from:nil) ?? pane.view.convert(loc,from:nil)
            XCTAssertTrue(pane.view.hitTest(point) === button)
            // AppKit's native click action, reached through the actual pane
            // hit-test. No global mouse injection into the user's workspace.
            button.performClick(nil)
        }
        let started = ProcessInfo.processInfo.systemUptime
        try click(crumb(ancestor), count:1)
        XCTAssertEqual(pane.currentDirectory.standardizedFileURL,ancestor.standardizedFileURL,
                       "Navigate immediately on the first mouse-up; no double-click timer")
        print("BREADCRUMB_NATIVE_CLICK_MS \((ProcessInfo.processInfo.systemUptime-started)*1000)")
        XCTAssertNil(editor(), "single component click navigates and must not edit")
        pane.navigate(to:deep); settle()
        let current = try crumb(deep)
        bar.setActive(false)
        bar.setActive(true)
        XCTAssertTrue(current.window === win, "activating a pane must not detach a folder menu anchor")
        try click(current, count:1)
        let input = try XCTUnwrap(editor(), "current folder is an alternate edit target")
        XCTAssertEqual(input.stringValue, deep.standardizedFileURL.path)
        XCTAssertTrue(bar.control(input,textView:NSTextView(),doCommandBy:#selector(NSResponder.cancelOperation(_:))))
        settle()
        XCTAssertNil(editor())
        // Exercise genuine trailing blank space and internal stack gaps
        // in actual wide and narrow FilePane controllers.
        for width: CGFloat in [1100, 500, 350, 240, 1100] {
            win.setContentSize(NSSize(width:width,height:420))
            pane.view.frame=NSRect(x:0,y:0,width:width,height:420)
            settle()
            let blank = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "breadcrumb.editPath" })
            let controls = descendants(bar).compactMap { $0 as? NSButton }.filter { $0 !== blank }
            let rects = controls.map { $0.convert($0.bounds,to:bar) }.sorted { $0.minX < $1.minX }
            let lastX = rects.last?.maxX ?? 0
            XCTAssertGreaterThanOrEqual(bar.bounds.maxX-lastX, min(27.5,bar.bounds.width))
            var points = [NSPoint(x:max(bar.bounds.midX,bar.bounds.maxX-14),y:bar.bounds.midY)]
            for (left,right) in zip(rects,rects.dropFirst()) where right.minX-left.maxX >= 2 {
                points.append(NSPoint(x:(left.maxX+right.minX)/2,y:bar.bounds.midY))
            }
            for point in points {
                XCTAssertTrue(pane.view.hitTest(bar.convert(point,to:pane.view.superview)) === blank)
                try click(blank,count:1,location:bar.convert(point,to:nil))
                let edited=try XCTUnwrap(editor(), "one click in any blank gap opens the editor")
                XCTAssertEqual(edited.stringValue,deep.standardizedFileURL.path)
                // Focus is delivered on the next main-queue turn. Under CI load
                // that turn can land after 0.2s, so poll until it arrives.
                // Still fail if the field editor never becomes first responder.
                let focusDeadline = Date().addingTimeInterval(3)
                while !(edited.currentEditor() is NSTextView && win.firstResponder === edited.currentEditor()) && Date() < focusDeadline {
                    RunLoop.main.run(until:Date().addingTimeInterval(0.01))
                }
                let fieldEditor = try XCTUnwrap(edited.currentEditor() as? NSTextView, "width=\(width), bar=\(bar.bounds.width), hidden=\(edited.isHidden), responder=\(String(describing:win.firstResponder))")
                XCTAssertTrue(win.firstResponder === fieldEditor)
                fieldEditor.string = root.appendingPathComponent("missing-path").path
                XCTAssertTrue(bar.control(edited,textView:fieldEditor,doCommandBy:#selector(NSResponder.insertNewline(_:))))
                XCTAssertTrue(editor() === edited)
                XCTAssertEqual(pane.currentDirectory.standardizedFileURL,deep.standardizedFileURL)
                XCTAssertTrue(bar.control(edited,textView:NSTextView(),doCommandBy:#selector(NSResponder.cancelOperation(_:))))
                settle()
                XCTAssertNil(editor())
            }
        }
        let blank = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "breadcrumb.editPath" })
        try click(blank,count:1,location:bar.convert(NSPoint(x:max(bar.bounds.midX,bar.bounds.maxX-14),y:bar.bounds.midY),to:nil))
        let edited=try XCTUnwrap(editor())
        let laterFocusDeadline = Date().addingTimeInterval(3)
        while !(edited.currentEditor() is NSTextView && win.firstResponder === edited.currentEditor()) && Date() < laterFocusDeadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.01))
        }
        let fieldEditor = try XCTUnwrap(edited.currentEditor() as? NSTextView)
        fieldEditor.string=ancestor.path
        XCTAssertTrue(bar.control(edited,textView:fieldEditor,doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(pane.currentDirectory.standardizedFileURL,ancestor.standardizedFileURL)
        XCTAssertNil(editor())
        RunLoop.main.run(until:Date().addingTimeInterval(NSEvent.doubleClickInterval+0.05))
        XCTAssertEqual(pane.currentDirectory.standardizedFileURL,ancestor.standardizedFileURL)

    }

    @MainActor
    func testSettingsShortcutSectionRhythmAndCardOrder() throws {
        _=NSApplication.shared
        let controller=SettingsWindowController()
        let window=try XCTUnwrap(controller.window)
        defer {window.orderOut(nil);window.close()}
        controller.navigation.selectPage(.shortcuts,animated:false)
        window.setContentSize(NSSize(width:780,height:680))
        for _ in 0..<4 {window.contentView?.layoutSubtreeIfNeeded();controller.navigation.view.layoutSubtreeIfNeeded()}
        let scroll=try XCTUnwrap(controller.navigation.scroll(for:.shortcuts))
        let doc=try XCTUnwrap(scroll.documentView)
        for stack in descendants(doc).compactMap({$0 as? NSStackView}) where stack.arrangedSubviews.contains(where:{$0 is SettingsSectionLabel}) {
            let sections=stack.arrangedSubviews.map { v -> String in
                let title=(v as? SettingsSectionLabel)?.stringValue ?? String(describing:type(of:v))
                return "\(title)[\(v.isHidden),\(v.bounds.size),\(stack.customSpacing(after:v))]"
            }
            print("SHORTCUT_SECTIONS \(sections)")
        }
        let report=DesignSystemComplianceAudit.inspect(doc,context:"shortcuts")
        XCTAssertEqual(report.sectionHierarchyCandidates,0,report.findings.joined(separator:"; "))
    }

    @MainActor
    func testFileListMaximumTypographyAtNarrowAndWideWidthsInHighContrast() throws {
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-typography-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let name="很长的测试文件名 Long synthetic filename for maximum typography.txt"
        try Data("fixture".utf8).write(to:root.appendingPathComponent(name))
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        for lang in AppLanguage.allCases {
            for size in [13.0,22.0] {
                var overrides=original
                overrides[AppSettingsKey.language.storageKey]=lang.rawValue
                overrides[AppSettingsKey.fontSize.storageKey]=size
                overrides[AppSettingsKey.fontFamilyName.storageKey]=""
                overrides[AppSettingsKey.presenceEnabled.storageKey]=false
                defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
                let pane=FilePaneViewController(paneIndex:0,initialURL:root,folderSizesEnabled:{false})
                let window=NSWindow(contentRect:NSRect(x:0,y:0,width:840,height:420),styleMask:[.borderless],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false
                window.contentViewController=pane
                defer {pane.setUpdatesPaused(true);window.contentViewController=nil;window.close()}
                pane.setBrowsingMode(.list,persist:false)
                let view=pane.view
                view.layoutSubtreeIfNeeded()
                let list=try XCTUnwrap(view.subviews.compactMap{($0 as? NSScrollView)?.documentView as? NSOutlineView}.first)
                let until=Date().addingTimeInterval(3)
                while list.numberOfRows<1 && Date()<until {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
                XCTAssertEqual(list.numberOfRows,1)
                let column=list.column(withIdentifier:NSUserInterfaceItemIdentifier(FileSortColumn.name.rawValue))
                XCTAssertGreaterThanOrEqual(column,0)
                for appearance:NSAppearance.Name in [.accessibilityHighContrastAqua,.accessibilityHighContrastDarkAqua] {
                    window.appearance=NSAppearance(named:appearance)
                    for width:CGFloat in [640,840] {
                        window.setContentSize(NSSize(width:width,height:420))
                        for _ in 0..<3 {view.layoutSubtreeIfNeeded();list.layoutSubtreeIfNeeded()}
                        XCTAssertEqual(list.rowHeight,AppSettings.shared.listRowHeight,accuracy:0.5)
                        let cell=try XCTUnwrap(list.view(atColumn:column,row:0,makeIfNecessary:true) as? NSTableCellView)
                        cell.layoutSubtreeIfNeeded()
                        let label=try XCTUnwrap(cell.textField)
                        XCTAssertEqual(label.font?.pointSize ?? 0,size,accuracy:0.1)
                        XCTAssertEqual(label.stringValue,name)
                        XCTAssertEqual(label.toolTip,name)
                        XCTAssertGreaterThanOrEqual(list.rowHeight,label.intrinsicContentSize.height)
                        XCTAssertEqual(view.bounds.width,width,accuracy:1)
                        print("DESIGN_FONT_LIST \(lang.rawValue) \(appearance.rawValue) width=\(width) font=\(size) row=\(list.rowHeight)")
                        DesignSystemComplianceAudit.record(view,context:"typography-\(lang.rawValue)-\(appearance.rawValue)-\(size)-\(width)")
                    }
                }
            }
        }
    }

    @MainActor
    func testMaterialVariantsPreserveRealControlHitAndSemanticContrast() throws {
        _=NSApplication.shared
        let roles:[GlassSurfaceRole]=[.workspaceBackdrop,.sidebar,.floatingPanel,.popoverCard,.floatingPill]
        var checked=0
        for name:NSAppearance.Name in [.aqua,.darkAqua,.accessibilityHighContrastAqua,.accessibilityHighContrastDarkAqua] {
            let appearance=try XCTUnwrap(NSAppearance(named:name))
            let dark=appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
            let background=NSColor(srgbRed:dark ? 0.25:0.91,green:dark ? 0.25:0.91,blue:dark ? 0.25:0.91,alpha:1)
            appearance.performAsCurrentDrawingAppearance {
                func luminance(_ color:NSColor)->CGFloat {
                    let c=color.usingColorSpace(.sRGB)!
                    func channel(_ x:CGFloat)->CGFloat { x<=0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4) }
                    return 0.2126*channel(c.redComponent)+0.7152*channel(c.greenComponent)+0.0722*channel(c.blueComponent)
                }
                for tone:LiquidGlassTokens.SemanticTextTone in [.destructive,.success,.warning] {
                    let v=luminance(LiquidGlassTokens.semanticText(tone)), bg=luminance(background)
                    let contrast=(max(v,bg)+0.05)/(min(v,bg)+0.05)
                    XCTAssertGreaterThanOrEqual(contrast,4.5)
                    print("DESIGN_SEMANTIC_CONTRAST \(name.rawValue) \(tone) \(contrast)")
                }
            }
            for material in AppBackgroundMaterial.allCases {
                for role in roles {
                    let root=NSView(frame:NSRect(x:0,y:0,width:300,height:100))
                    root.appearance=appearance
                    let surface=GlassSurfaceView(role:role,cornerRadius:12,materialOverride:material)
                    surface.frame=root.bounds
                    root.addSubview(surface)
                    let button=NSButton(title:"Fixture action",target:nil,action:nil)
                    button.frame=NSRect(x:24,y:24,width:130,height:28)
                    button.setAccessibilityLabel("Fixture action")
                    surface.contentContainer.addSubview(button)
                    for _ in 0..<3 {root.layoutSubtreeIfNeeded();surface.layoutSubtreeIfNeeded()}
                    XCTAssertEqual(surface.resolvedMaterial,material)
                    if material == .solid {XCTAssertFalse(descendants(surface).contains{$0 is NSVisualEffectView})}
                    let point=button.convert(CGPoint(x:button.bounds.midX,y:button.bounds.midY),to:root)
                    let hit=root.hitTest(point)
                    XCTAssertTrue(hit===button || hit?.isDescendant(of:button)==true,"\(name.rawValue) \(material.rawValue) \(role) must not let decoration intercept input")
                    XCTAssertEqual(button.accessibilityLabel(),"Fixture action")
                    checked+=1
                    DesignSystemComplianceAudit.record(root,context:"material-\(name.rawValue)-\(material.rawValue)-\(role)")
                }
            }
        }
        XCTAssertEqual(checked,60)
    }
}
#endif

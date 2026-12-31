import AppKit
import XCTest
@testable import FinderX

/// Main-window native layout, with disposable session/storage and synthetic
/// file names. Never orders a live user window or switches real desktops.
final class WorkspaceSpacingAuditTests: XCTestCase {
    @MainActor
    func testFourWorkspaceLayoutsAtNarrowAndWideWindowWidths() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_WORKSPACE_SPACING_AUDIT"] == "1" else {
            throw XCTSkip("Opt-in native workspace geometry audit")
        }
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let paths = try (0..<4).map { i -> String in
            let dir = root.appendingPathComponent("Synthetic workspace folder \(i) with a deliberately long descriptive name",isDirectory:true)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try Data("Synthetic fixture".utf8).write(to:dir.appendingPathComponent("Long fixture document for alignment \(i).txt"))
            return dir.path
        }
        var total=0
        let sizes = ProcessInfo.processInfo.environment["FINDERX_DESIGN_COMPLIANCE_DIR"] == nil ? [13.0] : [13.0,22.0]
        for fontSize in sizes {
        for language in AppLanguage.allCases {
            var overrides=original
            overrides[AppSettingsKey.language.storageKey]=language.rawValue
            overrides[AppSettingsKey.fontSize.storageKey]=fontSize
            overrides[AppSettingsKey.presenceEnabled.storageKey]=false
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
            for layout in WorkspaceLayout.allCases {
                let suite="FinderX.Spacing.Workspace."+UUID().uuidString
                let session=try XCTUnwrap(UserDefaults(suiteName:suite))
                defer {session.removePersistentDomain(forName:suite)}
                let id=UUID()
                let tab=PersistedTabItem(id:id,kind:.workspace,customTitle:"Synthetic long workspace title",colorTag:.blue,isPinned:false,
                                         layoutRaw:layout.rawValue,panePaths:paths,activePaneIndex:0)
                session.set(try JSONEncoder().encode(PersistedTabSession(tabs:[tab],activeTabID:id)),forKey:AppStorageKeys.workspaceTabSession)
                let host=WorkspaceTabHostViewController(sessionDefaults:session,sessionHomeDirectory:root)
                let main=MainWindowController(tabHost:host)
                let window=try XCTUnwrap(main.window)
                window.isReleasedWhenClosed=false
                defer {host.stopBackgroundTasks();window.orderOut(nil);window.close()}
                let grid=main.quadGridVC
                XCTAssertEqual(grid.layout,layout)
                let split=try XCTUnwrap(window.contentViewController as? NSSplitViewController)
                let sidebar=try XCTUnwrap(split.splitViewItems.first)
                sidebar.isCollapsed=false
                func visibleControls(_ view: NSView)->[NSControl] {
                    guard !view.isHiddenOrHasHiddenAncestor else {return []}
                    if view is NSScrollView {return []}
                    if let control=view as? NSControl {return [control]}
                    return view.subviews.flatMap(visibleControls)
                }
                let appearances: [NSAppearance.Name] = fontSize == 22 ? [.accessibilityHighContrastAqua,.accessibilityHighContrastDarkAqua] : [.aqua,.darkAqua]
                for appearance in appearances {
                    window.appearance=NSAppearance(named:appearance)
                    for width:CGFloat in [1487,1050,840] {
                        window.setContentSize(NSSize(width:width,height:700))
                        for _ in 0..<3 {window.contentView?.layoutSubtreeIfNeeded();grid.view.layoutSubtreeIfNeeded()}
                        let panes=Array(grid.visiblePanes)
                        let label="\(language.rawValue) \(appearance.rawValue) font=\(fontSize) layout=\(layout.rawValue) width=\(width)"
                        XCTAssertEqual(window.frame.width,width,accuracy:1,label)
                        XCTAssertEqual(panes.count,layout.paneCount,label)
                        XCTAssertGreaterThanOrEqual(sidebar.viewController.view.bounds.width,187,label)
                        let frames=panes.map{$0.view.convert($0.view.bounds,to:grid.view)}
                        var count=0,overflow=0,clipped=0
                        for (i,frame) in frames.enumerated() {
                            XCTAssertTrue(grid.view.bounds.insetBy(dx:-2,dy:-2).contains(frame),label)
                            XCTAssertGreaterThanOrEqual(frame.width,180,label)
                            for other in frames.dropFirst(i+1) {
                                let overlap=frame.intersection(other)
                                XCTAssertTrue(overlap.isEmpty || overlap.width<=1 || overlap.height<=1,label)
                            }
                            for control in visibleControls(panes[i].view) {
                                count += 1
                                let rect: NSRect
                                if let field=control as? NSTextField,let parent=field.superview {
                                    rect=parent.convert(field.alignmentRect(forFrame:field.frame),to:panes[i].view)
                                } else {rect=control.convert(control.bounds,to:panes[i].view)}
                                if !panes[i].view.bounds.insetBy(dx:-2,dy:-2).contains(rect) {overflow += 1}
                                if let field=control as? NSTextField,!field.isEditable,!field.stringValue.isEmpty,field.cell?.wraps != true,
                                   field.bounds.width+8 < field.intrinsicContentSize.width {clipped += 1}
                            }
                        }
                        XCTAssertEqual(overflow,0,"Workspace controls must stay inside the real pane: \(label)")
                        // Some file paths legitimately use middle truncation.
                        // Report instead of claiming a clipped path is broken
                        // without seeing the associated tooltip/interaction.
                        DesignSystemComplianceAudit.record(grid.view,context:"workspace-\(label)")
                        print("WORKSPACE_SPACING \(label) panes=\(frames.map{Int($0.width.rounded())}) controls=\(count) overflow=\(overflow) clippedLabels=\(clipped)")
                        total += 1
                    }
                }
            }
        }
        }
        XCTAssertEqual(total,12*WorkspaceLayout.allCases.count*sizes.count)
        print("WORKSPACE_SPACING_TOTAL cases=\(total)")
    }
}

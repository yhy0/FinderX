import AppKit
import XCTest
@testable import FinderX

#if DEBUG
final class RemainingPanelSpacingTests: XCTestCase {
    private final class ButtonRecorder:NSObject {
        var actions:[String]=[]
        @objc func record(_ sender:NSButton){actions.append(sender.title)}
    }
    @MainActor private func key(_ chars:String,_ code:UInt16,window:NSWindow)->NSEvent {
        NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                         windowNumber:window.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,
                         isARepeat:false,keyCode:code)!
    }

    @MainActor private func visible(_ v:NSView) -> [NSView] {
        guard !v.isHiddenOrHasHiddenAncestor else { return [] }
        if v is NSScrollView {return [v]}
        return [v] + v.subviews.flatMap(visible)
    }

    @MainActor private func audit(_ w:NSWindow, _ context:String, size:NSSize?=nil) throws {
        let root=try XCTUnwrap(w.contentView)
        if let size { w.setContentSize(size) }
        for _ in 0..<3 {root.layoutSubtreeIfNeeded()}
        if let size {
            XCTAssertEqual(root.bounds.width,size.width,accuracy:2,context)
            XCTAssertEqual(root.bounds.height,size.height,accuracy:3,context)
        }
        let all=visible(root)
        let controls=all.compactMap{$0 as? NSControl}.filter{$0.bounds.width>0 && $0.bounds.height>0}
        for b in controls {
            let r=b.convert(b.bounds,to:root)
            XCTAssertGreaterThanOrEqual(r.minX,-3,context+" \(type(of:b))")
            XCTAssertGreaterThanOrEqual(r.minY,-3,context+" \(type(of:b))")
            XCTAssertLessThanOrEqual(r.maxX,root.bounds.width+3,context+" \(type(of:b))")
            XCTAssertLessThanOrEqual(r.maxY,root.bounds.height+3,context+" \(type(of:b))")
            if let btn=b as? NSButton, !btn.title.isEmpty, btn.imagePosition != .imageOnly {
                if let popup=btn as? NSPopUpButton, let fullPath=popup.selectedItem?.toolTip, fullPath.hasPrefix("/") {
                    XCTAssertEqual(popup.toolTip,fullPath,context+" full path must remain accessible")
                } else {
                    XCTAssertGreaterThanOrEqual(btn.bounds.width+6,btn.intrinsicContentSize.width,context+" "+btn.title)
                }
            }
        }
        for stack in all.compactMap({$0 as? NSStackView}) {
            let horizontal=stack.orientation == .horizontal
            let frames=stack.arrangedSubviews.filter{!$0.isHiddenOrHasHiddenAncestor && $0.bounds.width>0 && $0.bounds.height>0 && !(type(of:$0)==NSView.self && $0.subviews.isEmpty)}.map{$0.convert($0.bounds,to:stack)}.sorted{horizontal ? $0.minX<$1.minX:$0.minY<$1.minY}
            for (a,b) in zip(frames,frames.dropFirst()) { XCTAssertGreaterThanOrEqual(horizontal ? b.minX-a.maxX:b.minY-a.maxY,-2,context) }
        }
        if context.hasPrefix("guard"), let scroll=all.compactMap({$0 as? NSScrollView}).first,let table=scroll.documentView as? NSTableView {
            scroll.tile()
            let width=table.tableColumns.reduce(CGFloat(0)){$0+$1.width}
            XCTAssertLessThanOrEqual(width,scroll.contentView.bounds.width+3,context+" query column clipped")
        }
        DesignSystemComplianceAudit.record(root,context:"remaining-\(context)")
        print("REMAINING_PANEL \(context) actual=\(root.bounds.size) controls=\(controls.count)")
        if let path=ProcessInfo.processInfo.environment["FINDERX_MODAL_CAPTURE_DIR"],let rep=root.bitmapImageRepForCachingDisplay(in:root.bounds) {
            let dir=URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            root.cacheDisplay(in:root.bounds,to:rep)
            let name=context.replacingOccurrences(of:"[^a-zA-Z0-9_.-]+",with:"-",options:.regularExpression)
            try rep.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent("remaining-"+name+".png"))
        }
    }

    @MainActor
    func testDeveloperIndexAndOnboardingNativeGeometry() throws {
        _=NSApplication.shared
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-IndexTable-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:fixture,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:fixture)}
        for lang in AppLanguage.allCases {
            var args=original;args[AppSettingsKey.language.storageKey]=lang.rawValue
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(args,forName:domain)
            for app:NSAppearance.Name in [.aqua,.darkAqua] {
                let guardController=DeveloperIndexGuardWindowController.layoutAuditFixture()
                let win=try XCTUnwrap(guardController.window);win.appearance=NSAppearance(named:app)
                for mode in 0..<3 {
                    guardController.layoutAuditRenderMode(mode)
                    if mode == 1 { guardController.layoutAuditInstallCandidate(fixture) }
                    for size:NSSize in [.init(width:620,height:480),.init(width:800,height:555),.init(width:1100,height:700)] {
                        try audit(win,"guard \(lang.rawValue) \(app.rawValue) mode=\(mode) width=\(size.width)",size:size)
                    }
                    try audit(win,"guard \(lang.rawValue) \(app.rawValue) mode=\(mode) width=620.0",size:NSSize(width:620,height:480))
                }
                win.close()
                for granted in [false,true] {
                    let intro=OnboardingWindowController.layoutAuditFixture(granted:granted,routingRecovery:!granted)
                    let introWin=try XCTUnwrap(intro.window);introWin.appearance=NSAppearance(named:app)
                    try audit(introWin,"onboarding \(lang.rawValue) \(app.rawValue) granted=\(granted)",size:NSSize(width:560,height:500))
                    introWin.close()
                }
            }
        }
    }

    @MainActor
    func testStaticPetWorldCanvasExitAndInitialActorGeometry() throws {
        _ = NSApplication.shared
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        for lang in AppLanguage.allCases {
            var args=original;args[AppSettingsKey.language.storageKey]=lang.rawValue
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(args,forName:domain)
            for app:NSAppearance.Name in [.aqua,.darkAqua] {
                for size:NSSize in [.init(width:800,height:600),.init(width:1280,height:800),.init(width:1920,height:1080)] {
                    let world=PixelPetWorldCanvasView(frame:NSRect(origin:.zero,size:size),themes:PixelPetTheme.zodiacCases,
                                                     isPrimary:true,onRequestClose:{})
                    defer{world.stopWorld()}
                    world.motionFixtureStyle = app == .darkAqua ? .shadowPlay : .inkStorybook
                    world.appearance=NSAppearance(named:app)
                    XCTAssertFalse(world.motionFixtureIsRunning)
                    XCTAssertEqual(world.motionFixtureActorCount,12)
                    XCTAssertTrue(world.motionFixtureActorPositions.allSatisfy{world.bounds.contains($0)})
                    let rep=try XCTUnwrap(world.bitmapImageRepForCachingDisplay(in:world.bounds))
                    world.cacheDisplay(in:world.bounds,to:rep)
                    let exit=world.motionFixtureExitRect
                    XCTAssertGreaterThan(exit.width,40)
                    XCTAssertGreaterThan(exit.height,20)
                    XCTAssertTrue(world.bounds.contains(exit))
                    XCTAssertFalse(world.motionFixtureIsRunning)
                    DesignSystemComplianceAudit.record(world,context:"world-\(lang.rawValue)-\(app.rawValue)-\(size.width)")
                    print("REMAINING_WORLD \(lang.rawValue) \(app.rawValue) width=\(size.width) actors=12 exit=\(exit)")
                    if let path=ProcessInfo.processInfo.environment["FINDERX_MODAL_CAPTURE_DIR"] {
                        let dir=URL(fileURLWithPath:path,isDirectory:true)
                        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                        try rep.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent("remaining-world-\(lang.rawValue)-\(app.rawValue)-\(Int(size.width)).png"))
                    }
                }
            }
        }
    }

    @MainActor
    func testDirectorySyncPlanNativeConfirmationGeometry() throws {
        _=NSApplication.shared
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let l=URL(fileURLWithPath:"/synthetic/left/a"),r=URL(fileURLWithPath:"/synthetic/right/a")
        let plans:[(String,SyncActionPlan)]=[
            ("nothing",.init(mode:.leftToRightUpdate,operations:[],skippedConflictCount:0)),
            ("conflict",.init(mode:.twoWayMerge,operations:[],skippedConflictCount:1234)),
            ("protected",.init(mode:.leftToRightMirror,operations:[],skippedConflictCount:0,skippedSafetyCount:1234)),
            ("copy",.init(mode:.rightToLeftUpdate,operations:[.copyToLeft(source:r,destination:l,isDirectory:false,bytes:1024,isOverwrite:false)],skippedConflictCount:0)),
            ("overwrite",.init(mode:.leftToRightUpdate,operations:[.copyToRight(source:l,destination:r,isDirectory:false,bytes:1024,isOverwrite:true)],skippedConflictCount:0)),
            ("mirror",.init(mode:.leftToRightMirror,operations:[.copyToRight(source:l,destination:r,isDirectory:false,bytes:1024,isOverwrite:true),.trashRight(target:r,bytes:1024)],skippedConflictCount:1234,skippedSafetyCount:321))
        ]
        for lang in AppLanguage.allCases {
            var args=original;args[AppSettingsKey.language.storageKey]=lang.rawValue
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(args,forName:domain)
            for app:NSAppearance.Name in [.aqua,.darkAqua] {
                for (name,plan) in plans {
                    let alert=DirectoryDiffTabViewController.syncPlanAlert(plan)
                    alert.window.appearance=NSAppearance(named:app);alert.layout()
                    try audit(alert.window,"sync-plan \(lang.rawValue) \(app.rawValue) \(name)")
                    XCTAssertEqual(alert.buttons.count,plan.operations.isEmpty ? 1 : 2)
                    XCTAssertFalse(alert.informativeText.isEmpty)
                    if plan.overwriteCount>0 { XCTAssertTrue(alert.informativeText.contains(lang == .en ? "overwrites" : "覆盖")) }
                    if plan.trashCount>0 { XCTAssertTrue(alert.informativeText.contains(lang == .en ? "Trash" : "废纸篓")) }
                    if !plan.operations.isEmpty {
                        // Test native action identity, not visual left/right
                        // ordering of buttons (which varies by OS and locale).
                        let confirmTitle=lang == .en ? "Start Sync" : "开始同步"
                        let cancelTitle=lang == .en ? "Cancel" : "取消"
                        let confirm=try XCTUnwrap(alert.buttons.first{$0.title==confirmTitle})
                        let cancel=try XCTUnwrap(alert.buttons.first{$0.title==cancelTitle})
                        XCTAssertEqual(confirm.tag, NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
                        XCTAssertEqual(cancel.tag, NSApplication.ModalResponse.alertSecondButtonReturn.rawValue)
                        XCTAssertEqual(cancel.keyEquivalent,"\u{1b}")
                        let recorder=ButtonRecorder()
                        for button in alert.buttons {button.target=recorder;button.action=#selector(ButtonRecorder.record(_:))}
                        let sensitive=plan.trashCount>0 || plan.overwriteCount>0
                        let didReturn=alert.window.performKeyEquivalent(with:key("\r",36,window:alert.window))
                        if sensitive {
                            XCTAssertTrue(confirm.hasDestructiveAction)
                            XCTAssertEqual(confirm.keyEquivalent,"")
                            XCTAssertNil(alert.window.defaultButtonCell)
                            XCTAssertFalse(didReturn)
                            XCTAssertTrue(recorder.actions.isEmpty)
                        } else {
                            XCTAssertFalse(confirm.hasDestructiveAction)
                            XCTAssertEqual(confirm.keyEquivalent,"\r")
                            XCTAssertTrue(alert.window.defaultButtonCell === confirm.cell)
                            XCTAssertTrue(didReturn)
                            XCTAssertEqual(recorder.actions,[confirmTitle])
                        }
                        let beforeEscape=recorder.actions
                        XCTAssertTrue(alert.window.performKeyEquivalent(with:key("\u{1b}",53,window:alert.window)))
                        XCTAssertEqual(recorder.actions,beforeEscape+[cancelTitle])
                        if sensitive {
                            confirm.performClick(nil)
                            XCTAssertEqual(recorder.actions,beforeEscape+[cancelTitle,confirmTitle])
                        }
                        print("SYNC_PLAN_KEYS \(name) sensitive=\(sensitive) default=\(confirm.keyEquivalent.debugDescription)")
                    }
                }
            }
        }
    }
}
#endif

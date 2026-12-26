import AppKit
import XCTest
@testable import FinderX

final class SpotlightSearchTests: XCTestCase {
    #if DEBUG
    @MainActor
    func testAppsGridPhysicalKeyboardDispatchFilteringAndScroll() throws {
        _ = NSApplication.shared
        let panel=SpotlightSearchPanel()
        defer { panel.orderOut(nil);panel.close() }
        let apps=(0..<41).map { index -> InstalledAppEntry in
            let name=String(format:"App %02d",index)
            // Synthetic URLs; activation is intercepted and never launches.
            return InstalledAppEntry(url:URL(fileURLWithPath:"/tmp/FinderX-Keyboard-Fixture-\(index).app"),
                                     displayName:name,rawName:name,bundleID:"fixture.\(index)",searchKey:name.lowercased())
        }
        var actions:[(URL,Bool)]=[]
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.installSyntheticAppsForKeyboardTesting(apps) { app,reveal in actions.append((app.url,reveal)) }
        panel.contentView?.layoutSubtreeIfNeeded()
        let input=panel.appGridInputForKeyboardTesting
        XCTAssertTrue(panel.makeFirstResponder(input))
        let editor=try XCTUnwrap(input.currentEditor() as? NSTextView)
        XCTAssertTrue(panel.firstResponder === editor,"Exercise the real shared AppKit field editor")
        func key(_ code:UInt16,_ chars:String,mods:NSEvent.ModifierFlags=[],repeatKey:Bool=false) throws {
            let event=try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,
                characters:chars,charactersIgnoringModifiers:chars,isARepeat:repeatKey,keyCode:code))
            panel.sendEvent(event)
        }
        func right(_ repeated:Bool=false) throws {try key(124,"\u{F703}",mods:[.numericPad,.function],repeatKey:repeated)}
        func left(_ repeated:Bool=false) throws {try key(123,"\u{F702}",mods:[.numericPad,.function],repeatKey:repeated)}
        func down() throws {try key(125,"\u{F701}",mods:[.numericPad,.function],repeatKey:true)}
        func up() throws {try key(126,"\u{F700}",mods:[.numericPad,.function])}
        func selected(_ index:Int,file:StaticString=#filePath,line:UInt=#line) {
            XCTAssertEqual(panel.appGridIndexForKeyboardTesting,index,file:file,line:line)
            XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,"app:\(apps[index].url.path)",file:file,line:line)
        }
        XCTAssertEqual(panel.appGridColumnsForKeyboardTesting,6)
        selected(0)
        try right();selected(1)
        try down();selected(7)
        try left();selected(6)
        try up();selected(0)
        for _ in 0..<5 {try right(true)}
        selected(5)
        for _ in 0..<6 {try down()}
        selected(40)
        XCTAssertEqual(panel.visibleSelectedAppForKeyboardTesting,apps[40].url,"Offscreen selection must scroll and mount")
        try down();selected(40)
        try up();selected(35) // Ragged final row retains the intended column.
        try key(36,"\r")
        try key(36,"\r",mods:.command)
        try key(36,"\r",repeatKey:true)
        XCTAssertEqual(actions.count,2)
        XCTAssertEqual(actions.map{$0.0},[apps[35].url,apps[35].url])
        XCTAssertEqual(actions.map{$0.1},[false,true])
        panel.setSyntheticAppGridWidthForKeyboardTesting(580)
        XCTAssertEqual(panel.appGridColumnsForKeyboardTesting,5)
        selected(35)
        try up();selected(30)
        panel.setSyntheticAppGridWidthForKeyboardTesting(751)
        XCTAssertEqual(panel.appGridColumnsForKeyboardTesting,6)
        for _ in 0..<18 { try left(true) }
        selected(12)
        // Exercise filtering via the real field editor. A matching selected ID
        // survives the immediate rebuild and the debounced search.
        editor.insertText("App 1",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        XCTAssertEqual(input.stringValue,"App 1")
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,"app:\(apps[12].url.path)")
        XCTAssertEqual(panel.appGridIndexForKeyboardTesting,2)
        editor.setSelectedRange(NSRange(location:editor.string.utf16.count,length:0))
        let caret=editor.selectedRange().location
        try left()
        XCTAssertEqual(panel.appGridIndexForKeyboardTesting,2,"Filtered text editing keeps horizontal caret semantics")
        XCTAssertLessThan(editor.selectedRange().location,caret)
        try down();XCTAssertEqual(panel.appGridIndexForKeyboardTesting,8)
        try right();XCTAssertEqual(panel.appGridIndexForKeyboardTesting,9)
        try key(123,"\u{F702}",mods:[.option,.numericPad,.function])
        XCTAssertEqual(panel.appGridIndexForKeyboardTesting,9,"Modified arrows are text editing, not grid navigation")
        // Active marked text must stay owned by the IME even if a field-editor
        // command callback occurs during the physical key dispatch.
        editor.setMarkedText("App",selectedRange:NSRange(location:3,length:0),
                             replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        XCTAssertTrue(editor.hasMarkedText())
        let duringIME=panel.appGridIndexForKeyboardTesting
        try up()
        XCTAssertEqual(panel.appGridIndexForKeyboardTesting,duringIME)
        editor.unmarkText()
        // App-index updates/reordering must not reset a still-matching ID.
        let preserved=panel.selectedSearchResultIDForBenchmark
        panel.replaceSyntheticAppsForKeyboardTesting(Array(apps.reversed()))
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,preserved)
        try key(53,"\u{1B}")
        XCTAssertFalse(panel.appGridExpandedForKeyboardTesting)
        XCTAssertEqual(actions.count,2)
        print("SPOTLIGHT_APPS_PHYSICAL_KEYS fourWay=true repeat=true ragged=true scrolled=true responsive=true fieldEditor=true IME=true launchesIntercepted=\(actions.count)")
    }
    #endif

    @MainActor
    func testSpotlightUsesAnUnwrappedPredicateForEitherFieldAlone() throws {
        let name = try XCTUnwrap(SpotlightSearchPanel.textPredicate(
            keyword: "sample", searchName: true, searchContents: false
        ))
        let contents = try XCTUnwrap(SpotlightSearchPanel.textPredicate(
            keyword: "sample", searchName: false, searchContents: true
        ))
        XCTAssertFalse(name is NSCompoundPredicate)
        XCTAssertTrue(name.predicateFormat.contains("kMDItemFSName"))
        XCTAssertFalse(contents is NSCompoundPredicate)
        XCTAssertTrue(contents.predicateFormat.contains("kMDItemTextContent"))

        let both = SpotlightSearchPanel.textPredicate(keyword: "sample", searchName: true, searchContents: true) as? NSCompoundPredicate
        XCTAssertEqual(both?.compoundPredicateType, .or)
        XCTAssertEqual(both?.subpredicates.count, 2)
        XCTAssertNil(SpotlightSearchPanel.textPredicate(keyword: "sample", searchName: false, searchContents: false))
    }
}

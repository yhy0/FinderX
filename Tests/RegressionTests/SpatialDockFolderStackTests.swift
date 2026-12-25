import AppKit
import XCTest
@testable import FinderX

final class SpatialDockFolderStackTests:XCTestCase {
    func testNativeFolderPreferencesAndLegacyMigrationAreIndependent() throws {
        let style=SpatialDockFolderStyle.native(["displayas":0,"arrangement":2,"showas":1])
        XCTAssertEqual(style.display,.stack);XCTAssertEqual(style.sort,.dateAdded);XCTAssertEqual(style.view,.fan)
        XCTAssertEqual(SpatialDockFolderStyle.native(["displayas":1]).display,.folder)
        let suite="FinderX.DockFolderFixture."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let old=Data("""
        [{"kind":"folder","path":"/tmp/Downloads","title":"Downloads"},{"kind":"application","path":"/Applications/Custom.app","title":"Custom"}]
        """.utf8)
        defaults.set(old,forKey:SpatialDockPinsStore.key)
        let store=SpatialDockPinsStore(defaults:defaults)
        let native=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:"/tmp/Downloads"),kind:.folder,folderStyle:style))
        let extra=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:"/tmp/Other"),kind:.folder))
        var reads=0
        let pins=store.loadOrImport(persist:true){reads+=1;return [native,extra]}
        XCTAssertEqual(pins.map(\.path),["/Applications/Custom.app","/tmp/Downloads"])
        XCTAssertEqual(pins.last?.folderStyle,style)
        _=store.loadOrImport(persist:true){reads+=1;return []}
        XCTAssertEqual(reads,1)
    }

    func testFinderAnchorIsReplacedOnlyInSpatialDock() throws {
        let native=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:"/System/Library/CoreServices/Finder.app"),kind:.application))
        let ours=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:"/Applications/Finder X.app"),kind:.application,bundleID:"com.local.FinderX"))
        let other=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:"/Applications/Other.app"),kind:.application))
        XCTAssertEqual(SpatialDockPinsStore.replacingNativeFinder(in:[native,other],with:ours),[ours,other])
        XCTAssertEqual(SpatialDockPinsStore.replacingNativeFinder(in:[native,other,ours],with:ours),[other,ours])
        XCTAssertEqual(SpatialDockPinsStore.replacingNativeFinder(in:[other],with:ours),[other])
        let apps=[SpatialDockAppDescriptor(pid:1,path:native.path,title:"Finder",bundleID:"com.apple.finder"),
                  SpatialDockAppDescriptor(pid:2,path:ours.path,title:"Finder X",bundleID:"com.local.FinderX"),
                  SpatialDockAppDescriptor(pid:3,path:other.path,title:"Finder",bundleID:"example.other")]
        let groups=apps.map{SpatialDockAppGroup(pid:$0.pid,windows:[SpatialDockWindow(id:UInt32($0.pid),pid:$0.pid,bounds:CGRect(x:0,y:0,width:400,height:400))])}
        let rail=SpatialDockRailPolicy.compose(pins:[native,ours],groups:groups,applications:apps,hideNativeFinder:true)
        XCTAssertFalse(rail.contains{ $0.group?.pid == 1 || $0.pin?.isNativeFinder == true })
        XCTAssertTrue(rail.contains{$0.group?.pid==2})
        XCTAssertTrue(rail.contains{$0.group?.pid==3})
    }

    @MainActor
    func testFolderPreviewUpdatesViaWatcherAndCreatesRealRaster() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderXStack-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let a=root.appendingPathComponent("A.txt"),b=root.appendingPathComponent("B.txt")
        try Data("fixture".utf8).write(to:b);try Data("fixture".utf8).write(to:a)
        try Data("hidden".utf8).write(to:root.appendingPathComponent(".secret"))
        let child=root.appendingPathComponent("Z",isDirectory:true)
        try FileManager.default.createDirectory(at:child,withIntermediateDirectories:true)
        try Data("nested".utf8).write(to:child.appendingPathComponent("Nested.txt"))
        let pin=try XCTUnwrap(SpatialDockPin.make(url:root,kind:.folder))
        let values=SpatialDockFolderContents.items(at:root,style:SpatialDockFolderStyle())
        XCTAssertEqual(values.map{$0.url.lastPathComponent},["A.txt","B.txt","Z"])
        let cache=SpatialDockFolderStacks()
        defer {cache.stop()}
        cache.sync(pins:[pin])
        let timeout=Date().addingTimeInterval(4)
        while cache.preview(pin)==nil && Date()<timeout {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        let image=try XCTUnwrap(cache.preview(pin))
        XCTAssertEqual(image.width,256);XCTAssertEqual(image.height,256)
        let first=cache.items(pin)
        cache.sync(pins:[pin])
        XCTAssertTrue(cache.preview(pin)===image)
        try Data("fixture".utf8).write(to:root.appendingPathComponent("0.txt"))
        let deadline=Date().addingTimeInterval(4)
        while cache.items(pin)?.first?.url.lastPathComponent != "0.txt" && Date()<deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.03))
        }
        XCTAssertNotEqual(cache.items(pin)?.map(\.url),first?.map(\.url))
        XCTAssertEqual(cache.items(pin)?.first?.url.lastPathComponent,"0.txt")
        XCTAssertFalse(cache.preview(pin)===image)
        cache.stop();XCTAssertNil(cache.preview(pin))
    }

    @MainActor
    func testLiveGridPopoverOpensAndClosesFromNativeRail() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_FOLDER_LIVE"]=="1" else {throw XCTSkip("Opt-in native transient popover")}
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderXGrid-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        for i in 0..<18 {try Data("fixture".utf8).write(to:root.appendingPathComponent("Document-\(i).txt"))}
        let pin=try XCTUnwrap(SpatialDockPin.make(url:root,kind:.folder))
        let values=SpatialDockFolderContents.items(at:root,style:SpatialDockFolderStyle())
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer {panel.close()}
        let rail=SpatialDockRailPolicy.compose(pins:[pin],groups:[],applications:[])
        panel.renderRail(rail,media:nil,on:screen,icon:{_ in NSImage(systemSymbolName:"folder",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)})
        let grid=SpatialDockFolderGrid()
        var closed=false
        grid.present(pin:pin,items:values,from:panel.bar,anchor:CGRect(x:20,y:10,width:48,height:48),artwork:{_ in nil},onClose:{closed=true})
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        XCTAssertTrue(grid.isPresented)
        grid.close()
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        XCTAssertTrue(closed)
        XCTAssertFalse(grid.isPresented)
        print("SPATIAL_STACK_GRID entries=\(values.count) presentedAndClosed=\(closed)")
    }

    @MainActor
    func testLiveNativeStackConfigurationAndPreviewWithoutPrintingFiles() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_FOLDER_LIVE"]=="1" else {throw XCTSkip("Opt-in local native stack read-only")}
        let pins=SpatialDockNativePins.read().filter{$0.kind == .folder}
        let stackPins=pins.filter{$0.folderStyle?.display == .stack}
        guard !stackPins.isEmpty else{throw XCTSkip("No native stack config")}
        let cache=SpatialDockFolderStacks();defer{cache.stop()}
        cache.sync(pins:stackPins)
        let deadline=Date().addingTimeInterval(5)
        while stackPins.contains(where:{cache.items($0)==nil}) && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        XCTAssertFalse(stackPins.contains(where:{cache.items($0)==nil}))
        for pin in stackPins where cache.items(pin)?.isEmpty==false {
            XCTAssertNotNil(cache.preview(pin))
        }
        print("SPATIAL_STACK_LIVE folders=\(pins.count) stack=\(stackPins.count) preview=\(stackPins.filter{cache.preview($0) != nil}.count)")
        if ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_STACK_QA"]=="1",
           let apps=stackPins.first(where:{ $0.path == "/Applications" }),let image=cache.preview(apps) {
            let rep=NSBitmapImageRep(cgImage:image)
            let bytes=try XCTUnwrap(rep.representation(using:.png,properties:[:]))
            try bytes.write(to:FileManager.default.temporaryDirectory.appendingPathComponent("FinderXApplicationsStackQA.png"))
            print("SPATIAL_STACK_APP_QA top=\(cache.items(apps)?.first?.title ?? "")")
        }
    }
}

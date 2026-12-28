import AppKit
import ApplicationServices

import XCTest
@testable import FinderX

final class SpatialDockBadgeTests: XCTestCase {
    private let a = SpatialDockAppDescriptor(pid: 11, path: "/Applications/A.app", title: "A", bundleID: "fixture.a")
    private let copy = SpatialDockAppDescriptor(pid: 12, path: "/Applications/Other/A.app", title: "A", bundleID: "fixture.a")
    private let b = SpatialDockAppDescriptor(pid: 13, path: "/Applications/B.app", title: "B", bundleID: "fixture.b")

    func testExactNativeInstalledPathNotTitleOrAmbiguousBundle() throws {
        let records = [
            SpatialDockNativeTileRecord(path: a.path!, bundleID: a.bundleID, badge: "1", isRunning: true),
            .init(path: copy.path!, bundleID: copy.bundleID, badge: nil, isRunning: true),
            .init(path: b.path!, bundleID: b.bundleID, badge: "99+", isRunning: true)
        ]
        let snapshot = SpatialDockNativeTileSnapshot(records: records)
        XCTAssertEqual(snapshot.record(path: a.path, bundleID: a.bundleID)?.badge, "1")
        XCTAssertNil(snapshot.record(path: copy.path, bundleID: copy.bundleID)?.badge)
        XCTAssertNil(snapshot.record(path: "/Applications/Missing/A.app", bundleID: a.bundleID))
        XCTAssertNil(snapshot.record(path: nil, bundleID: a.bundleID), "Two installed copies must not be conflated")
        XCTAssertEqual(snapshot.record(path: nil, bundleID: b.bundleID)?.badge, "99+")
        let conflicting = SpatialDockNativeTileSnapshot(records: records + [.init(path: a.path!, bundleID: a.bundleID, badge: "4", isRunning: true)])
        XCTAssertNil(conflicting.record(path: a.path,bundleID: a.bundleID))
    }

    func testProjectionPreservesMembershipPinsFullscreenAndClearsNativeLabels() throws {
        let pin = try XCTUnwrap(SpatialDockPin.make(url: URL(fileURLWithPath: a.path!), kind: .application, title: "A", bundleID: a.bundleID))
        let folder = try XCTUnwrap(SpatialDockPin.make(url: URL(fileURLWithPath: "/tmp"), kind: .folder, title: "Folder"))
        let group = SpatialDockAppGroup(pid: b.pid, windows: [
            .init(id: 90, pid: b.pid, bounds: CGRect(x: 0,y: 0,width: 900,height: 600),scopeSpaceID: 2)
        ])
        let items = SpatialDockRailPolicy.compose(pins: [pin,folder], groups: [group], applications: [a,copy,b],
                                                 fullscreenGroups:[group])
        let snapshot = SpatialDockNativeTileSnapshot(records:[
            .init(path:a.path!,bundleID:a.bundleID,badge:"0",isRunning:true),
            .init(path:b.path!,bundleID:b.bundleID,badge:"NEW",isRunning:true)
        ])
        let projected = SpatialDockBadgePolicy.project(items, applications: [a,copy,b], snapshot: snapshot)
        XCTAssertEqual(projected.map(\.id),items.map(\.id))
        XCTAssertEqual(projected.first { $0.id == pin.id }?.notificationBadge,"0")
        XCTAssertEqual(projected.first { $0.id == .fullscreen(b.pid) }?.notificationBadge,"NEW")
        XCTAssertNil(projected.first { $0.id == folder.id }?.notificationBadge)
        XCTAssertNil(projected.first { $0.id == .trash }?.notificationBadge)
        XCTAssertEqual(SpatialDockBadgePolicy.project(projected,applications:[a,copy,b],snapshot:.empty),items)
        let fullscreen = SpatialDockRailPolicy.composeUnifiedApplications(pins:[pin],applications:[a,copy,b])
        let native = SpatialDockBadgePolicy.project(fullscreen,applications:[a,copy,b],snapshot:snapshot)
        XCTAssertEqual(native.map(\.id),fullscreen.map(\.id))
        XCTAssertNil(native.first{$0.id == .process(copy.pid)}?.notificationBadge)
        XCTAssertEqual(native.first{$0.id == .process(b.pid)}?.notificationBadge,"NEW")
    }

    func testStatusValueIsNotGuessedAndCustomLabelsRemainBounded() {
        XCTAssertNil(SpatialDockBadgePolicy.normalized(" \n\t "))
        XCTAssertEqual(SpatialDockBadgePolicy.normalized(" 99+ "), "99+")
        XCTAssertEqual(SpatialDockBadgePolicy.normalized("0"), "0")
        XCTAssertEqual(SpatialDockBadgePolicy.normalized("N\u{0001}EW"), "NEW")
        XCTAssertEqual(SpatialDockBadgePolicy.display("12345"), "123…")
        XCTAssertEqual(SpatialDockBadgePolicy.normalized(String(repeating:"x",count:200))?.count,64)
    }

    func testUnavailableNativeSnapshotRetainsBrieflyThenClearsAndRecovers() {
        let badge = SpatialDockNativeTileSnapshot(records:[.init(path:a.path!,bundleID:a.bundleID,badge:"17",isRunning:true)])
        var retention = SpatialDockNativeTileRetentionState()
        XCTAssertEqual(retention.resolve(.unavailable,now:1),.empty)
        XCTAssertEqual(retention.resolve(.snapshot(badge),now:10),badge)
        XCTAssertNil(retention.resolve(.unavailable,now:11))
        XCTAssertEqual(retention.entries[a.path!]?.lastSuccess,10)
        XCTAssertEqual(retention.resolve(.unavailable,now:12.5),.empty)
        XCTAssertEqual(retention.resolve(.snapshot(badge),now:13),badge)
        XCTAssertEqual(retention.resolve(.denied,now:13.1),.empty)
        XCTAssertTrue(retention.entries.isEmpty)
        XCTAssertEqual(retention.resolve(.snapshot(badge),now:15),badge)
    }

    private func axFailure(_ error: AXError) -> AXValue {
        var error = error
        return AXValueCreate(.axError, &error)!
    }

    private func appTile(_ app: SpatialDockAppDescriptor, badge: AnyObject) -> [AnyObject] {
        ["AXApplicationDockItem" as NSString, URL(fileURLWithPath: app.path!) as NSURL,
         badge, NSNumber(value: true)]
    }

    private func scan(_ tiles: [[AnyObject]?]) -> SpatialDockNativeTileSample {
        var scan = SpatialDockNativeTileScan()
        for tile in tiles {
            scan.append(tile) { url in
                [a,copy,b].first { $0.path == url.standardizedFileURL.path }?.bundleID
            }
        }
        return scan.finish()
    }

    func testMissingApplicationIdentityIsPartialAndDoesNotClearOtherBadges() {
        var retention = SpatialDockNativeTileRetentionState()
        _ = retention.resolve(scan([appTile(a,badge:"5" as NSString),appTile(b,badge:"2" as NSString)]),now:10)

        // These are all samples the old reader treated as a complete scan.
        // A known application without a valid URL, or a tile without a
        // positively identified subrole, cannot prove A was removed.
        for missing in [axFailure(.noValue) as AnyObject, axFailure(.attributeUnsupported) as AnyObject, NSNull()] {
            let missingURL: [AnyObject] = ["AXApplicationDockItem" as NSString, missing, NSNull(), NSNull()]
            let missingSubrole: [AnyObject] = [missing, NSNull(), NSNull(), NSNull()]
            for tile in [missingURL, missingSubrole] {
                let result = scan([tile, appTile(b,badge:"9" as NSString)])
                guard case .partial(_,let failedPaths,let unknown) = result else {
                    XCTFail("Missing identity must not be treated as complete")
                    continue
                }
                XCTAssertTrue(unknown)
                XCTAssertTrue(failedPaths.isEmpty)
                let retained = retention.resolve(result,now:11)
                XCTAssertEqual(retained?.record(path:a.path,bundleID:a.bundleID)?.badge,"5")
                XCTAssertEqual(retained?.record(path:b.path,bundleID:b.bundleID)?.badge,"9")
            }
        }
        let result = scan([["AXUnknown" as NSString,NSNull(),NSNull(),NSNull()],appTile(b,badge:"7" as NSString)])
        guard case .partial(_,_,let unknown) = result else { return XCTFail("Unknown subrole must remain conservative") }
        XCTAssertTrue(unknown)
        let expired = retention.resolve(result,now:12.5)
        XCTAssertNil(expired?.record(path:a.path,bundleID:a.bundleID))
        XCTAssertEqual(expired?.record(path:b.path,bundleID:b.bundleID)?.badge,"7")
    }

    func testKnownNonApplicationItemsProveRemovalAndKnownFailureOnlyRetainsThatPath() {
        let nonApp: [AnyObject] = ["AXSeparatorDockItem" as NSString,NSNull(),NSNull(),NSNull()]
        var retention = SpatialDockNativeTileRetentionState()
        _ = retention.resolve(scan([appTile(a,badge:"5" as NSString),appTile(b,badge:"9" as NSString)]),now:10)

        // All app identities are accounted for; B has really disappeared.
        // A's badge IPC failed despite its URL being valid.
        let partial = scan([nonApp,appTile(a,badge:axFailure(.cannotComplete))])
        guard case .partial(let snap,let failedPaths,let unknown) = partial else { return XCTFail("Known failed path must stay distinct from unrelated removal") }
        XCTAssertTrue(snap.records.isEmpty)
        XCTAssertEqual(failedPaths,[a.path!])
        XCTAssertFalse(unknown)
        let retained = retention.resolve(partial,now:11)
        XCTAssertEqual(retained?.record(path:a.path,bundleID:a.bundleID)?.badge,"5")
        XCTAssertNil(retained?.record(path:b.path,bundleID:b.bundleID))
        XCTAssertEqual(retention.resolve(partial,now:12.5),.empty)

        // AX noValue is ordinary absence *for the badge*, unlike identity.
        let cleared = scan([appTile(a,badge:axFailure(.noValue)),nonApp])
        guard case .snapshot(let clearedSnapshot) = cleared else { return XCTFail("An absent badge is a healthy read") }
        XCTAssertNotNil(clearedSnapshot.record(path:a.path,bundleID:a.bundleID))
        XCTAssertNil(clearedSnapshot.record(path:a.path,bundleID:a.bundleID)?.badge)
        _ = retention.resolve(cleared,now:13)
        XCTAssertEqual(scan([nonApp]),.snapshot(.empty))
        XCTAssertEqual(retention.resolve(scan([nonApp]),now:13.1),.empty)
    }

    func testDuplicatePathPartialReadCannotManufactureAnUnambiguousBadge() {
        var retention = SpatialDockNativeTileRetentionState()
        let conflicting = scan([appTile(a,badge:"1" as NSString),appTile(a,badge:"4" as NSString),appTile(b,badge:"2" as NSString)])
        XCTAssertNil(retention.resolve(conflicting,now:10)?.record(path:a.path,bundleID:a.bundleID))
        let partial = scan([appTile(a,badge:"1" as NSString),appTile(a,badge:axFailure(.cannotComplete)),appTile(b,badge:"9" as NSString)])
        let retained = retention.resolve(partial,now:11)
        XCTAssertNil(retained?.record(path:a.path,bundleID:a.bundleID))
        XCTAssertEqual(retention.entries[a.path!]?.records.count,2)
        XCTAssertEqual(retention.entries[a.path!]?.lastSuccess,10)
        XCTAssertEqual(retained?.record(path:b.path,bundleID:b.bundleID)?.badge,"9")
        _ = retention.resolve(partial,now:12.5)
        XCTAssertNil(retention.entries[a.path!])
        let recovered = retention.resolve(scan([appTile(a,badge:"1" as NSString),appTile(b,badge:"6" as NSString)]),now:13)
        XCTAssertEqual(recovered?.record(path:a.path,bundleID:a.bundleID)?.badge,"1")
    }

    func testPerAppNativeTileRetentionIsolatesFailuresExpiryAndRecovery() {
        let recA1 = SpatialDockNativeTileRecord(path: a.path!, bundleID: a.bundleID, badge: "5", isRunning: true)
        let recB1 = SpatialDockNativeTileRecord(path: b.path!, bundleID: b.bundleID, badge: "2", isRunning: true)
        let recB2 = SpatialDockNativeTileRecord(path: b.path!, bundleID: b.bundleID, badge: "9", isRunning: true)
        let recA2 = SpatialDockNativeTileRecord(path: a.path!, bundleID: a.bundleID, badge: "6", isRunning: true)

        var state = SpatialDockNativeTileRetentionState()
        // t=10: initial complete snapshot with both A and B.
        let initial = state.resolve(.snapshot(.init(records: [recA1, recB1])), now: 10)
        XCTAssertEqual(initial?.record(path: a.path, bundleID: a.bundleID)?.badge, "5")
        XCTAssertEqual(initial?.record(path: b.path, bundleID: b.bundleID)?.badge, "2")

        // t=11: A fails AX attribute read, while B updates to "9".
        // A must retain "5" independently while B immediately reflects "9".
        let partial1 = state.resolve(
            .partial(.init(records: [recB2]), failedPaths: [SpatialDockNativeTileSnapshot.pathKey(a.path!)], hasUnidentifiedFailure: false),
            now: 11
        )
        XCTAssertEqual(partial1?.record(path: a.path, bundleID: a.bundleID)?.badge, "5")
        XCTAssertEqual(partial1?.record(path: b.path, bundleID: b.bundleID)?.badge, "9")

        // t=12.6: A has now exceeded the 2.5s window since t=10, while B is fresh (updated at t=11 and t=12.6).
        // Only A expires; B stays intact.
        let partial2 = state.resolve(
            .partial(.init(records: [recB2]), failedPaths: [SpatialDockNativeTileSnapshot.pathKey(a.path!)], hasUnidentifiedFailure: false),
            now: 12.6
        )
        XCTAssertNil(partial2?.record(path: a.path, bundleID: a.bundleID))
        XCTAssertEqual(partial2?.record(path: b.path, bundleID: b.bundleID)?.badge, "9")

        // t=13.0: A recovers with "6".
        let recovered = state.resolve(.snapshot(.init(records: [recA2, recB2])), now: 13.0)
        XCTAssertEqual(recovered?.record(path: a.path, bundleID: a.bundleID)?.badge, "6")
        XCTAssertEqual(recovered?.record(path: b.path, bundleID: b.bundleID)?.badge, "9")

        // t=13.5: AX denied clears all apps immediately.
        XCTAssertEqual(state.resolve(.denied, now: 13.5), .empty)
    }

    @MainActor
    func testArtworkContrastSizeAndActualNativeBadgeLayerReuse() throws {
        _ = NSApplication.shared
        func contrast(_ color: CGColor) throws -> CGFloat {
            let rgb=try XCTUnwrap(color.components)
            func linear(_ value:CGFloat)->CGFloat {value <= 0.04045 ? value/12.92 : pow((value+0.055)/1.055,2.4)}
            let lum=0.2126*linear(rgb[0])+0.7152*linear(rgb[1])+0.0722*linear(rgb[2])
            return 1.05/(lum+0.05)
        }
        // Native warm red measures roughly 3.5–3.8:1 against white.
        // Increased Contrast restores >4.5 rather than recoloring all users.
        for color in [SpatialDockBadgeArtwork.topRed,SpatialDockBadgeArtwork.bottomRed] {
            XCTAssertGreaterThanOrEqual(try contrast(color),3.5)
        }
        for color in [SpatialDockBadgeArtwork.accessibleTopRed,SpatialDockBadgeArtwork.accessibleBottomRed] {
            XCTAssertGreaterThanOrEqual(try contrast(color),4.5)
        }
        for side: CGFloat in [32,40,48] {
            let single = try XCTUnwrap(SpatialDockBadgeArtwork.render("2",side:side))
            XCTAssertEqual(single.frame.width,single.frame.height,accuracy:0.01)
            XCTAssertEqual(single.frame.midX/side,0.81,accuracy:0.02)
            XCTAssertEqual(single.frame.midY/side,0.19,accuracy:0.01)
            for value in ["1","99+","NEW","0","12345","测试测试","😀😀😀😀"] {
                let art = try XCTUnwrap(SpatialDockBadgeArtwork.render(value,side:side))
                XCTAssertGreaterThanOrEqual(art.frame.height,13)
                XCTAssertEqual(art.frame.maxX,single.frame.maxX,accuracy:0.01)
                XCTAssertGreaterThanOrEqual(art.frame.minX,0)
                XCTAssertLessThanOrEqual(art.frame.maxX,side+0.01)
                XCTAssertEqual(art.frame.midY,single.frame.midY,accuracy:0.01)
                XCTAssertGreaterThan(art.image.width,Int(art.frame.width)*2)
                XCTAssertEqual(art.displayText,SpatialDockBadgePolicy.display(value))
            }
        }
        let bar = SpatialDockBarView(frame:CGRect(x:0,y:0,width:300,height:SpatialDockMagnification.baseHeight))
        defer { bar.releaseResources() }
        let item = SpatialDockRailItem.dynamic(.init(pid:a.pid,windows:[]),name:"Fixture A")
        bar.renderRail([item],media:nil,availableWidth:300,icon:{_ in nil})
        let before = try XCTUnwrap(bar.nativeBadgeTileForTesting(item.id))
        XCTAssertNil(before.label)
        let snap = SpatialDockNativeTileSnapshot(records:[.init(path:a.path!,bundleID:a.bundleID,badge:"1",isRunning:true)])
        bar.updateNativeBadges(snap,applications:[a])
        let after = try XCTUnwrap(bar.nativeBadgeTileForTesting(item.id))
        XCTAssertEqual(after.identity,before.identity)
        XCTAssertEqual(after.label,"1")
        XCTAssertNotNil(after.frame)
        XCTAssertTrue(after.artworkChild,"Badge follows actual artwork and attention bounce")
        XCTAssertTrue(after.accessibilityLabel?.contains("1") == true)
        for _ in 0..<10 {bar.updateNativeBadges(snap,applications:[a])}
        XCTAssertEqual(bar.nativeBadgeTileForTesting(item.id)?.rasterCount,after.rasterCount)
        // macOS 27 currently aliases explicit high-contrast NSAppearance
        // names to ordinary Aqua. Exercise the actual raster update with
        // the authoritative NSWorkspace contrast setting seam instead.
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        bar.setNativeBadgeContrastForTesting(!contrast)
        let highContrastChange = try XCTUnwrap(bar.nativeBadgeTileForTesting(item.id))
        XCTAssertEqual(highContrastChange.identity,after.identity)
        XCTAssertEqual(highContrastChange.frame,after.frame)
        XCTAssertEqual(highContrastChange.rasterCount,after.rasterCount+1)
        bar.setNativeBadgeContrastForTesting(!contrast)
        XCTAssertEqual(bar.nativeBadgeTileForTesting(item.id)?.rasterCount,highContrastChange.rasterCount)
        bar.setNativeBadgeContrastForTesting(contrast)
        XCTAssertEqual(bar.nativeBadgeTileForTesting(item.id)?.rasterCount,highContrastChange.rasterCount+1)

        bar.updateNativeBadges(.empty,applications:[a])
        let cleared = try XCTUnwrap(bar.nativeBadgeTileForTesting(item.id))
        XCTAssertEqual(cleared.identity,after.identity)
        XCTAssertNil(cleared.label)
        XCTAssertNil(cleared.frame)
    }

    #if DEBUG
    @MainActor
    func testIsolatedBadgeTileRenderingAtRestAndZoom() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame:CGRect(x:0,y:0,width:300,height:SpatialDockMagnification.expandedHeight))
        defer { bar.releaseResources() }
        let item = SpatialDockRailItem.dynamic(.init(pid:a.pid,windows:[]),name:"Fixture")
        let icon = try XCTUnwrap(SpatialDockIconRaster.image(NSWorkspace.shared.icon(forFile:"/System/Applications/Messages.app")))
        bar.renderRail([item],media:nil,availableWidth:300,icon:{_ in icon})
        let captureDir = ProcessInfo.processInfo.environment["FINDERX_BADGE_CAPTURE_OFFSCREEN_DIR"]
        let fixture: NSPanel?
        if captureDir != nil, CGPreflightScreenCaptureAccess(), let screen = NSScreen.main {
            // Opaque, non-activating test window; capture only this window ID.
            // It never moves the physical pointer or modifies the real Dock.
            let panel = NSPanel(contentRect:CGRect(x:screen.frame.midX-150,y:screen.frame.midY-62,width:300,height:124),
                                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = true
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .floating
            panel.contentView = bar
            panel.orderFrontRegardless()
            fixture = panel
        } else {
            fixture = nil
        }
        defer { fixture?.orderOut(nil); fixture?.close() }
        let foregroundBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for (name, appearance) in [("light",NSAppearance.Name.aqua),("dark",.darkAqua)] {
            bar.appearance = NSAppearance(named:appearance)
            fixture?.appearance = NSAppearance(named:appearance)
            fixture?.backgroundColor = name == "light" ? NSColor(srgbRed:0.82,green:0.86,blue:0.91,alpha:1)
                                                        : NSColor(srgbRed:0.18,green:0.23,blue:0.30,alpha:1)
            for badge in ["2","99+","12345"] {
                let snapshot = SpatialDockNativeTileSnapshot(records:[.init(path:a.path!,bundleID:a.bundleID,badge:badge,isRunning:true)])
                bar.updateNativeBadges(snapshot,applications:[a])
                bar.setNativeBadgeFixturePointerForTesting(nil)
                let resting = try XCTUnwrap(bar.nativeBadgeFixtureModelFrameForTesting(item.id))
                let before = try XCTUnwrap(bar.nativeBadgeTileForTesting(item.id))
                for zoom in [false,true] {
                    bar.setNativeBadgeFixturePointerForTesting(zoom ? resting.midX : nil)
                    let current = try XCTUnwrap(bar.nativeBadgeTileForTesting(item.id))
                    XCTAssertEqual(current.identity,before.identity)
                    XCTAssertEqual(current.frame,before.frame)
                    XCTAssertEqual(current.rasterCount,before.rasterCount)
                    let placed = try XCTUnwrap(bar.nativeBadgeFixtureModelFrameForTesting(item.id))
                    if !FinderMotion.shouldReduceMotion && zoom {
                        XCTAssertGreaterThan(placed.width,resting.width)
                    } else {
                        XCTAssertEqual(placed.width,resting.width,accuracy:0.05)
                    }
                    guard let dir = captureDir, let fixture else { continue }
                    let file = dir+"/badge-\(name)-\(badge)-\(zoom ? "zoom" : "rest").png"
                    try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
                    RunLoop.main.run(until:Date().addingTimeInterval(0.10))
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
                    capture.arguments = ["-x","-o","-l","\(fixture.windowNumber)",file]
                    try capture.run(); capture.waitUntilExit()
                    XCTAssertEqual(capture.terminationStatus,0)
                    let bitmap = try XCTUnwrap(NSBitmapImageRep(data:Data(contentsOf:URL(fileURLWithPath:file))))
                    var redPixels = 0
                    var minRedX = bitmap.pixelsWide, minRedY = bitmap.pixelsHigh, maxRedX = 0, maxRedY = 0
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            guard let color = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),
                                  color.redComponent>0.65,
                                  color.redComponent-color.greenComponent>0.25,
                                  color.redComponent-color.blueComponent>0.22 else { continue }
                            redPixels += 1
                            minRedX=min(minRedX,x); minRedY=min(minRedY,y)
                            maxRedX=max(maxRedX,x); maxRedY=max(maxRedY,y)
                        }
                    }
                    XCTAssertGreaterThan(redPixels,20,"The captured real tile must show its notification badge")
                    let scale = CGFloat(bitmap.pixelsWide)/bar.bounds.width
                    let badgeFrame = try XCTUnwrap(current.frame)
                    let badgeScale = placed.width/resting.width
                    let expectedRight = (placed.minX + badgeFrame.maxX*badgeScale)*scale
                    let expectedMidY = (bar.bounds.height-placed.maxY+badgeFrame.midY*badgeScale)*scale
                    XCTAssertEqual(CGFloat(maxRedX),expectedRight,accuracy:5)
                    XCTAssertEqual(CGFloat(minRedY+maxRedY)/2,expectedMidY,accuracy:5)
                    XCTAssertEqual(CGFloat(maxRedY-minRedY+1),badgeFrame.height*badgeScale*scale,accuracy:4)
                    XCTAssertGreaterThan(maxRedX,minRedX)
                    XCTAssertGreaterThan(maxRedY,minRedY)

                }
            }
        }
        if let fixture { XCTAssertFalse(fixture.isKeyWindow) }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != foregroundBefore {
            XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,ProcessInfo.processInfo.processIdentifier)
        }
    }

    private func stopDisposableFixture(_ child: Process, commandURL: URL) {
        try? "quit".write(to:commandURL,atomically:true,encoding:.utf8)
        if child.isRunning { Thread.sleep(forTimeInterval:0.30) }
        if child.isRunning { child.terminate() }
        child.waitUntilExit()
    }

    @MainActor
    func testRealNativeDockBadgeLifecycleAndIsolatedRailRendering() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_BADGE_NATIVE"] == "1" else {
            throw XCTSkip("Opt-in temporary native Dock app fixture")
        }
        guard AXIsProcessTrusted() else { throw XCTSkip("Accessibility access unavailable") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let id = try XCTUnwrap(SpatialDockController.displayID(screen))
        let pidBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FinderXBadgeQA-"+UUID().uuidString, isDirectory:true)
        let bundle = root.appendingPathComponent("FinderXBadgeQA.app")
        let executable = bundle.appendingPathComponent("Contents/MacOS/Fixture")
        let commandURL = root.appendingPathComponent("command")
        try FileManager.default.createDirectory(at:executable.deletingLastPathComponent(),withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let bid = "com.local.FinderX.BadgeQA."+UUID().uuidString.lowercased()
        let info:[String:Any] = ["CFBundleIdentifier":bid,"CFBundleName":"FinderX Badge QA","CFBundleExecutable":"Fixture","CFBundlePackageType":"APPL"]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:bundle.appendingPathComponent("Contents/Info.plist"))
        let source = root.appendingPathComponent("Fixture.m")
        try """
        #import <AppKit/AppKit.h>
        int main(int argc, const char **argv) {
          @autoreleasepool {
            if (argc != 2) return 1;
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
            [NSApp finishLaunching];
            NSString *input=[[NSString stringWithUTF8String:argv[1]] stringByAppendingPathComponent:@"command"];
            __block NSString *prior=@"";
            NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:35];
            [NSTimer scheduledTimerWithTimeInterval:.03 repeats:YES block:^(NSTimer *timer) {
              if ([deadline timeIntervalSinceNow]<0) {[NSApp terminate:nil];return;}
              NSString *cmd=[NSString stringWithContentsOfFile:input encoding:NSUTF8StringEncoding error:NULL];
              if (!cmd || [cmd isEqualToString:prior]) return;
              prior=cmd;
              if ([cmd isEqualToString:@"quit"]) {[NSApp terminate:nil];return;}
              NSApp.dockTile.badgeLabel=[cmd isEqualToString:@"clear"] ? nil : cmd;
              [NSApp.dockTile display];
            }];
            [NSApp run];
          }
          return 0;
        }
        """.write(to:source,atomically:true,encoding:.utf8)
        let compile=Process()
        compile.executableURL=URL(fileURLWithPath:"/usr/bin/clang")
        compile.arguments=["-fobjc-arc","-fblocks","-framework","AppKit",source.path,"-o",executable.path]
        try compile.run();compile.waitUntilExit()
        XCTAssertEqual(compile.terminationStatus,0)
        let child=Process()
        child.executableURL=executable
        child.arguments=[root.path]
        child.standardOutput=FileHandle.nullDevice;child.standardError=FileHandle.nullDevice
        try child.run()
        defer { stopDisposableFixture(child, commandURL: commandURL) }
        let app = SpatialDockAppDescriptor(pid:child.processIdentifier,path:bundle.path,title:"FinderX Badge QA",bundleID:bid)
        let reader = SpatialDockNativeTileReader()
        func read() async -> SpatialDockNativeTileSample {
            await withCheckedContinuation { continuation in reader.sample{continuation.resume(returning:$0)} }
        }
        func verifiedFixtureSnapshot(_ sample: SpatialDockNativeTileSample) -> SpatialDockNativeTileSnapshot? {
            switch sample {
            case .snapshot(let snap): return snap
            case .partial(let snap, let failedPaths, _):
                // An unrelated transient Dock tile error must not invalidate
                // this fixture's freshly read record. Do not mistake retained
                // history for fresh fixture evidence.
                return failedPaths.contains(SpatialDockNativeTileSnapshot.pathKey(bundle.path)) ? nil : snap
            case .denied, .unavailable: return nil
            }
        }
        func waitFor(_ expected: String?) async throws -> SpatialDockNativeTileSnapshot {
            let end = ProcessInfo.processInfo.systemUptime+5
            repeat {
                if let snap = verifiedFixtureSnapshot(await read()),
                   let record=snap.record(path:bundle.path,bundleID:bid), record.isRunning == true,record.badge == expected {return snap}
                try await Task.sleep(nanoseconds:90_000_000)
            } while ProcessInfo.processInfo.systemUptime < end
            XCTFail("Native tile did not publish expected fixture status")
            throw NSError(domain:"FinderXBadgeQA",code:1)
        }
        let empty = try await waitFor(nil)
        // Optional real example from the user's screenshot. Read only the
        // system tile's exact URL/running proof, never open their application.
        let obsidianPath = "/Applications/Obsidian Prism.app"
        if let record = empty.record(path: obsidianPath, bundleID: nil) {
            let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map {
                SpatialDockAppDescriptor(pid: $0.processIdentifier, path: $0.bundleURL?.standardizedFileURL.path,
                    title: "", bundleID: $0.bundleIdentifier)
            }
            let hasExactRegular = regular.contains { $0.path == obsidianPath }
            let isProjected = SpatialDockNativeBackgroundPolicy.candidates(applications: regular, nativeSnapshot: empty)
                .contains { $0.path == obsidianPath }
            print("NATIVE_BACKGROUND_QA Obsidian Prism AX running=\(String(describing:record.isRunning)) regular=\(hasExactRegular) projected=\(isProjected)")
            if record.isRunning == true && !hasExactRegular && !regular.contains(where:{ $0.path == nil && $0.bundleID == record.bundleID }) {
                XCTAssertTrue(isProjected)
            }
        }
        let panel = SpatialDockPanel(displayID:id)
        defer {panel.close()}
        let item = SpatialDockRailItem.dynamic(.init(pid:app.pid,windows:[]),name:app.title)
        panel.renderRail([item],media:nil,on:screen,availableFrame:screen.frame,icon:{_ in
            // Real system icon, no user content or notification data.
            SpatialDockIconRaster.image(NSWorkspace.shared.icon(forFile:"/System/Applications/Messages.app"))
        })
        panel.panel.ignoresMouseEvents=true
        panel.bar.updateNativeBadges(empty,applications:[app])
        let tile = try XCTUnwrap(panel.bar.nativeBadgeTileForTesting(item.id))
        let resting = panel.restingDockContentFrame
        for value in ["1","17","99+","NEW","clear"] {
            try value.write(to:commandURL,atomically:true,encoding:.utf8)
            let expected = value == "clear" ? nil : value
            let native = try await waitFor(expected)
            panel.bar.updateNativeBadges(native,applications:[app])
            let actual=try XCTUnwrap(panel.bar.nativeBadgeTileForTesting(item.id))
            XCTAssertEqual(actual.identity,tile.identity)
            XCTAssertEqual(actual.label,expected)
            XCTAssertEqual(panel.restingDockContentFrame,resting)
            if value == "1" || value == "99+", CGPreflightScreenCaptureAccess(),
               let dir = ProcessInfo.processInfo.environment["FINDERX_BADGE_CAPTURE_DIR"] {
                try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
                try await Task.sleep(nanoseconds:150_000_000)
                let capture=Process()
                capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
                capture.arguments=["-x","-o","-l","\(panel.panel.windowNumber)",dir+"/badge-"+(value == "99+" ? "99plus" : "1")+".png"]
                try capture.run();capture.waitUntilExit()
                XCTAssertEqual(capture.terminationStatus,0)
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: capture.arguments!.last!))))
                var sumY = 0.0, redPixels = 0
                // Actual WindowServer screenshot. The badge's semantic red
                // is distinct from the synthetic green Messages icon.
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let c = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),
                              c.alphaComponent > 0.75, c.redComponent > 0.65,
                              c.greenComponent < 0.35, c.blueComponent < 0.4 else { continue }
                        sumY += Double(y); redPixels += 1
                    }
                }
                XCTAssertGreaterThan(redPixels,20)
                XCTAssertLessThan(sumY/Double(max(1,redPixels)),Double(bitmap.pixelsHigh)*0.58,
                                  "Actual red pixels must be at the icon's upper-right, not lower-right")
            }
        }
        var timings:[Double]=[]
        for _ in 0..<20 {
            let start=ProcessInfo.processInfo.systemUptime
            guard let snap = verifiedFixtureSnapshot(await read()),
                  snap.record(path:bundle.path,bundleID:bid) != nil else { XCTFail("Verified native fixture record unavailable"); break }
            timings.append((ProcessInfo.processInfo.systemUptime-start)*1000)
            try await Task.sleep(nanoseconds:25_000_000)
        }
        timings.sort()
        if timings.count == 20 {print("NATIVE_BADGE_QA true 1→17→99+→NEW→clear; off-main snapshot p50=\(timings[10])ms p95=\(timings[18])ms")}
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != pidBefore {
            XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,app.pid)
            XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,ProcessInfo.processInfo.processIdentifier)
        }
        XCTAssertFalse(panel.panel.isKeyWindow)
    }
    #endif
}

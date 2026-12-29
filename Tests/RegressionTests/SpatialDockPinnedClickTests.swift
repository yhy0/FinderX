import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SpatialDockPinnedClickTests: XCTestCase {
    func testRepeatedPinnedClicksKeepPendingMoveAndDifferentIntentSupersedes() throws {
        let index = SpatialDockWindowIndex()
        let first = SpatialDockPinnedInteractionKey(pid: 42, identity: .kernelStart(seconds: 123, microseconds: 4),
                                                    display: 1, space: 10, moveMode: .entireProcess)
        let token = try XCTUnwrap(index.beginPinnedInteraction(first))
        // A burst like the logged enterprise-app clicks is one operation,
        // not fourteen native assignments and cancelled AX focus attempts.
        for _ in 0..<14 {
            XCTAssertNil(index.beginPinnedInteraction(first))
            XCTAssertTrue(index.isInteractionCurrent(token))
        }
        let second = SpatialDockPinnedInteractionKey(pid: 43, identity: .kernelStart(seconds: 124, microseconds: 0),
                                                     display: 1, space: 10, moveMode: .entireProcess)
        let next = try XCTUnwrap(index.beginPinnedInteraction(second))
        XCTAssertFalse(index.isInteractionCurrent(token))
        index.finishPinnedInteraction(token)
        XCTAssertNil(index.beginPinnedInteraction(second), "A late completion cannot clear the newer click")
        XCTAssertTrue(index.isInteractionCurrent(next))
        XCTAssertFalse(SpatialDockNativeFallbackPolicy.shouldOpen(for: .unavailable, current: index.isInteractionCurrent(token)))
        let fallback = try XCTUnwrap(index.advancePinnedFallback(next))
        XCTAssertFalse(index.isInteractionCurrent(next))
        XCTAssertNil(index.advancePinnedFallback(next), "The old enhancement cannot issue fallback twice")
        XCTAssertNil(index.beginPinnedInteraction(second), "A repeated click must also coalesce during native fallback")
        index.finishPinnedInteraction(next)
        XCTAssertNil(index.beginPinnedInteraction(second))
        index.finishPinnedInteraction(fallback)
        let retry = try XCTUnwrap(index.beginPinnedInteraction(second))
        XCTAssertNotEqual(retry, next, "A genuine subsequent click is allowed after completion")
        index.invalidate()
        XCTAssertFalse(index.isInteractionCurrent(retry))
        XCTAssertNotNil(index.beginPinnedInteraction(second), "An accepted new Space may receive a clean request")
    }

    func testPinnedClickCoalescenceNeverCrossesSpaceProcessIdentityOrMoveMode() throws {
        let identity = SpatialDockProcessIdentity.kernelStart(seconds: 123, microseconds: 4)
        let index = SpatialDockWindowIndex()
        let keys = [
            SpatialDockPinnedInteractionKey(pid: 42, identity: identity, display: 1, space: 10, moveMode: .entireProcess),
            .init(pid: 42, identity: identity, display: 2, space: 20, moveMode: .entireProcess),
            .init(pid: 42, identity: identity, display: 2, space: 21, moveMode: .entireProcess),
            .init(pid: 42, identity: .kernelStart(seconds: 124, microseconds: 4), display: 2, space: 21, moveMode: .entireProcess),
            .init(pid: 42, identity: .kernelStart(seconds: 124, microseconds: 4), display: 2, space: 21, moveMode: .singleWindow)
        ]
        var prior: UInt64?
        for key in keys {
            let next = try XCTUnwrap(index.beginPinnedInteraction(key))
            if let prior { XCTAssertFalse(index.isInteractionCurrent(prior)) }
            XCTAssertNil(index.beginPinnedInteraction(key))
            prior = next
        }
        let other = index.beginInteraction()
        XCTAssertFalse(index.isInteractionCurrent(try XCTUnwrap(prior)))
        XCTAssertTrue(index.isInteractionCurrent(other))
        XCTAssertNotNil(index.beginPinnedInteraction(keys.last!))
    }

    func testAllLocalQuartzProofPermitsAppFocusWithoutGuessingAXWindowID() {
        let a = SpatialDockDesktopScope(display: 1, currentID: 10, currentType: 0, ordinaryCount: 2,
                                       ordinaryIDs: [10,11], allSpaceIDs: [10,11,90], fullscreenIDs: [90])
        let b = SpatialDockDesktopScope(display: 2, currentID: 20, currentType: 0, ordinaryCount: 1,
                                       ordinaryIDs: [20], allSpaceIDs: [20])
        let displays = [
            SpatialDockDisplay(id: 1, bounds: CGRect(x:0,y:0,width:1728,height:1117)),
            SpatialDockDisplay(id: 2, bounds: CGRect(x:1728,y:0,width:1920,height:1080))
        ]
        let records: [CGWindowID: SpatialDockWindow] = [
            1: .init(id: 1, pid: 42, bounds: CGRect(x: 70,y:80,width:800,height:500)),
            2: .init(id: 2, pid: 42, bounds: CGRect(x: 30,y:30,width:8,height:8))
        ]
        let inventory = SpatialDockOrdinaryInventory(desktops:[a,b], orders:[10:[1],11:[],20:[]],
                                                     records:records, displays:displays)
        var reverse: [CGWindowID:Set<UInt64>] = [1:[10],2:[10],3:[]]
        func plan(known: Set<CGWindowID> = [], contradicted: Set<CGWindowID> = []) -> Set<CGWindowID>? {
            inventory.localProcessFocusIDs(pid:42,currentSpace:10,display:1,allOwnedIDs:[1,2,3],
                                           knownAXIDs:known,contradicted:contradicted,reverseSpaces:{reverse[$0]})
        }
        XCTAssertEqual(plan(), [1], "AX omitted the ID; native order and ownership still prove app-level local activation")
        XCTAssertEqual(plan(known:[1]), [1])
        XCTAssertNil(plan(known:[999]), "An unknown AX ID contradicts the inventory")
        XCTAssertNil(plan(contradicted:[1]), "Never treat a known nonstandard/fullscreen surface as the displayed document")
        reverse[2] = [20]; XCTAssertNil(plan(), "Another display is not local")
        reverse[2] = [11]; XCTAssertNil(plan(), "Another desktop is not local")
        reverse[2] = [90]; XCTAssertNil(plan(), "Fullscreen sibling vetoes app activation")
        reverse[2] = [10,11]; XCTAssertNil(plan(), "Sticky membership cannot be guessed")
        reverse.removeValue(forKey:2); XCTAssertNil(plan(), "Unknown membership is not detachment")
        reverse[2] = []; XCTAssertEqual(plan(), [1])
        reverse[1] = []; XCTAssertNil(plan(), "A forward/reverse contradiction cannot authorize native activation")
    }

    func testExactFocusConfirmsStableIDAcrossAXReferencesAndRejectsSibling() {
        func match(_ pid: pid_t, _ id: CGWindowID?, _ equal: Bool) -> Bool {
            SpatialDockPinnedMotionPolicy.matchesFocusedWindow(expectedPID:42,expectedID:77,
                observedPID:pid,observedID:id,sameReference:equal)
        }
        XCTAssertTrue(match(42,77,false), "Fresh AX reference to the same CG ID must confirm")
        XCTAssertTrue(match(42,nil,true), "Positive identical AX reference is still admissible if CG ID is temporarily withheld")
        XCTAssertFalse(match(42,78,true), "A conflicting native ID must veto even equal handles")
        XCTAssertFalse(match(42,nil,false))
        XCTAssertFalse(match(43,77,true))
        XCTAssertFalse(match(42,0,true))
    }

    func testExactFocusMessagingTimeoutSharesOneFiniteBudget() throws {
        let budget = SpatialDockPinnedMotionPolicy.exactFocusBudget
        XCTAssertLessThan(budget, 0.8)
        XCTAssertEqual(try XCTUnwrap(SpatialDockPinnedMotionPolicy.axTimeout(remaining:budget)),0.10,accuracy:0.00001)
        XCTAssertEqual(try XCTUnwrap(SpatialDockPinnedMotionPolicy.axTimeout(remaining:0.025)),0.025,accuracy:0.00001)
        for remaining in [0,-1,TimeInterval.nan,TimeInterval.infinity] {
            XCTAssertNil(SpatialDockPinnedMotionPolicy.axTimeout(remaining:remaining))
        }
    }

    func testFocusedLocalShortcutRequiresExactStandardWindowAndAcceptedSpace() {
        let desktop = SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                              ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        let screen = SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1728,height:1117))
        let frame = CGRect(x:10,y:10,width:500,height:300)
        let inventory = SpatialDockOrdinaryInventory(desktops:[desktop],orders:[10:[7,8],11:[9]],
            records:[7:.init(id:7,pid:42,bounds:frame),8:.init(id:8,pid:43,bounds:frame),9:.init(id:9,pid:42,bounds:frame)],
            displays:[screen])
        func target(id:CGWindowID?=7,pid:pid_t=42,standard:Bool=true,fullscreen:Bool=false,
                    display:CGDirectDisplayID=1,reverse:Set<UInt64>?=[10]) -> SpatialDockWindow? {
            SpatialDockPinnedMotionPolicy.preferredLocalTarget(inventory:inventory,pid:42,
                observedPID:pid,id:id,standard:standard,fullscreen:fullscreen,display:display,space:10,reverseSpaces:reverse)
        }
        XCTAssertEqual(target()?.id,7)
        XCTAssertNil(target(id:nil)); XCTAssertNil(target(id:0)); XCTAssertNil(target(id:8)); XCTAssertNil(target(pid:43))
        XCTAssertNil(target(id:9,reverse:[11]), "Do not turn a remote focused sibling into a local action")
        XCTAssertNil(target(id:9,reverse:[10]), "Contradictory forward/reverse is not local proof")
        XCTAssertNil(target(standard:false)); XCTAssertNil(target(fullscreen:true))
        XCTAssertNil(target(display:2)); XCTAssertNil(target(reverse:nil)); XCTAssertNil(target(reverse:[10,90]))
    }

    func testParkedNativeSingletonRequiresCompleteCurrentSpaceAndDetachedSiblings() {
        let desktop = SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                              ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        let screen = SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1728,height:1117))
        let parked = CGRect(x:12,y:200,width:125,height:128)
        let live = CGRect(x:110,y:100,width:1301,height:798)
        let records: [CGWindowID:SpatialDockWindow] = [
            7:.init(id:7,pid:42,bounds:parked),
            8:.init(id:8,pid:42,bounds:CGRect(x:20,y:20,width:500,height:500))]
        var reverse: [CGWindowID:Set<UInt64>] = [7:[10],8:[],9:[]]
        func allowed(stage:Bool=true, axIDs:[CGWindowID]=[7], standard:Bool=true,
                     minimized:Bool?=false, fullscreen:Bool?=false, ax:CGRect=live,
                     owned:Set<CGWindowID>?=[7,8,9], orders:[UInt64:[CGWindowID]]=[10:[7],11:[]],
                     destination:UInt64=10, display:CGDirectDisplayID=1,
                     scopes:[SpatialDockDesktopScope]=[desktop]) -> Bool {
            let inventory = SpatialDockOrdinaryInventory(desktops:scopes,orders:orders,records:records,displays:[screen],
                stageManagerEnabled:stage,ownedLayerZeroIDs:owned)
            return SpatialDockParkedNativeFocusPolicy.singleton(inventory:inventory,pid:42,id:7,
                display:display,space:destination,axIDs:axIDs,standard:standard,minimized:minimized,
                fullscreen:fullscreen,axBounds:ax,reverseSpaces:{reverse[$0]})
        }
        XCTAssertTrue(allowed())
        XCTAssertFalse(allowed(stage:false))
        XCTAssertFalse(allowed(axIDs:[])); XCTAssertFalse(allowed(axIDs:[7,8]))
        XCTAssertFalse(allowed(axIDs:[8])); XCTAssertFalse(allowed(axIDs:[7,7]))
        XCTAssertFalse(allowed(standard:false))
        XCTAssertFalse(allowed(minimized:nil)); XCTAssertFalse(allowed(minimized:true))
        XCTAssertFalse(allowed(fullscreen:nil)); XCTAssertFalse(allowed(fullscreen:true))
        XCTAssertFalse(allowed(ax:parked), "A genuinely small real window is not a parked document")
        XCTAssertFalse(allowed(owned:nil)); XCTAssertFalse(allowed(owned:[7,9]))
        XCTAssertFalse(allowed(destination:11)); XCTAssertFalse(allowed(display:2))
        XCTAssertFalse(allowed(orders:[10:[7]]), "Incomplete ordinary topology")
        XCTAssertFalse(allowed(orders:[10:[7,8],11:[]]), "Conflicting forward sibling")
        XCTAssertFalse(allowed(orders:[10:[],11:[7]]))
        XCTAssertFalse(allowed(scopes:[desktop,.init(display:2,currentID:10,currentType:0,ordinaryCount:2,
            ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])]), "Ambiguous shared display")
        reverse[8] = [11]; XCTAssertFalse(allowed())
        reverse[8] = [10]; XCTAssertFalse(allowed(), "Even another attached local native surface vetoes the singleton")
        reverse[8] = [90]; XCTAssertFalse(allowed())
        reverse[8] = [10,90]; XCTAssertFalse(allowed())
        reverse.removeValue(forKey:8); XCTAssertFalse(allowed(), "Unknown is not detached")
        reverse[8] = []; reverse[7] = []; XCTAssertFalse(allowed())
        reverse[7] = [10]; XCTAssertTrue(allowed())
    }

    func testParkedNativePresentationRejectsOnscreenThumbnailAndUnrelatedGeometry() {
        let ax = CGRect(x:100,y:100,width:1301,height:798)
        let parked = CGRect(x:12,y:180,width:125,height:128)
        XCTAssertTrue(SpatialDockParkedNativeFocusPolicy.isThumbnail(native:parked,ax:ax))
        XCTAssertFalse(SpatialDockParkedNativeFocusPolicy.isPresented(native:parked,ax:ax,previouslyParked:parked))
        XCTAssertFalse(SpatialDockParkedNativeFocusPolicy.isPresented(native:parked,ax:parked,previouslyParked:parked),
            "A provider that changes AX geometry to the tiny proxy has still not presented the document")
        XCTAssertTrue(SpatialDockParkedNativeFocusPolicy.isPresented(native:ax,ax:ax,previouslyParked:parked))
        XCTAssertTrue(SpatialDockParkedNativeFocusPolicy.isPresented(native:ax.insetBy(dx:4,dy:4),ax:ax,previouslyParked:parked))
        XCTAssertFalse(SpatialDockParkedNativeFocusPolicy.isPresented(native:CGRect(x:0,y:0,width:1100,height:500),ax:ax,previouslyParked:parked))
        XCTAssertFalse(SpatialDockParkedNativeFocusPolicy.isPresented(native:.zero,ax:ax,previouslyParked:parked))
        XCTAssertFalse(SpatialDockParkedNativeFocusPolicy.isThumbnail(native:parked,ax:parked))
    }

    private final class NativeFocusClock {
        private var events: [(time: TimeInterval, work: @Sendable () -> Void)] = []
        var now: TimeInterval = 0
        func schedule(_ delay:TimeInterval, _ work:@escaping @Sendable () -> Void) {
            events.append((now+delay,work))
        }
        func advance(to end:TimeInterval) {
            while let i = events.indices.min(by:{events[$0].time < events[$1].time}),
                  events[i].time <= end {
                let event = events.remove(at:i)
                now = event.time
                event.work()
            }
            now = end
        }
    }

    /// Drive the same one-shot executor used by the actual native click, but
    /// inject system observations; no real application is activated by tests.
    func testParkedNativeOpensOnceThenWaitsForActualPresentation() {
        let clock = NativeFocusClock()
        var issues = 0, observations = 0
        var reply: (@Sendable (Bool) -> Void)?
        var results: [SpatialDockPinnedHereResult] = []
        let attempt = SpatialDockParkedNativeFocusAttempt(now:{clock.now},current:{true},canIssue:{true},
            schedule:clock.schedule,issue:{ issues += 1; reply=$0 },
            observe:{ observations += 1; return observations == 1 ? .pending : .presented },
            complete:{ results.append($0) })
        attempt.start(); attempt.start()
        XCTAssertEqual(issues,1)
        reply?(true); clock.advance(to:0)
        XCTAssertEqual(observations,1)
        XCTAssertTrue(results.isEmpty,"LaunchServices acceptance is not presentation")
        clock.advance(to:0.06)
        XCTAssertEqual(results,[.focused])
        reply?(false); clock.advance(to:1)
        XCTAssertEqual(issues,1)
        XCTAssertEqual(results,[.focused],"Late callback and deadline cannot finish a second time")
    }

    func testParkedNativeVetoesStaleIssueAndNeverReopensAfterUnconfirmedAcceptance() {
        func verify(currentAtStart:Bool=true,canIssue:Bool=true,loseContext:Bool=false,
                    replyValue:Bool?=true,observation:SpatialDockParkedNativeFocusAttempt.Observation = .pending,
                    expected:SpatialDockPinnedHereResult,expectedIssues:Int) {
            let clock = NativeFocusClock()
            var current = currentAtStart
            var issues=0,observations=0
            var results:[SpatialDockPinnedHereResult]=[]
            var reply: (@Sendable (Bool) -> Void)?
            let attempt = SpatialDockParkedNativeFocusAttempt(now:{clock.now},current:{current},canIssue:{canIssue},
                schedule:clock.schedule,issue:{issues += 1; reply=$0},
                observe:{observations += 1; return observation},
                complete:{results.append($0)})
            attempt.start()
            if loseContext { current = false }
            if let replyValue { reply?(replyValue) }
            clock.advance(to:2)
            XCTAssertEqual(issues,expectedIssues)
            XCTAssertEqual(results,[expected])
            if loseContext || !currentAtStart || !canIssue || replyValue != true { XCTAssertEqual(observations,0) }
            reply?(true); clock.advance(to:3)
            XCTAssertEqual(results,[expected],"No duplicate completion for a late accepted reply")
            XCTAssertFalse(SpatialDockNativeFallbackPolicy.shouldOpen(for:expected,current:true))
        }
        verify(currentAtStart:false,expected:.contextChanged,expectedIssues:0)
        verify(canIssue:false,expected:.contextChanged,expectedIssues:0)
        verify(loseContext:true,expected:.contextChanged,expectedIssues:1)
        verify(replyValue:false,expected:.nativeOpenUnconfirmed,expectedIssues:1)
        verify(replyValue:nil,expected:.nativeOpenUnconfirmed,expectedIssues:1)
        verify(expected:.nativeOpenUnconfirmed,expectedIssues:1)
        verify(observation:.contextChanged,expected:.contextChanged,expectedIssues:1)
    }

    func testOwnPanelIdentityDoesNotBlockConfirmedWindowlessOpen() {
        var reverse: [CGWindowID:Set<UInt64>] = [3:[]]
        func allows(records:Set<CGWindowID>=[1,2,3],forward:Set<CGWindowID>=[1],
                    retired:Set<CGWindowID>=[2],auxiliary:Set<CGWindowID>=[1],
                    hidden:Bool=false,missing:Bool=false) -> Bool {
            SpatialDockOwnWindowInventoryPolicy.permitsCreation(records:records,forward:forward,
                retiredDocuments:retired,auxiliary:auxiliary,appHidden:hidden,missingLiveDocumentID:missing,
                reverseSpaces:{reverse[$0]})
        }
        XCTAssertTrue(allows(), "Panel is positively identified; retired standard and detached native records aren't live documents")
        XCTAssertFalse(allows(auxiliary:[]), "Unknown attached CG surface cannot prove absence")
        XCTAssertFalse(allows(hidden:true), "A hidden retired-looking standard window remains uncertain")
        XCTAssertFalse(allows(missing:true), "Do not open if a live AppKit document lacks a stable ID")
        reverse[3] = [10]; XCTAssertFalse(allows())
        reverse.removeValue(forKey:3); XCTAssertFalse(allows(), "Unknown reverse membership is not detached")
        reverse[3] = []; XCTAssertFalse(allows(forward:[1,3]), "Contradictory forward record vetoes")
    }

    @MainActor
    func testLiveOwnedPanelDoesNotBlockWindowlessClick() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PIN_OWN_PANEL_LIVE"] == "1" else {
            throw XCTSkip("Opt-in nonactivating owned native panel; never activates a real user app")
        }
        let app = NSApplication.shared
        guard app.windows.allSatisfy({ $0 is NSPanel || !$0.styleMask.contains(.titled) || !$0.isVisible }) else {
            throw XCTSkip("Fixture must start with no visible owned document windows")
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let display = try XCTUnwrap(SpatialDockController.displayID(screen))
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        let desktop = try XCTUnwrap(SpatialDockSpaceScope.topology(displays:displays)?.first(where:{$0.display==display&&$0.isOrdinary}))
        let visible = screen.visibleFrame
        let rect = CGRect(x:visible.midX-180,y:visible.midY-110,width:360,height:220)
        let panel = NSPanel(contentRect:rect,styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title = "Finder X owned nonactivating panel fixture"; panel.level = .normal
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        func wait(_ seconds:TimeInterval, until:()->Bool) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            repeat { if until() { return true }; RunLoop.main.run(until:Date().addingTimeInterval(0.03)) } while Date()<deadline
            return until()
        }
        let id = try XCTUnwrap(SpatialDockPolicy.windowID(for:panel.windowNumber))
        guard wait(2,until:{ SpatialDockSpaceScope.ordinaryInventory(displays:displays,pid:getpid())?.records[id] != nil }) else {
            throw XCTSkip("The compositor did not publish a layer-zero panel; fixture inconclusive")
        }
        let identity = try XCTUnwrap(SpatialDockProcessIdentity.read(NSRunningApplication.current))
        let index=SpatialDockWindowIndex(), token=index.beginInteraction()
        var count=0
        var result:SpatialDockPinnedHereResult?
        index.openRunningPinnedAppHere(pid:getpid(),display:display,displays:displays,expectedIdentity:identity,
            token:token,expectedSpace:desktop.currentID,openOwnWindow:{ count+=1; return false }) { result=$0 }
        XCTAssertTrue(wait(5,until:{result != nil}))
        XCTAssertEqual(count,1,"A known own panel alone must not prevent the confirmed ordinary windowless route")
        XCTAssertEqual(result,.contextChanged,"Fixture declines actual creation; no window is opened")
        XCTAssertEqual(SpatialDockSpaceScope.topology(displays:displays)?.first(where:{$0.display==display})?.currentID,desktop.currentID)
        print("PIN_OWN_PANEL confirmedEntry=true realWindowCreated=false")
    }

    @MainActor
    func testLiveReadOnlyLocalActivationProofForObservedApps() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PIN_LOCAL_READ_ONLY"] == "1" else {
            throw XCTSkip("Opt-in read-only inventory of ChatGPT and WeCom, never activates or moves")
        }
        let displays = NSScreen.screens.compactMap { screen in
            SpatialDockController.displayID(screen).map { SpatialDockDisplay(id: $0,bounds:CGDisplayBounds($0)) }
        }
        let apps = NSWorkspace.shared.runningApplications.filter {
            ["ChatGPT.app","企业微信.app"].contains($0.bundleURL?.lastPathComponent ?? "")
        }
        guard !apps.isEmpty else { throw XCTSkip("Named apps absent") }
        for app in apps {
            let pid = app.processIdentifier
            guard let inventory = SpatialDockSpaceScope.ordinaryInventory(displays:displays,pid:pid),
                  let owned = SpatialDockSpaceScope.processOwnedWindowIDs(pid:pid) else { continue }
            for desktop in inventory.desktops where desktop.isOrdinary {
                let start=ProcessInfo.processInfo.systemUptime
                let ids=inventory.localProcessFocusIDs(pid:pid,currentSpace:desktop.currentID,display:desktop.display,
                                                      allOwnedIDs:owned,knownAXIDs:[],contradicted:[],
                                                      reverseSpaces:{SpatialDockSpaceScope.spaces(for:[$0])})
                if let ids {
                    XCTAssertFalse(ids.isEmpty)
                    // Independent fresh verification: if desktop moved during
                    // the read, report inconclusive instead of mutating.
                    guard SpatialDockSpaceScope.topology(displays:displays)==inventory.desktops else {continue}
                    for id in ids { XCTAssertEqual(SpatialDockSpaceScope.spaces(for:[id]),[desktop.currentID]) }
                }
                print("PIN_LOCAL_PROOF pid=\(pid) display=\(desktop.display) owned=\(owned.count) local=\(ids?.count ?? 0) ms=\(Int((ProcessInfo.processInfo.systemUptime-start)*1000))")
            }
        }
    }
}

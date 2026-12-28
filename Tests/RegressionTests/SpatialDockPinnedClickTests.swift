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

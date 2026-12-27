import AppKit
import CoreGraphics
import ApplicationServices
import SpaceBridge
import XCTest
@testable import FinderX

final class SpatialDockScopeTests:XCTestCase {
    func testAppKitWindowNumbersMustRepresentRealQuartzIDs() {
        for number in [Int.min, -1, 0, 0x1_0000_0000, 0x1_0000_0001, Int.max] {
            XCTAssertNil(SpatialDockPolicy.windowID(for: number))
        }
        XCTAssertEqual(SpatialDockPolicy.windowID(for: 1), 1)
        XCTAssertEqual(SpatialDockPolicy.windowID(for: Int(UInt32.max)), UInt32.max)
    }

    private let one=SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1728,height:1117))
    private let two=SpatialDockDisplay(id:2,bounds:CGRect(x:1728,y:0,width:1280,height:900))

    func testAppMoveModeAdaptsAcrossOSAndSymbolAvailability() {
        let old = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 9)
        let newer = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        XCTAssertEqual(SpatialDockAppMoveMode.automatic.effective(version: old, processSupported: true), .singleWindow)
        XCTAssertEqual(SpatialDockAppMoveMode.entireProcess.effective(version: old, processSupported: true), .entireProcess)
        XCTAssertEqual(SpatialDockAppMoveMode.entireProcess.effective(version: old, processSupported: false), .singleWindow)
        XCTAssertEqual(SpatialDockAppMoveMode.singleWindow.effective(version: newer, processSupported: true), .entireProcess)
        XCTAssertNil(SpatialDockAppMoveMode.automatic.effective(version: newer, processSupported: false))
        XCTAssertEqual(SpatialDockAppMoveMode.automatic.effective(version: old, processSupported: true, windowSupported: false), .entireProcess)
        XCTAssertNil(SpatialDockAppMoveMode.singleWindow.effective(version: old, processSupported: false, windowSupported: false))
    }

    func testProcessMoveRequiresAllAttachedWindowsOnRemoteOrdinaryDesktopsOfSameDisplay() {
        let a = SpatialDockDesktopScope(display: 1, currentID: 10, currentType: 0, ordinaryCount: 3,
                                       ordinaryIDs: [10,11,12], allSpaceIDs: [10,11,12,90], fullscreenIDs: [90])
        let b = SpatialDockDesktopScope(display: 2, currentID: 20, currentType: 0, ordinaryCount: 1,
                                       ordinaryIDs: [20], allSpaceIDs: [20])
        let records: [CGWindowID: SpatialDockWindow] = [
            1:.init(id:1,pid:42,bounds:CGRect(x:0,y:0,width:500,height:400)),
            2:.init(id:2,pid:42,bounds:CGRect(x:20,y:20,width:600,height:300))]
        let inventory = SpatialDockOrdinaryInventory(desktops:[a,b], orders:[10:[],11:[1],12:[2],20:[]], records:records, displays:[one,two])
        let owned:Set<CGWindowID> = [1,2,3]
        var reverse:[CGWindowID:Set<UInt64>] = [1:[11],2:[12],3:[]]
        func plan() -> Set<CGWindowID>? {
            inventory.processMoveIDs(pid:42,currentSpace:10,display:1,allOwnedIDs:owned,reverseSpaces:{reverse[$0]})
        }
        XCTAssertEqual(plan(), [1,2])
        reverse[3] = [90]; XCTAssertNil(plan(), "Never move a fullscreen sibling")
        reverse[3] = [20]; XCTAssertNil(plan(), "Never drag a sibling off another physical display")
        reverse[3] = [10]; XCTAssertNil(plan(), "Focus the existing local app instead")
        reverse[3] = [11,12]; XCTAssertNil(plan(), "Never move sticky/ambiguous surfaces")
        reverse.removeValue(forKey:3); XCTAssertNil(plan(), "Unknown is not absence")
    }

    func testPinnedNewWindowNeverSelectsOldOrAmbiguousWindow() {
        XCTAssertEqual(SpatialDockPolicy.uniqueNewLocalWindow(prior: [10, 20], assigned: [20, 30]), 30)
        XCTAssertNil(SpatialDockPolicy.uniqueNewLocalWindow(prior: [10, 20], assigned: [20]))
        XCTAssertNil(SpatialDockPolicy.uniqueNewLocalWindow(prior: [10, 20], assigned: [30, 40]))
        XCTAssertNil(SpatialDockPolicy.uniqueNewLocalWindow(prior: [10, 20], assigned: []))
    }

    func testOrdinaryInventoryValidatesLocalAndInactiveExactTargets(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                       ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        let b=SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:2,
                                       ordinaryIDs:[20,21],allSpaceIDs:[20,21])
        let local=CGRect(x:50,y:70,width:500,height:400)
        let remote=CGRect(x:1800,y:90,width:500,height:400)
        let records:[CGWindowID:SpatialDockWindow]=[
            1:.init(id:1,pid:42,bounds:local),
            2:.init(id:2,pid:42,bounds:remote),
            3:.init(id:3,pid:9,bounds:remote)
        ]
        let inventory=SpatialDockOrdinaryInventory(desktops:[a,b],orders:[10:[1,1],11:[],20:[],21:[2,3]],
                                                    records:records,displays:[one,two])
        let first=inventory.target(id:1,pid:42,bounds:nil,reverseSpaces:[10])
        XCTAssertEqual(first?.scopeDisplay,1);XCTAssertEqual(first?.scopeSpaceID,10)
        let inactive=inventory.target(id:2,pid:42,bounds:nil,reverseSpaces:[21])
        XCTAssertEqual(inactive?.scopeDisplay,2);XCTAssertEqual(inactive?.scopeSpaceID,21)
        XCTAssertEqual(inactive?.bounds,remote)
        XCTAssertNil(inventory.target(id:3,pid:42,bounds:nil,reverseSpaces:[21]))
        XCTAssertEqual(inventory.target(id:2,pid:42,bounds:nil,reverseSpaces:nil)?.scopeSpaceID,21)
    }

    func testOrdinaryInventoryRejectsConflictsMissingOrdersAndFullscreen(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                       ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        let bounds=CGRect(x:50,y:70,width:500,height:400)
        let records:[CGWindowID:SpatialDockWindow]=[
            1:.init(id:1,pid:42,bounds:bounds), 2:.init(id:2,pid:42,bounds:bounds)
        ]
        let inventory=SpatialDockOrdinaryInventory(desktops:[a],orders:[10:[1,2],11:[2]],records:records,displays:[one])
        XCTAssertNil(inventory.target(id:1,pid:42,bounds:nil,reverseSpaces:[11]))
        XCTAssertNil(inventory.target(id:1,pid:42,bounds:nil,reverseSpaces:[10,90]))
        XCTAssertNil(inventory.target(id:1,pid:42,bounds:nil,reverseSpaces:[]))
        XCTAssertNil(inventory.target(id:2,pid:42,bounds:nil,reverseSpaces:[11]))
        XCTAssertNil(inventory.target(id:3,pid:42,bounds:bounds,reverseSpaces:[90]))
        XCTAssertNil(inventory.target(id:3,pid:42,bounds:bounds,reverseSpaces:[999]))
        let incomplete=SpatialDockOrdinaryInventory(desktops:[a],orders:[10:[1]],records:records,displays:[one])
        XCTAssertNil(incomplete.target(id:1,pid:42,bounds:nil,reverseSpaces:[10]))
    }

    func testOrdinaryInventoryAcceptsVerifiedHiddenWindowMissingForwardMetadata(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,ordinaryIDs:[10,11])
        let bounds=CGRect(x:50,y:70,width:500,height:400)
        let inventory=SpatialDockOrdinaryInventory(desktops:[a],orders:[10:[],11:[]],records:[:],displays:[one])
        let resolved=inventory.target(id:77,pid:42,bounds:bounds,reverseSpaces:[11])
        XCTAssertEqual(resolved?.id,77);XCTAssertEqual(resolved?.scopeDisplay,1)
        XCTAssertEqual(resolved?.scopeSpaceID,11);XCTAssertEqual(resolved?.bounds,bounds)
        XCTAssertNil(inventory.target(id:77,pid:42,bounds:nil,reverseSpaces:[11]))
        XCTAssertNil(inventory.target(id:77,pid:42,bounds:bounds,reverseSpaces:nil))
    }

    func testPinnedMotionProbesQuicklyThenBackOffAndChooseOneFocusSequence() {
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.probeDelay(elapsed: 0), 0.025)
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.probeDelay(elapsed: 0.24), 0.025)
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.probeDelay(elapsed: 0.25), 0.10)
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.probeDelay(elapsed: 1.5), 0.10)
        XCTAssertFalse(SpatialDockPinnedMotionPolicy.shouldTrySingleActivation(elapsed:0.05,attempted:false,hasExactHandle:false))
        XCTAssertTrue(SpatialDockPinnedMotionPolicy.shouldTrySingleActivation(elapsed:0.10,attempted:false,hasExactHandle:false))
        XCTAssertFalse(SpatialDockPinnedMotionPolicy.shouldTrySingleActivation(elapsed:0.25,attempted:true,hasExactHandle:false))
        XCTAssertFalse(SpatialDockPinnedMotionPolicy.shouldTrySingleActivation(elapsed:0.25,attempted:false,hasExactHandle:true))
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.exactFocusPlan(active:true,focused:true), .alreadyFocused)
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.exactFocusPlan(active:true,focused:false), .raiseOnly)
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.exactFocusPlan(active:false,focused:false), .selectThenActivate)
        XCTAssertEqual(SpatialDockPinnedMotionPolicy.exactFocusPlan(active:false,focused:true), .selectThenActivate)
    }

    func testPositiveLocalQuartzMembershipVetoesRemoteSiblingWithoutGuessingDisplay() {
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                       ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        let b=SpatialDockDesktopScope(display:2,currentID:10,currentType:0,ordinaryCount:2,
                                       ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        // Spans physical screens, thus target() cannot pick one display;
        // exact shared current-Space membership can still veto a sibling move.
        let local=SpatialDockWindow(id:7,pid:42,bounds:CGRect(x:1628,y:0,width:400,height:300))
        let remote=SpatialDockWindow(id:8,pid:42,bounds:CGRect(x:200,y:30,width:400,height:300))
        let proxy=SpatialDockWindow(id:9,pid:42,bounds:CGRect(x:0,y:0,width:64,height:64))
        let inventory=SpatialDockOrdinaryInventory(desktops:[a,b],orders:[10:[7,9],11:[8]],
                                                   records:[7:local,8:remote,9:proxy],displays:[one,two])
        XCTAssertNil(inventory.target(id:7,pid:42,bounds:nil,reverseSpaces:[10]))
        func blocks(contradicted: Set<CGWindowID> = [], reverse: [CGWindowID:Set<UInt64>] = [7:[10],8:[11],9:[10]]) -> Bool {
            inventory.hasVerifiedLocalQuartzWindow(pid:42,currentSpace:10,display:1,
                                                   contradicted:contradicted,reverseSpaces:{ reverse[$0] })
        }
        XCTAssertTrue(blocks())
        XCTAssertFalse(blocks(contradicted:[7]),"Known nonstandard local record plus tiny proxy is not a verified real local window")
        XCTAssertFalse(blocks(reverse:[7:[11],8:[11],9:[10]]))
        XCTAssertFalse(blocks(reverse:[7:[10,11],8:[11],9:[10]]))
        XCTAssertFalse(inventory.hasVerifiedLocalQuartzWindow(pid:9,currentSpace:10,display:1,
                                                               contradicted:[],reverseSpaces:{ _ in [10] }))
        XCTAssertFalse(inventory.hasVerifiedLocalQuartzWindow(pid:42,currentSpace:10,display:999,
                                                               contradicted:[],reverseSpaces:{ _ in [10] }))
    }

    func testStageManagerAcceptsExactWindowThumbnailButNotDetachedOrTinySquareProxy() {
        let scope=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                          ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        let thumbnail=SpatialDockWindow(id:7,pid:42,bounds:CGRect(x:10,y:40,width:65,height:107))
        let sibling=SpatialDockWindow(id:8,pid:42,bounds:CGRect(x:300,y:40,width:500,height:400))
        let proxy=SpatialDockWindow(id:9,pid:42,bounds:CGRect(x:10,y:40,width:64,height:64))
        let records:[CGWindowID:SpatialDockWindow]=[7:thumbnail,8:sibling,9:proxy]
        let reverse:[CGWindowID:Set<UInt64>]=[7:[11],8:[11],9:[]]
        let normal=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[7,8]],records:records,displays:[one])
        let stage=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[7,8]],records:records,displays:[one],
                                               stageManagerEnabled:true)
        XCTAssertNil(normal.orderedQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                  ambiguousAX:false,reverseSpaces:{reverse[$0]}))
        let ordered=stage.orderedQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                 ambiguousAX:false,reverseSpaces:{reverse[$0]})
        XCTAssertEqual(ordered?.window.id,7)
        XCTAssertEqual(ordered?.attachedCount,2)
        let singletonNormal=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[7]],records:[7:thumbnail],displays:[one])
        let singletonStage=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[7]],records:[7:thumbnail],displays:[one],
                                                        stageManagerEnabled:true)
        XCTAssertNil(singletonNormal.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                           ambiguousAX:false,reverseSpaces:{_ in [11]}))
        XCTAssertEqual(singletonStage.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                             ambiguousAX:false,reverseSpaces:{_ in [11]})?.id,7)
        XCTAssertNil(singletonStage.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                          ambiguousAX:false,reverseSpaces:{_ in [11,90]}))
        let localStage=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[7],11:[8]],records:records,displays:[one],
                                                    stageManagerEnabled:true)
        let localNormal=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[7],11:[8]],records:records,displays:[one])
        let localReverse:[CGWindowID:Set<UInt64>]=[7:[10],8:[11],9:[]]
        XCTAssertTrue(localStage.hasVerifiedLocalQuartzWindow(pid:42,currentSpace:10,display:1,contradicted:[],
                                                               reverseSpaces:{localReverse[$0]}))
        XCTAssertFalse(localNormal.hasVerifiedLocalQuartzWindow(pid:42,currentSpace:10,display:1,contradicted:[],
                                                                 reverseSpaces:{localReverse[$0]}))
        let onlyProxy=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[9]],records:[9:proxy],displays:[one],
                                                  stageManagerEnabled:true)
        XCTAssertNil(onlyProxy.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                     ambiguousAX:false,reverseSpaces:{_ in [11]}))
        XCTAssertNil(onlyProxy.orderedQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                      ambiguousAX:false,reverseSpaces:{_ in [11]}))
        let detached=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[]],records:[7:thumbnail],displays:[one],
                                                stageManagerEnabled:true)
        XCTAssertNil(detached.orderedQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                     ambiguousAX:false,reverseSpaces:{_ in []}))
    }

    func testChromiumSameSpaceReverseOnlyAuxiliariesDoNotPrecludeExactForwardTargets() {
        // Stage Manager may publish a real document's thumbnail geometry in
        // the native forward order. Chromium also publishes attached
        // auxiliary surfaces that appear in reverse membership only.
        let scope=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:3,
                                          ordinaryIDs:[10,11,12],allSpaceIDs:[10,11,12,90],fullscreenIDs:[90])
        let sizes:[CGWindowID: CGSize] = [267:CGSize(width:146,height:138),3591:CGSize(width:148,height:127),
                                        33196:CGSize(width:148,height:138),278:CGSize(width:559,height:218),
                                        3847:CGSize(width:1050,height:89)]
        let records=Dictionary(uniqueKeysWithValues:sizes.map { id, size in
            (id,SpatialDockWindow(id:id,pid:42,bounds:CGRect(origin:CGPoint(x:20,y:30),size:size)))
        })
        let inventory=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[3591,267,33196],12:[]],
                                                   records:records,displays:[one])
        let allSame:[CGWindowID:Set<UInt64>] = [267:[11],3591:[11],33196:[11],278:[11],3847:[11]]
        func resolve(_ reverse: [CGWindowID:Set<UInt64>], ax: Set<CGWindowID> = []) -> SpatialDockOrdinaryInventory.OrderedQuartzTarget? {
            inventory.orderedQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:ax,contradicted:[],
                                               ambiguousAX:false,reverseSpaces:{reverse[$0]})
        }
        let candidate=resolve(allSame)
        XCTAssertEqual(candidate?.window.id,3591,"Only native forward order can select a target")
        XCTAssertEqual(candidate?.attachedCount,5,"Auxiliaries are not proof of a unique visible document")
        XCTAssertEqual(resolve(allSame,ax:[3591])?.window.id,3591)
        XCTAssertNil(resolve(allSame,ax:[278]),"AX identifying a reverse-only sibling is conflicting evidence")
        for bad: Set<UInt64> in [[10],[12],[90],[11,12]] {
            var changed=allSame;changed[278]=bad
            XCTAssertNil(resolve(changed),"Auxiliary on a different/current/fullscreen/multi Space cannot be ignored")
        }
        var unknown=allSame;unknown[278]=nil
        XCTAssertNil(resolve(unknown))
        let noForward=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[],12:[]],records:records,displays:[one])
        XCTAssertNil(noForward.orderedQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                        ambiguousAX:false,reverseSpaces:{allSame[$0]}))
    }

    func testOrderedQuartzFallbackUsesNativeFrontWindowOnlyWithinOneVerifiedRemoteSpace() {
        let scope=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:3,
                                          ordinaryIDs:[10,11,12],allSpaceIDs:[10,11,12,90],fullscreenIDs:[90])
        let big=CGRect(x:50,y:70,width:1200,height:800)
        let second=CGRect(x:80,y:90,width:1440,height:900)
        let proxy=CGRect(x:0,y:0,width:64,height:64)
        let records:[CGWindowID:SpatialDockWindow]=[
            80:.init(id:80,pid:42,bounds:big),
            40:.init(id:40,pid:42,bounds:second),
            1:.init(id:1,pid:42,bounds:proxy)
        ]
        func resolve(orders: [UInt64:[CGWindowID]], reverse: [CGWindowID:Set<UInt64>],
                     ax: Set<CGWindowID> = [], contradicted: Set<CGWindowID> = [],
                     ambiguous: Bool = false, windows: [CGWindowID:SpatialDockWindow]? = nil)
            -> SpatialDockOrdinaryInventory.OrderedQuartzTarget? {
            SpatialDockOrdinaryInventory(desktops:[scope],orders:orders,records:windows ?? records,displays:[one])
                .orderedQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:ax,contradicted:contradicted,
                                          ambiguousAX:ambiguous,reverseSpaces:{ reverse[$0] })
        }
        let sameOrder:[UInt64:[CGWindowID]]=[10:[],11:[999,80,40],12:[]]
        let sameMembership:[CGWindowID:Set<UInt64>]=[80:[11],40:[11],1:[]]
        let chosen=resolve(orders:sameOrder,reverse:sameMembership)
        XCTAssertEqual(chosen?.window.id,80,"Native front order, not lowest window ID")
        XCTAssertEqual(chosen?.attachedCount,2,"Detached tiny proxy is not a document window")
        XCTAssertEqual(resolve(orders:[10:[],11:[40,80],12:[]],reverse:sameMembership)?.window.id,40)
        XCTAssertNil(resolve(orders:[10:[],11:[80],12:[40]],reverse:[80:[11],40:[12],1:[]]),
                     "No comparable order across distinct source Spaces")
        XCTAssertNil(resolve(orders:[10:[80],11:[40],12:[]],reverse:[80:[10],40:[11],1:[]]),
                     "Never relocate a sibling when an exact window is already local")
        XCTAssertNil(resolve(orders:sameOrder,reverse:[80:[11],40:[11]]),"Unknown is not detached")
        XCTAssertNil(resolve(orders:sameOrder,reverse:[80:[11],40:[11,90],1:[]]))
        XCTAssertNil(resolve(orders:sameOrder,reverse:sameMembership,ax:[999]))
        XCTAssertNil(resolve(orders:sameOrder,reverse:sameMembership,contradicted:[40]))
        XCTAssertNil(resolve(orders:sameOrder,reverse:sameMembership,ambiguous:true))
        XCTAssertNil(resolve(orders:[10:[],11:[],12:[]],reverse:[1:[]],windows:[1:records[1]!]),
                     "Gemini-like detached 64x64 proxy must use the native fallback")
    }

    func testPinnedQuartzFallbackOnlyMovesOneExactRemoteOrdinaryWindow() {
        let scope=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                          ordinaryIDs:[10,11],allSpaceIDs:[10,11,90],fullscreenIDs:[90])
        let bounds=CGRect(x:50,y:70,width:500,height:400)
        let record=SpatialDockWindow(id:99,pid:42,bounds:bounds)
        let inventory=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[99]],
                                                   records:[99:record],displays:[one])
        func target(_ ax: Set<CGWindowID> = [], _ contradicted: Set<CGWindowID> = [],
                    ambiguous: Bool = false, spaces: Set<UInt64>? = [11]) -> SpatialDockWindow? {
            inventory.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:ax,contradicted:contradicted,
                                             ambiguousAX:ambiguous,reverseSpaces:{ _ in spaces })
        }
        XCTAssertEqual(target()?.id, 99, "AXWindows may be empty before the inactive ordinary window moves")
        XCTAssertEqual(target([99])?.scopeSpaceID, 11)
        XCTAssertNil(target([100]), "A distinct AX identity prevents choosing a proxy or sibling")
        XCTAssertNil(target([99],[99]), "Explicit AX nonstandard or fullscreen is contradictory")
        XCTAssertNil(target(ambiguous:true))
        XCTAssertNil(target(spaces:[10,11]))
        XCTAssertNil(target(spaces:[90]))
        XCTAssertNil(target(spaces:[10]))
        XCTAssertNil(target(spaces:nil))
        XCTAssertNil(inventory.uniqueQuartzMoveTarget(pid:42,currentSpace:11,axWindowIDs:[],contradicted:[],
                                                       ambiguousAX:false,reverseSpaces:{ _ in [11] }))
        XCTAssertEqual(inventory.uniqueQuartzMoveTarget(pid:42,currentSpace:11,axWindowIDs:[99],contradicted:[],
                                                         ambiguousAX:false,requireRemote:false,reverseSpaces:{ _ in [11] })?.id,99)
        XCTAssertNil(inventory.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[99],contradicted:[],
                                                       ambiguousAX:false,requireRemote:false,reverseSpaces:{ _ in [11] }))
        let twoRecords=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[99,100]],
                                                    records:[99:record,100:.init(id:100,pid:42,bounds:bounds)],
                                                    displays:[one])
        XCTAssertNil(twoRecords.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                        ambiguousAX:false,reverseSpaces:{ _ in [11] }))
        let reverseOnly=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[]],records:[99:record],displays:[one])
        XCTAssertNil(reverseOnly.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                        ambiguousAX:false,reverseSpaces:{ _ in [11] }))
        // Native real-world fixture: one ordinary document ID and a second
        // detached 500×500 AppKit internal surface with no Space either way.
        let detached=SpatialDockOrdinaryInventory(desktops:[scope],orders:[10:[],11:[99]],
                                                   records:[99:record,100:.init(id:100,pid:42,bounds:CGRect(x:0,y:0,width:500,height:500))],
                                                   displays:[one])
        XCTAssertEqual(detached.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                        ambiguousAX:false,reverseSpaces:{ $0 == 99 ? [11] : [] })?.id,99)
        XCTAssertNil(detached.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                       ambiguousAX:false,reverseSpaces:{ $0 == 99 ? [11] : nil }))
        XCTAssertNil(detached.uniqueQuartzMoveTarget(pid:42,currentSpace:10,axWindowIDs:[],contradicted:[],
                                                       ambiguousAX:false,reverseSpaces:{ _ in [11] }))
    }

    func testOrdinaryInventorySharedTopologyRequiresUniqueGeometryOverlap(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,ordinaryIDs:[10,11])
        let b=SpatialDockDesktopScope(display:2,currentID:10,currentType:0,ordinaryCount:2,ordinaryIDs:[10,11])
        let inventory=SpatialDockOrdinaryInventory(desktops:[a,b],orders:[10:[],11:[1]],records:[:],displays:[one,two])
        XCTAssertEqual(inventory.target(id:1,pid:42,bounds:CGRect(x:1800,y:50,width:300,height:400),reverseSpaces:[11])?.scopeDisplay,2)
        XCTAssertNil(inventory.target(id:1,pid:42,bounds:CGRect(x:1628,y:50,width:200,height:400),reverseSpaces:[11]))
        XCTAssertNil(inventory.target(id:1,pid:42,bounds:CGRect(x:-5000,y:50,width:200,height:400),reverseSpaces:[11]))
    }

    func testSingleOrdinaryDesktopIncludesAllRegularAppsEvenWithoutWindows(){
        let scope=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:1)
        XCTAssertEqual(SpatialDockSpaceScope.project(desktops:[scope],displays:[one],pids:[9,2,5],records:[:],workspaceOrders:[:]).apps[1],[2,5,9])
        let full=SpatialDockDesktopScope(display:1,currentID:99,currentType:4,ordinaryCount:1)
        XCTAssertTrue(SpatialDockSpaceScope.project(desktops:[full],displays:[one],pids:[9,2,5],records:[:],workspaceOrders:[:]).apps.isEmpty)
    }

    /// Opt-in real temporary Spaces. No user's documents are opened.
    @MainActor
    func testLiveNativeFullscreenInventoryAndExactReturn() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_FULLSCREEN_LIVE"] == "1" else {
            throw XCTSkip("Opt-in test changes to a disposable native fullscreen Space")
        }
        let app = NSApplication.shared
        let previous = NSWorkspace.shared.frontmostApplication
        let originalPolicy = app.activationPolicy()
        app.setActivationPolicy(.regular)
        defer { app.setActivationPolicy(originalPolicy) }
        func displays() -> [SpatialDockDisplay] {
            NSScreen.screens.compactMap { screen in
                SpatialDockController.displayGeometry(screen)
            }
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let display = try XCTUnwrap(SpatialDockController.displayID(screen))
        guard SpatialDockSpaceScope.topology(displays: displays())?.first(where: { $0.display == display })?.isOrdinary == true else {
            throw XCTSkip("Start the fixture from an ordinary Space")
        }
        func window(_ title: String, shift: CGFloat) -> NSWindow {
            let v = screen.visibleFrame
            let window = NSWindow(contentRect: CGRect(x: v.midX - 250 + shift, y: v.midY - 170, width: 500, height: 340),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false, screen: screen)
            window.title = title; window.isReleasedWhenClosed = false; window.collectionBehavior = [.fullScreenPrimary]
            return window
        }
        func wait(_ seconds: TimeInterval, until: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            repeat { if until() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.08)) } while Date() < deadline
            return until()
        }
        let ordinary = window("Finder X fullscreen fixture · ordinary", shift: -35)
        let full = window("Finder X fullscreen fixture · fullscreen", shift: 35)
        defer {
            if full.styleMask.contains(.fullScreen) { full.toggleFullScreen(nil); _ = wait(5) { !full.styleMask.contains(.fullScreen) } }
            full.orderOut(nil); ordinary.orderOut(nil); full.close(); ordinary.close()
            if let previous, previous.processIdentifier != getpid(), !previous.isTerminated { _ = previous.activate(options: []) }
        }
        ordinary.makeKeyAndOrderFront(nil); full.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
        _ = wait(1) { full.isKeyWindow }
        full.toggleFullScreen(nil)
        XCTAssertTrue(wait(8) {
            full.styleMask.contains(.fullScreen) && SpatialDockSpaceScope.topology(displays: displays())?.first(where: { $0.display == display })?.currentType == 4
        })
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let id = try XCTUnwrap(SpatialDockPolicy.windowID(for: full.windowNumber))
        let top = try XCTUnwrap(SpatialDockSpaceScope.topology(displays: displays())?.first(where: { $0.display == display }))
        let scope = try XCTUnwrap(SpatialDockSpaceScope.membership(displays: displays(), pids: [getpid()], includeFullscreen: true))
        XCTAssertTrue(scope.blocked.contains(display), "The custom Dock must not cover the fullscreen surface")
        let group = try XCTUnwrap(scope.fullscreenGroups.first(where: { $0.pid == getpid() }))
        let target = try XCTUnwrap(group.windows.first(where: { $0.id == id }), "Recover the actual fullscreen NSWindow even when the workspace lists its compositor wrapper")
        XCTAssertEqual(target.scopeSpaceID, top.currentID)
        ordinary.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
        guard wait(5, until: { SpatialDockSpaceScope.topology(displays: displays())?.first(where: { $0.display == display })?.isOrdinary == true }) else {
            throw XCTSkip("System settings did not switch to the ordinary fixture window")
        }
        let ordinaryScope = try XCTUnwrap(SpatialDockSpaceScope.membership(displays: displays(), pids: [getpid()], includeFullscreen: true))
        XCTAssertTrue(ordinaryScope.fullscreenGroups.flatMap(\.windows).contains { SpatialDockPolicy.sameFullscreenTarget(target, $0) })
        XCTAssertFalse(ordinaryScope.assignedIDs(pid: getpid(), display: display)?.contains(id) ?? true)
        let index = SpatialDockWindowIndex(), token = index.beginInteraction()
        let identity = try XCTUnwrap(SpatialDockProcessIdentity.read(NSRunningApplication.current))
        var result: Bool?
        index.activateFullscreenWindow(target, displays: displays(), expectedLaunch: identity, token: token) { result = $0 }
        XCTAssertTrue(wait(6) { result != nil && SpatialDockSpaceScope.topology(displays: displays())?.first(where: { $0.display == display })?.currentID == top.currentID })
        XCTAssertEqual(result, true)
        print("SPATIAL_FULLSCREEN_NATIVE actualWindowRecovered=true ordinaryVisible=true targetSpaceActivated=true")
        if ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_PINNED_HERE_LIVE"] == "1" {
            // The same running fixture owns a fullscreen window elsewhere.
            // Return to its ordinary window, close only that temporary window,
            // then use the same current-desktop route as a pinned app click.
            ordinary.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
            guard wait(5, until: { SpatialDockSpaceScope.topology(displays: displays())?.first(where: { $0.display == display })?.isOrdinary == true }) else {
                throw XCTSkip("System did not return to the ordinary fixture window")
            }
            // Match the production controller: do not click during the
            // WindowServer's asynchronous ordinary/fullscreen transition.
            RunLoop.main.run(until: Date().addingTimeInterval(0.65))
            let here = try XCTUnwrap(SpatialDockSpaceScope.topology(displays: displays())?.first(where: { $0.display == display })?.currentID)
            ordinary.orderOut(nil); ordinary.close()
            XCTAssertTrue(wait(4) {
                guard let snapshot = SpatialDockSpaceScope.membership(displays: displays(), pids: [getpid()], includeFullscreen: true) else { return false }
                return snapshot.activeIDs[display] == here &&
                       snapshot.assignedIDs(pid: getpid(), display: display)?.isEmpty == true &&
                       snapshot.fullscreenGroups.flatMap(\.windows).contains { SpatialDockPolicy.sameFullscreenTarget(target, $0) }
            }, "Wait for the closed ordinary window and fullscreen compositor to settle")
            let ownIDs = app.windows.compactMap { w -> String? in
                guard let wid = SpatialDockPolicy.windowID(for: w.windowNumber), w.styleMask.contains(.titled) else { return nil }
                return "\(wid):full=\(w.styleMask.contains(.fullScreen)):visible=\(w.isVisible):spaces=\(String(describing:SpatialDockSpaceScope.spaces(for:[wid])))"
            }
            print("SPATIAL_FULLSCREEN_ONLY_FIXTURE windows=\(ownIDs) inventory=\(String(describing:SpatialDockSpaceScope.ordinaryInventory(displays:displays(),pid:getpid())?.records.keys.sorted()))")
            var creationCalls = 0
            var opened: SpatialDockPinnedHereResult?
            let localToken = index.beginInteraction()
            index.openRunningPinnedAppHere(pid: getpid(), display: display, displays: displays(), expectedIdentity: identity,
                                           token: localToken, expectedSpace: here, openOwnWindow: {
                creationCalls += 1; return false
            }, completion: { opened = $0 })
            XCTAssertTrue(wait(5) { opened != nil })
            XCTAssertEqual(opened, .fullscreenOnly)
            XCTAssertEqual(creationCalls, 0, "An existing fullscreen window is not a windowless app")
            let final = try XCTUnwrap(SpatialDockSpaceScope.membership(displays: displays(), pids: [getpid()], includeFullscreen: true))
            XCTAssertEqual(final.activeIDs[display], here, "Pinned click must not switch to the prior fullscreen space")
            XCTAssertTrue(final.assignedIDs(pid: getpid(), display: display)?.isEmpty == true)
            XCTAssertTrue(final.fullscreenGroups.flatMap(\.windows).contains { SpatialDockPolicy.sameFullscreenTarget(target, $0) })
            XCTAssertTrue(full.styleMask.contains(.fullScreen), "Do not move or exit the existing fullscreen window")
            print("SPATIAL_PINNED_HERE_NATIVE noDuplicate=true existingFullscreenPreserved=true result=\(String(describing:opened))")
        }
    }

    @MainActor
    func testLivePinnedExistingWindowMovesWithoutCreatingOrSwitching() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_PINNED_MOVE_LIVE"] == "1" else {
            throw XCTSkip("Opt-in native ordinary-space move with a disposable window")
        }
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        app.setActivationPolicy(.regular)
        defer { app.setActivationPolicy(policy) }
        let screen = try XCTUnwrap(NSScreen.main)
        let display = try XCTUnwrap(SpatialDockController.displayID(screen))
        let displays = NSScreen.screens.compactMap { screen in
            SpatialDockController.displayGeometry(screen)
        }
        let desktop = try XCTUnwrap(SpatialDockSpaceScope.topology(displays: displays)?.first(where: { $0.display == display && $0.isOrdinary }))
        guard let other = desktop.ordinaryIDs.first(where: { $0 != desktop.currentID }) else {
            throw XCTSkip("Requires two ordinary desktops on the same display")
        }
        func wait(_ seconds: TimeInterval, _ check: () -> Bool) -> Bool {
            let until = Date().addingTimeInterval(seconds)
            repeat { if check() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } while Date() < until
            return check()
        }
        let frame = screen.visibleFrame
        let native = NSWindow(contentRect: CGRect(x: frame.midX-220,y:frame.midY-130,width:440,height:260),
                              styleMask: [.titled,.closable,.resizable,.miniaturizable], backing: .buffered, defer: false, screen: screen)
        native.isReleasedWhenClosed = false
        native.title = "FinderX disposable pinned-window QA"
        let text = NSTextField(string: "Unsaved local fixture state 2837")
        native.contentView = text
        defer { native.orderOut(nil); native.close() }
        native.orderFrontRegardless()
        let id = try XCTUnwrap(SpatialDockPolicy.windowID(for: native.windowNumber))
        let current = desktop.currentID
        XCTAssertTrue(wait(2) { SpatialDockSpaceScope.spaces(for:[id]) == [current] })
        guard FinderXRequestWindowSpaceMove(id, other) else { throw XCTSkip("Native move bridge unavailable") }
        XCTAssertTrue(wait(3) { SpatialDockSpaceScope.spaces(for:[id]) == [other] })
        XCTAssertEqual(SpatialDockSpaceScope.topology(displays: displays)?.first(where: { $0.display == display })?.currentID,current)
        let index = SpatialDockWindowIndex()
        let identity = try XCTUnwrap(SpatialDockProcessIdentity.read(NSRunningApplication.current))
        var opens = 0
        var result: SpatialDockPinnedHereResult?
        for _ in 0..<2 {
            let token = index.beginInteraction()
            index.openRunningPinnedAppHere(pid: getpid(), display: display, displays: displays,
                                           expectedIdentity: identity, token: token, expectedSpace: current,
                                           openOwnWindow: { opens += 1; return false },
                                           completion: { result = $0 })
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
        XCTAssertTrue(wait(4) { SpatialDockSpaceScope.spaces(for:[id]) == [current] && result != nil })
        XCTAssertEqual(SpatialDockPolicy.windowID(for:native.windowNumber),id)
        XCTAssertEqual(text.stringValue,"Unsaved local fixture state 2837")
        XCTAssertEqual(opens,0)
        XCTAssertEqual(SpatialDockSpaceScope.topology(displays:displays)?.first(where: { $0.display == display })?.currentID,current)
        XCTAssertTrue(result == .movedHere || result == .focused, "Expected verified arrival or focus, got \(String(describing:result))")
        print("SPATIAL_PINNED_MOVE_NATIVE sameWindowID=true savedState=true noCreation=true currentDesktopUnchanged=true")
    }

    func testFullscreenGroupsAreGlobalButOrdinaryWindowsRemainLocal(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                      ordinaryIDs:[10,11],allSpaceIDs:[10,11,90,91],fullscreenIDs:[90,91])
        let b=SpatialDockDesktopScope(display:2,currentID:92,currentType:4,ordinaryCount:1,
                                      ordinaryIDs:[20],allSpaceIDs:[20,92],fullscreenIDs:[92])
        let leftSplit=CGRect(x:0,y:0,width:545,height:1117)
        let rightSplit=CGRect(x:545,y:0,width:1183,height:1117)
        let records:[CGWindowID:SpatialDockWindow]=[
            1:.init(id:1,pid:10,bounds:one.bounds),
            2:.init(id:2,pid:10,bounds:two.bounds),
            3:.init(id:3,pid:11,bounds:leftSplit),
            4:.init(id:4,pid:12,bounds:rightSplit),
            5:.init(id:5,pid:10,bounds:CGRect(x:40,y:60,width:500,height:400))
        ]
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[10,11,12],
            records:records,workspaceOrders:[1:[5]],fullscreenOrders:[90:[1,1],91:[3,4],92:[2]])
        XCTAssertEqual(scope.blocked,[2])
        XCTAssertEqual(scope.apps,[1:[10]])
        XCTAssertEqual(scope.windowOwners,[5:1])
        XCTAssertEqual(scope.fullscreenGroups.map(\.pid),[10,11,12])
        let group=scope.fullscreenGroups.first
        XCTAssertEqual(group?.windows.map(\.id),[1,2])
        XCTAssertEqual(group?.windows.map(\.scopeDisplay),[1,2])
        XCTAssertEqual(group?.windows.map(\.scopeSpaceID),[90,92])
        XCTAssertEqual(scope.fullscreenGroups.dropFirst().compactMap{$0.windows.first?.scopeSpaceID},[91,91])
    }

    func testNativeFullscreenWithMeasuredTopReservationAppearsOnEveryOrdinaryRailWithoutMoving() {
        let screen = SpatialDockDisplay(id:1,bounds:one.bounds,fullscreenTopInset:33)
        let a = SpatialDockDesktopScope(display:1,currentID:3,currentType:0,ordinaryCount:2,
                                        ordinaryIDs:[3,4],allSpaceIDs:[3,4,581],fullscreenIDs:[581])
        let b = SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:1,
                                        ordinaryIDs:[20],allSpaceIDs:[20])
        let content = CGRect(x:0,y:33,width:1728,height:1084)
        let records:[CGWindowID:SpatialDockWindow] = [
            4417:.init(id:4417,pid:82631,bounds:content),
            38081:.init(id:38081,pid:82631,bounds:CGRect(x:0,y:33,width:1728,height:44)),
            5000:.init(id:5000,pid:82631,bounds:content), // reverse-only alias
            5001:.init(id:5001,pid:42,bounds:content),    // ordinary maximized
            5002:.init(id:5002,pid:43,bounds:content),    // contradictory reverse
            5003:.init(id:5003,pid:44,bounds:content),    // unknown reverse
            5004:.init(id:5004,pid:45,bounds:CGRect(x:0,y:33,width:1728,height:1000))
        ]
        let reverse:[CGWindowID:Set<UInt64>] = [4417:[581],38081:[581],5000:[581],5001:[3],5002:[3,581],5004:[581]]
        let pids:Set<pid_t> = [82631,42,43,44,45]
        let direct:[UInt64:[CGWindowID]] = [581:[4417,38081,5001,5002,5003,5004]]
        let merged:[UInt64:[CGWindowID]] = [581:direct[581]! + [5000]]
        var queried:Set<CGWindowID> = []
        let scope = SpatialDockSpaceScope.project(desktops:[a,b],displays:[screen,two],pids:pids,records:records,
            workspaceOrders:[1:[5001],2:[]],fullscreenOrders:merged,directFullscreenOrders:direct,
            fullscreenReverseSpaces:{ queried.insert($0); return reverse[$0] })
        XCTAssertEqual(scope.fullscreenGroups.map(\.pid),[82631])
        XCTAssertEqual(scope.fullscreenGroups[0].windows.map(\.id),[4417])
        XCTAssertEqual(scope.fullscreenGroups[0].windows.first?.scopeSpaceID,581)
        XCTAssertEqual(scope.fullscreenGroups[0].windows.first?.scopeDisplay,1)
        XCTAssertEqual(queried,[4417,5002,5003])
        XCTAssertEqual(scope.windowOwners,[5001:1])
        XCTAssertFalse(SpatialDockPolicy.fullscreenCandidate(content,display:screen.bounds), "Do not change ordinary geometry heuristics")
        let apps = [SpatialDockAppDescriptor(pid:82631,path:nil,title:"WeTERM")]
        for display in [screen,two] {
            let groups = (scope.apps[display.id] ?? []).map { SpatialDockAppGroup(pid:$0,windows:[]) }
            let rail = SpatialDockRailPolicy.compose(pins:[],groups:groups,applications:apps,fullscreenGroups:scope.fullscreenGroups)
            XCTAssertTrue(rail.contains { $0.id == .fullscreen(82631) && $0.indicator == .elsewhere })
            XCTAssertFalse(rail.contains { $0.id == .process(82631) })
        }
        let inventory = SpatialDockOrdinaryInventory(desktops:[a,b],orders:[3:[5001],4:[],20:[]],records:records,displays:[screen,two])
        XCTAssertNil(inventory.target(id:4417,pid:82631,bounds:content,reverseSpaces:[581]))
        XCTAssertNil(inventory.processMoveIDs(pid:82631,currentSpace:3,display:1,allOwnedIDs:[4417,38081],reverseSpaces:{reverse[$0]}))
        let noInset = SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:pids,records:records,
            workspaceOrders:[1:[5001],2:[]],fullscreenOrders:direct,fullscreenReverseSpaces:{reverse[$0]})
        XCTAssertTrue(noInset.fullscreenGroups.isEmpty)
        let mirror = SpatialDockDisplay(id:2,bounds:one.bounds,fullscreenTopInset:33)
        let ambiguous = SpatialDockSpaceScope.project(desktops:[a,b],displays:[screen,mirror],pids:pids,records:records,
            workspaceOrders:[1:[5001],2:[]],fullscreenOrders:direct,fullscreenReverseSpaces:{reverse[$0]})
        XCTAssertTrue(ambiguous.fullscreenGroups.isEmpty)
        let aliases = SpatialDockSpaceScope.mergingFullscreenAliases(desktops:[a,b],displays:[screen,two],
            records:records,eligiblePIDs:pids,fullscreenOrders:direct,ordinaryWindows:[5001],reverseSpaces:{reverse[$0]})
        XCTAssertFalse(aliases[581]?.contains(5000) == true)
    }

    /// Opt-in production projection against a currently open real WeTERM
    /// native fullscreen Space. Read-only: no activation or Space change.
    @MainActor
    func testLiveWeTERMNativeFullscreenReadOnly() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_WETERM_FULLSCREEN_READ_ONLY"] == "1" else {
            throw XCTSkip("Opt-in read-only inventory of an existing WeTERM fullscreen window")
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"com.tencent.weterm").first,
              !app.isTerminated else { throw XCTSkip("WeTERM is not running") }
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        let topology = try XCTUnwrap(SpatialDockSpaceScope.topology(displays:displays))
        let pid = app.processIdentifier
        let metadata = try XCTUnwrap(SpatialDockSpaceScope.windowMetadata(regularPIDs:[pid]))
        var expected = Set<CGWindowID>()
        for sid in Set(topology.flatMap(\.fullscreenIDs)) {
            guard let order = SpatialDockSpaceScope.workspaceWindowOrder(spaceID:sid) else { continue }
            for id in order {
                guard let record = metadata.records[id], SpatialDockSpaceScope.spaces(for:[id]) == Set([sid]),
                      displays.contains(where:{ screen in
                          screen.fullscreenTopInset > 2 &&
                          abs(record.bounds.minY - screen.bounds.minY - screen.fullscreenTopInset) <= 2 &&
                          abs(record.bounds.maxY - screen.bounds.maxY) <= 2 &&
                          abs(record.bounds.width - screen.bounds.width) <= 2
                      }) else { continue }
                expected.insert(id)
            }
        }
        guard !expected.isEmpty else { throw XCTSkip("Current WeTERM windows do not match the measured fullscreen reservation fixture") }
        let scope = try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:[pid],metadata:metadata,knownTopology:topology,includeFullscreen:true))
        let group = try XCTUnwrap(scope.fullscreenGroups.first(where:{$0.pid == pid}))
        XCTAssertTrue(expected.isSubset(of:Set(group.windows.map(\.id))))
        XCTAssertEqual(SpatialDockSpaceScope.topology(displays:displays),topology)
        print("WETERM_FULLSCREEN_READ_ONLY windows=\(expected.sorted()) projected=\(group.windows.map(\.id)) topInsets=\(displays.map(\.fullscreenTopInset))")
    }

    func testFullscreenOnlySyntheticAppDoesNotDuplicateTheDedicatedGroup(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:1,
                                      ordinaryIDs:[10],allSpaceIDs:[10,90,91],fullscreenIDs:[90,91])
        let records:[CGWindowID:SpatialDockWindow]=[
            1:.init(id:1,pid:10,bounds:one.bounds),
            2:.init(id:2,pid:11,bounds:one.bounds),
            3:.init(id:3,pid:11,bounds:CGRect(x:20,y:40,width:500,height:400))
        ]
        let scope=SpatialDockSpaceScope.project(desktops:[a],displays:[one],pids:[10,11,12],records:records,
            workspaceOrders:[1:[3]],fullscreenOrders:[90:[1],91:[2]])
        XCTAssertEqual(scope.fullscreenGroups.map(\.pid),[10,11])
        XCTAssertEqual(scope.apps[1],[11,12])
        XCTAssertEqual(scope.windowOwners,[3:1])
        // Missing fullscreen query must leave existing single-desktop fallback untouched.
        let unavailable=SpatialDockSpaceScope.project(desktops:[a],displays:[one],pids:[10,11,12],records:records,
            workspaceOrders:[1:[3]])
        XCTAssertTrue(unavailable.fullscreenGroups.isEmpty)
        XCTAssertEqual(unavailable.apps[1],[10,11,12])
    }

    func testFullscreenProjectionRejectsStickyAmbiguousStaleAndAuxiliaryRecords(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
                                      ordinaryIDs:[10,11],allSpaceIDs:[10,11,90,91,93],fullscreenIDs:[90,91])
        let records:[CGWindowID:SpatialDockWindow]=[
            1:.init(id:1,pid:10,bounds:one.bounds),
            2:.init(id:2,pid:11,bounds:one.bounds),
            3:.init(id:3,pid:12,bounds:one.bounds),
            4:.init(id:4,pid:13,bounds:one.bounds),
            5:.init(id:5,pid:14,bounds:CGRect(x:20,y:20,width:200,height:100)),
            6:.init(id:6,pid:15,bounds:one.bounds),
            8:.init(id:8,pid:17,bounds:one.bounds),
            9:.init(id:9,pid:18,bounds:one.bounds)
        ]
        let scope=SpatialDockSpaceScope.project(desktops:[a],displays:[one],pids:[10,11,12,13,14,17,18],
            records:records,workspaceOrders:[1:[2]],fullscreenOrders:[
                90:[1,1,2,3,4,5,6,7,8],91:[4],93:[9]
            ],inactiveOrdinaryWindows:[3])
        // 2: current ordinary duplicate, 3: inactive ordinary duplicate,
        // 4: multiple fullscreen spaces, 5: auxiliary surface, 6: ineligible PID,
        // 7: stale missing metadata, 9: unknown non-fullscreen space.
        XCTAssertEqual(scope.fullscreenGroups.flatMap(\.windows).map(\.id),[1,8])
        XCTAssertEqual(scope.windowOwners,[2:1])
    }

    func testFullscreenReverseAliasesRequireSpecificAuthoritativeSamePIDSpace(){
        let desktop=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:1,
                                            ordinaryIDs:[10],allSpaceIDs:[10,90,91],fullscreenIDs:[90,91])
        let records:[CGWindowID:SpatialDockWindow]=[
            1:.init(id:1,pid:10,bounds:one.bounds),   // forward wrapper
            2:.init(id:2,pid:10,bounds:one.bounds),   // exact fullscreen alias
            3:.init(id:3,pid:10,bounds:one.bounds),   // ordinary membership
            4:.init(id:4,pid:10,bounds:one.bounds),   // multiple reverse Spaces
            5:.init(id:5,pid:11,bounds:one.bounds),   // PID mismatches reverse Space
            6:.init(id:6,pid:11,bounds:one.bounds),   // another forward wrapper
            7:.init(id:7,pid:10,bounds:one.bounds),   // wrong authoritative Space PID
            8:.init(id:8,pid:10,bounds:CGRect(x:20,y:50,width:400,height:300)),
            9:.init(id:9,pid:10,bounds:one.bounds),   // reverse points ordinary
            10:.init(id:10,pid:99,bounds:one.bounds)  // no authoritative PID
        ]
        let reverse:[CGWindowID:Set<UInt64>]=[2:[90],3:[90],4:[90,91],5:[90],7:[91],8:[90],9:[10],10:[90]]
        var queried:[CGWindowID]=[]
        let merged=SpatialDockSpaceScope.mergingFullscreenAliases(desktops:[desktop],displays:[one],
            records:records,eligiblePIDs:[10,11,99],fullscreenOrders:[90:[1,1],91:[6]],ordinaryWindows:[3],
            reverseSpaces:{ id in queried.append(id);return reverse[id] })
        XCTAssertEqual(merged,[90:[1,1,2],91:[6]])
        XCTAssertEqual(queried,[2,4,5,7,9])
        let scope=SpatialDockSpaceScope.project(desktops:[desktop],displays:[one],pids:[10,11,99],
            records:records,workspaceOrders:[1:[3]],fullscreenOrders:merged)
        XCTAssertEqual(scope.fullscreenGroups.first?.windows.map(\.id),[1,2])
        XCTAssertEqual(scope.fullscreenGroups.first?.windows.map(\.scopeSpaceID),[90,90])
        XCTAssertEqual(scope.windowOwners,[3:1])
    }

    func testSharedTopologyFullscreenGroupUsesAUniquePhysicalDisplay(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:1,
                                      ordinaryIDs:[10],allSpaceIDs:[10,90],fullscreenIDs:[90])
        let b=SpatialDockDesktopScope(display:2,currentID:10,currentType:0,ordinaryCount:1,
                                      ordinaryIDs:[10],allSpaceIDs:[10,90],fullscreenIDs:[90])
        let records:[CGWindowID:SpatialDockWindow]=[
            1:.init(id:1,pid:10,bounds:one.bounds),
            2:.init(id:2,pid:10,bounds:two.bounds),
            3:.init(id:3,pid:12,bounds:CGRect(x:-5000,y:0,width:1728,height:1117))
        ]
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[10,12],
            records:records,workspaceOrders:[1:[],2:[]],fullscreenOrders:[90:[1,2,3]])
        XCTAssertEqual(scope.fullscreenGroups.count,1)
        XCTAssertEqual(scope.fullscreenGroups.first?.windows.map(\.scopeDisplay),[1,2])
        XCTAssertEqual(scope.fullscreenGroups.first?.windows.map(\.scopeSpaceID),[90,90])
        XCTAssertTrue(scope.windowOwners?.isEmpty == true)
    }

    func testMultipleDesktopMembershipAndCrossDisplayAreConservative(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2)
        let b=SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:2)
        let records:[CGWindowID:SpatialDockWindow]=[
            11:.init(id:11,pid:1,bounds:CGRect(x:20,y:20,width:500,height:400)),
            12:.init(id:12,pid:2,bounds:CGRect(x:1800,y:20,width:500,height:400)),
            13:.init(id:13,pid:3,bounds:CGRect(x:20,y:20,width:500,height:400)),
            14:.init(id:14,pid:4,bounds:CGRect(x:20,y:20,width:500,height:400)),
            15:.init(id:15,pid:4,bounds:CGRect(x:1800,y:20,width:500,height:400))
        ]
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[1,2,3,4,5],
            records:records,workspaceOrders:[1:[11,14],2:[12,15]])
        XCTAssertEqual(scope.apps[1],[1,4]);XCTAssertEqual(scope.apps[2],[2,4])
        XCTAssertFalse(scope.apps.values.flatMap{$0}.contains(3))
        XCTAssertFalse(scope.apps.values.flatMap{$0}.contains(5))
        var visible=records[11]!;visible.scopeDisplay=1;visible.scopeSpaceID=10
        let groups=SpatialDockPolicy.groups(windows:[visible],displays:[one,two],previousOwners:[:],previousOrder:[1:[4,1]],supplementalApps:scope.apps).groups
        XCTAssertEqual(groups[1]?.map(\.pid),[4,1]);XCTAssertEqual(groups[2]?.map(\.pid),[2,4])
        XCTAssertEqual(groups[1]?.first?.windows,[])
        XCTAssertEqual(groups[1]?.last?.windows,[visible])
    }

    func testAuthoritativeOwnerWinsOverProxyGeometryAndSharedWindowIsNotDuplicated(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2)
        let b=SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:2)
        let w=SpatialDockWindow(id:71,pid:42,bounds:CGRect(x:1900,y:10,width:200,height:120))
        let s=SpatialDockWindow(id:72,pid:43,bounds:CGRect(x:100,y:10,width:400,height:200))
        let unknown=SpatialDockWindow(id:73,pid:44,bounds:CGRect(x:-5000,y:0,width:200,height:120))
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[42,43,44],
            records:[71:w,72:s,73:unknown],workspaceOrders:[1:[71,72,73,71],2:[72,73]])
        XCTAssertEqual(scope.windowOwners,[71:1,72:1])
        XCTAssertEqual(scope.apps[1],[42,43]);XCTAssertEqual(scope.apps[2],[])
        XCTAssertEqual(scope.windowOrderByDisplay?[1],[71,72])
        var displayed=w;displayed.scopeDisplay=1;displayed.scopeSpaceID=10
        let result=SpatialDockPolicy.groups(windows:[displayed],displays:[one,two],previousOwners:[71:2],previousOrder:[:],supplementalApps:scope.apps)
        XCTAssertEqual(result.owners[71],1)
        XCTAssertEqual(result.groups[1]?.map(\.pid),[42,43]);XCTAssertEqual(result.groups[2],[])
        XCTAssertTrue(scope.permitsParked(displayed,display:1))
        XCTAssertFalse(scope.permitsParked(displayed,display:2))
        displayed.scopeSpaceID=99
        XCTAssertFalse(scope.permitsParked(displayed,display:1))
    }

    func testSharedDesktopAcrossScreensKeepsOnlyOneOwnerForEachWindow(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2)
        let b=SpatialDockDesktopScope(display:2,currentID:10,currentType:0,ordinaryCount:2)
        let first=SpatialDockWindow(id:1,pid:77,bounds:CGRect(x:100,y:100,width:500,height:600))
        let second=SpatialDockWindow(id:2,pid:77,bounds:CGRect(x:1800,y:100,width:400,height:600))
        let spanning=SpatialDockWindow(id:3,pid:88,bounds:CGRect(x:1628,y:100,width:200,height:600))
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[77,88],records:[1:first,2:second,3:spanning],
            workspaceOrders:[1:[1,2,3],2:[1,2,3]],previousOwners:[3:2])
        XCTAssertEqual(scope.windowOwners,[1:1,2:2,3:2])
        XCTAssertEqual(scope.apps,[1:[77],2:[77,88]])
        XCTAssertEqual(scope.assignedIDs(pid:77,display:1),[1])
        XCTAssertEqual(scope.assignedIDs(pid:77,display:2),[2])
        XCTAssertFalse(scope.permitsParked(.init(id:3,pid:88,bounds:spanning.bounds,minimized:true,scopeDisplay:1,scopeSpaceID:10),display:1))
    }

    func testUnlistedRunningAppsUseCompleteInventoryWithoutLeakingRealRemoteWindows() {
        // 1 = Gemini-like document on Space 20; 2 = Screen Sharing-like
        // retained singleton Space; 3 = QuickTime-like detached placeholder;
        // 4 = running app without any Quartz surface; 5 = known fullscreen;
        // 6 = ambiguous reverse-only helper; 7 = reverse query failure;
        // 8 = non-document surface positively listed in a remote Space.
        let pids: Set<pid_t> = [1,2,3,4,5,6,7,8]
        let bounds = CGRect(x:50,y:100,width:600,height:400)
        let records: [CGWindowID:SpatialDockWindow] = [
            101:.init(id:101,pid:1,bounds:bounds),
            201:.init(id:201,pid:2,bounds:bounds),
            301:.init(id:301,pid:3,bounds:bounds),
            501:.init(id:501,pid:5,bounds:one.bounds),
            601:.init(id:601,pid:6,bounds:bounds),
            701:.init(id:701,pid:7,bounds:bounds)]
        let owners: [CGWindowID:pid_t] = [101:1,102:1,201:2,202:2,301:3,302:3,501:5,601:6,701:7,801:8]
        let allOrders: [UInt64:[CGWindowID]] = [10:[],20:[101,801],30:[501]]
        var reverseBatches: [Set<CGWindowID>] = []
        let reverse: ([CGWindowID])->Set<UInt64>? = { ids in
            let batch = Set(ids); reverseBatches.append(batch)
            switch batch {
            case [201,202]: return [20]
            case [301,302]: return []
            case [601]: return [10,20]
            default: return nil
            }
        }
        func desktop(_ current: UInt64) -> SpatialDockDesktopScope {
            .init(display:1,currentID:current,currentType:0,ordinaryCount:2,
                  ordinaryIDs:[10,20],allSpaceIDs:[10,20,30],fullscreenIDs:[30])
        }
        var availability = SpatialDockSpaceScope.unlistedAppAvailability(desktops:[desktop(10)],pids:pids,
            rawOwners:owners,allWorkspaceOrders:allOrders,reverseSpaces:reverse)
        XCTAssertEqual(availability,[1:[3,4]],"Detached/windowless apps only; existing remote apps remain absent")
        XCTAssertEqual(Set(reverseBatches),Set<Set<CGWindowID>>([[201,202],[301,302],[601],[701]]),
            "No reverse IPC for positively ordered apps, no per-window AX query")
        var scope = SpatialDockSpaceScope.project(desktops:[desktop(10)],displays:[one],pids:pids,
            records:records,workspaceOrders:[1:[]],fullscreenOrders:[30:[501]],
            inactiveOrdinaryWindows:[101,801],unlistedApps:availability)
        XCTAssertEqual(scope.apps[1],[3,4])
        XCTAssertTrue(scope.windowOwners?.isEmpty == true)
        XCTAssertTrue(scope.globalPIDs.isEmpty,"App-only launchers are not global window bindings")
        XCTAssertTrue(scope.permitsUnlistedApp(pid:3,display:1,expectedSpace:10))
        XCTAssertFalse(scope.permitsUnlistedApp(pid:2,display:1,expectedSpace:10))
        XCTAssertFalse(scope.permitsUnlistedApp(pid:3,display:1,expectedSpace:20), "Stale Space click is refused")
        XCTAssertFalse(scope.permitsUnlistedApp(pid:3,display:1,expectedSpace:nil), "Unknown Space cannot authorize a reopen")

        availability = SpatialDockSpaceScope.unlistedAppAvailability(desktops:[desktop(20)],pids:pids,
            rawOwners:owners,allWorkspaceOrders:allOrders,reverseSpaces:reverse)
        XCTAssertEqual(availability,[1:[2,3,4]],"Singleton retained app appears only on its own desktop")
        scope = SpatialDockSpaceScope.project(desktops:[desktop(20)],displays:[one],pids:pids,
            records:records,workspaceOrders:[1:[101,801]],fullscreenOrders:[30:[501]],unlistedApps:availability)
        XCTAssertEqual(scope.apps[1],[1,2,3,4])
        XCTAssertEqual(scope.windowOwners,[101:1])
        XCTAssertEqual(scope.assignedIDs(pid:2,display:1),[],"Retained app never gets a synthetic action target")
        XCTAssertEqual(scope.assignedIDs(pid:3,display:1),[])
        XCTAssertTrue(scope.permitsUnlistedApp(pid:2,display:1,expectedSpace:20))
        XCTAssertFalse(scope.permitsUnlistedApp(pid:1,display:1,expectedSpace:20), "Real window uses its normal exact path")
        let sample = SpatialDockWindowIndex.transitionProjection(scope:scope,metadata:nil,displays:[one],parked:[])
        XCTAssertEqual(sample?.unlistedApps,[1:[2,3,4]])
        XCTAssertEqual(sample?.supplementalApps,[1:[1,2,3,4]])
    }

    func testUnlistedAvailabilityAbstainsOnIncompleteTopologyAndSharedReverseOwner() {
        let desktop = SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,
            ordinaryIDs:[10,20],allSpaceIDs:[10,20,30],fullscreenIDs:[30])
        let shared = SpatialDockDesktopScope(display:2,currentID:10,currentType:0,ordinaryCount:2,
            ordinaryIDs:[10,20],allSpaceIDs:[10,20,30],fullscreenIDs:[30])
        let owners: [CGWindowID:pid_t] = [1:1,2:2,3:3,4:4]
        let pids: Set<pid_t> = [1,2,3,4]
        let reverse: ([CGWindowID])->Set<UInt64>? = { ids in
            switch ids.first {
            case 1: return [10]
            case 2: return [30]
            case 3: return nil
            case 4: return []
            default: return nil
            }
        }
        XCTAssertEqual(SpatialDockSpaceScope.unlistedAppAvailability(desktops:[desktop],pids:pids,
            rawOwners:owners,allWorkspaceOrders:[10:[],20:[]],reverseSpaces:{ _ in
                XCTFail("Incomplete fullscreen list cannot prove absence"); return []
            }),[:])
        XCTAssertEqual(SpatialDockSpaceScope.unlistedAppAvailability(desktops:[desktop,shared],pids:pids,
            rawOwners:owners,allWorkspaceOrders:[10:[],20:[],30:[]],reverseSpaces:reverse),[1:[4],2:[4]],
            "Do not guess which physical display owns a reverse-only shared-Space app")
        let blocked = SpatialDockDesktopScope(display:1,currentID:30,currentType:4,ordinaryCount:2,
            ordinaryIDs:[10,20],allSpaceIDs:[10,20,30],fullscreenIDs:[30])
        XCTAssertEqual(SpatialDockSpaceScope.unlistedAppAvailability(desktops:[blocked],pids:pids,
            rawOwners:owners,allWorkspaceOrders:[10:[],20:[],30:[]],reverseSpaces:{ _ in
                XCTFail("No ordinary rail should request additional app availability"); return []
            }),[:])
    }

    /// Read-only real membership verification for the three apps reported
    /// 2026-12-27; never activates, opens, closes or moves a user window.
    @MainActor
    func testLiveReportedUnlistedAppsReadOnly() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNLISTED_APPS_READ_ONLY"] == "1" else {
            throw XCTSkip("Opt-in read-only inventory of reported running applications")
        }
        let names = ["Gemini":"com.google.GeminiMacOS","ScreenSharing":"com.apple.ScreenSharing",
                     "QuickTime":"com.apple.QuickTimePlayerX"]
        var apps: [String:pid_t] = [:]
        for (name,bundle) in names {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:bundle)
                .first(where:{$0.activationPolicy == .regular && !$0.isTerminated}) else {
                throw XCTSkip("Reported applications are not all running")
            }
            apps[name] = app.processIdentifier
        }
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        let topology = try XCTUnwrap(SpatialDockSpaceScope.topology(displays:displays))
        let ordinary = topology.filter(\.isOrdinary)
        guard !ordinary.isEmpty, Set(topology.flatMap(\.ordinaryIDs)).count >= 2 else {
            throw XCTSkip("Need stable multi-desktop ordinary topology")
        }
        let pids = Set(NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
        }.map(\.processIdentifier))
        let metadata = try XCTUnwrap(SpatialDockSpaceScope.windowMetadata(regularPIDs:pids))
        let known = Set(topology.flatMap(\.allSpaceIDs))
        var orders: [UInt64:[CGWindowID]] = [:]
        for sid in known { orders[sid] = try XCTUnwrap(SpatialDockSpaceScope.workspaceWindowOrder(spaceID:sid)) }
        let scope = try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:metadata,
            knownTopology:topology,includeFullscreen:true))
        for (name,pid) in apps.sorted(by:{$0.key<$1.key}) {
            let ids = Set(metadata.rawOwners.compactMap { $0.value == pid ? $0.key : nil })
            let forward = Set(orders.compactMap { sid,order in order.contains(where:ids.contains) ? sid : nil })
            let reverse = try XCTUnwrap(SpatialDockSpaceScope.spaces(for:Array(ids)))
            let shown = Set(ordinary.filter { scope.apps[$0.display]?.contains(pid) == true }.map(\.display))
            let unlisted = Set(ordinary.filter { scope.unlistedApps[$0.display]?.contains(pid) == true }.map(\.display))
            if !forward.isEmpty {
                XCTAssertTrue(unlisted.isEmpty,"Known document or surface must not enter app-only fallback")
            } else if reverse.isEmpty {
                XCTAssertEqual(shown,Set(ordinary.map(\.display)))
                XCTAssertEqual(unlisted,shown)
            } else if reverse.count == 1, let sid = reverse.first,
                      !topology.flatMap(\.fullscreenIDs).contains(sid) {
                let owners = topology.filter { $0.ordinaryIDs.contains(sid) }
                let expected = Set(owners.count == 1 ? owners.filter{$0.isOrdinary && $0.currentID==sid}.map(\.display) : [])
                XCTAssertEqual(unlisted,expected)
            }
            print("UNLISTED_READ_ONLY \(name) forwardSpaces=\(forward.count) reverseSpaces=\(reverse.count) ordinaryTiles=\(shown.count) appOnlyTiles=\(unlisted.count)")
        }
        XCTAssertEqual(SpatialDockSpaceScope.topology(displays:displays),topology)
    }

    func testWindowOwnershipProjectionInvariantAcrossUnrelatedProcesses(){
        let screens=[one,two,SpatialDockDisplay(id:3,bounds:CGRect(x:-1280,y:0,width:1280,height:900))]
        let desktops=screens.map{SpatialDockDesktopScope(display:$0.id,currentID:UInt64($0.id)+20,currentType:0,ordinaryCount:3)}
        var seed:UInt64=12345
        func next(_ n:UInt64)->UInt64 {seed=seed &* 6364136223846793005 &+ 1;return (seed>>32)%n}
        for _ in 0..<100 {
            var records:[CGWindowID:SpatialDockWindow]=[:],orders:[CGDirectDisplayID:[CGWindowID]]=[:]
            for index in 1...40 {
                let id=CGWindowID(index),pid=pid_t(next(9)+100)
                let frame=screens[Int(next(3))].bounds
                records[id] = .init(id:id,pid:pid,bounds:CGRect(x:frame.minX+CGFloat(next(300)),y:100,width:500,height:400))
                for display in screens where next(2)==1 {orders[display.id,default:[]].append(id)}
                if next(7)==0 {orders[1,default:[]].append(id);orders[1,default:[]].append(id)}
            }
            let pids=Set(records.values.map(\.pid))
            let scope=SpatialDockSpaceScope.project(desktops:desktops,displays:screens,pids:pids,records:records,workspaceOrders:orders)
            let assigned=scope.windowOrderByDisplay?.values.flatMap{$0} ?? []
            XCTAssertEqual(assigned.count,Set(assigned).count)
            for (id,display) in scope.windowOwners ?? [:] {XCTAssertTrue(orders[display]?.contains(id)==true)}
            let visible=assigned.compactMap {id->SpatialDockWindow? in
                guard var w=records[id],let display=scope.windowOwners?[id] else{return nil}
                w.scopeDisplay=display;w.scopeSpaceID=scope.activeIDs[display];return w
            }
            let groups=SpatialDockPolicy.groups(windows:visible,displays:screens,previousOwners:[:],previousOrder:[:],
                supplementalApps:scope.apps,activeSpaceIDs:scope.activeIDs).groups
            for display in screens {
                XCTAssertEqual(Set(groups[display.id]?.map(\.pid) ?? []),Set(scope.apps[display.id] ?? []))
                XCTAssertTrue((groups[display.id] ?? []).flatMap(\.windows).allSatisfy{scope.windowOwners?[$0.id]==display.id})
            }
        }
    }

    func testSpaceTransitionRejectsDifferentSpaceIDsAndSupplementalMembership(){
        var tx=SpatialDockSpaceTransition(startedAt:0)
        let a=SpatialDockSnapshot(windows:[],blockedDisplays:[],supplementalApps:[1:[1,2]],activeSpaceIDs:[1:10])
        let b=SpatialDockSnapshot(windows:[],blockedDisplays:[],supplementalApps:[1:[2,3]],activeSpaceIDs:[1:11])
        XCTAssertFalse(tx.accepts(a,displays:[one],now:0.15))
        XCTAssertFalse(tx.accepts(b,displays:[one],now:0.35))
        XCTAssertTrue(tx.accepts(b,displays:[one],now:0.51))
    }

    func testWorkspaceWindowsExcludeSharedAuxiliarySurfaces() {
        // A real Stage Manager proxy on desktop A, plus two Electron
        // helper surfaces reverse-reported on both A and B.
        let eligible:[pid_t:[CGWindowID]]=[42:[5054,5057,5058],43:[6100],44:[7100]]
        XCTAssertEqual(SpatialDockSpaceScope.appsForWindows(eligible,ids:[5054,6100]),[42,43])
        XCTAssertEqual(SpatialDockSpaceScope.appsForWindows(eligible,ids:[7100]),[44])
    }

    func testFastTransitionOnlyForVerifiedNewSpace() {
        let fresh=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:[1:11],authoritativeSpace:true)
        XCTAssertTrue(SpatialDockSpaceTransition.acceptsAuthoritative(fresh,previous:[1:10]))
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(fresh,previous:[1:11]))
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(fresh,previous:nil))
        let fallback=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:[1:11])
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(fallback,previous:[1:10]))
    }

    func testSpaceIdentityWatchRequiresCompleteTopologyAndLatestDestination() {
        let a: [CGDirectDisplayID: UInt64] = [1: 10, 2: 20]
        let b: [CGDirectDisplayID: UInt64] = [1: 11, 2: 20]
        let c: [CGDirectDisplayID: UInt64] = [1: 12, 2: 20]
        XCTAssertFalse(SpatialDockSpaceTransition.identityChanged(nil, previous: a))
        XCTAssertFalse(SpatialDockSpaceTransition.identityChanged([1: 11], previous: a))
        XCTAssertFalse(SpatialDockSpaceTransition.identityChanged([1: 0, 2: 20], previous: a))
        XCTAssertFalse(SpatialDockSpaceTransition.identityChanged(a, previous: a))
        XCTAssertTrue(SpatialDockSpaceTransition.identityChanged(b, previous: a))
        XCTAssertTrue(SpatialDockSpaceTransition.identityChanged(c, previous: b))
        let stale = SpatialDockSnapshot(windows: [], blockedDisplays: [], activeSpaceIDs: b, authoritativeSpace: true)
        let newest = SpatialDockSnapshot(windows: [], blockedDisplays: [], activeSpaceIDs: c, authoritativeSpace: true)
        XCTAssertTrue(SpatialDockSpaceTransition.acceptsAuthoritative(stale, previous: a))
        XCTAssertFalse(SpatialDockSpaceTransition.matchesObservedDestination(stale, destination: c), "A→B→C cannot republish B after C is observed")
        XCTAssertTrue(SpatialDockSpaceTransition.matchesObservedDestination(newest, destination: c))
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(newest, previous: c))
        XCTAssertTrue(SpatialDockSpaceTransition.acceptsAuthoritative(newest, previous: c, allowMatching: true), "Only an independently observed return to the current ID may skip conservative settle")
        let publicEvent = SpatialDockSpaceTransition(startedAt: 0, trigger: .workspace)
        XCTAssertFalse(publicEvent.allowsMatchingAuthoritative, "A late public event may be another gesture; matching IDs still need settle")
        let unverified = SpatialDockSnapshot(windows: [], blockedDisplays: [], activeSpaceIDs: c)
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(unverified, previous: c, allowMatching: true))
    }

    func testTransitionRecoveryDoesNotWaitForOrdinaryPollAndRetiresStaleOnce() {
        var transition = SpatialDockSpaceTransition(startedAt: 0)
        XCTAssertFalse(transition.retireStalePresentationIfNeeded(now: 1.19))
        XCTAssertTrue(transition.retireStalePresentationIfNeeded(now: 1.20))
        XCTAssertFalse(transition.retireStalePresentationIfNeeded(now: 1.40))
        XCTAssertEqual(SpatialDockSpaceTransition.retryDelay(elapsed: 1.21), 0.20)
        XCTAssertEqual(SpatialDockSpaceTransition.retryDelay(elapsed: 4.01), 0.40)
        XCTAssertEqual(SpatialDockSpaceTransition.retryDelay(elapsed: 10.01), 0.60)
        XCTAssertLessThan(SpatialDockSpaceTransition.retryDelay(elapsed: 30), 2.0)
        let recovered = SpatialDockSnapshot(windows: [], blockedDisplays: [], activeSpaceIDs: [1: 12], authoritativeSpace: true)
        XCTAssertTrue(SpatialDockSpaceTransition.acceptsAuthoritative(recovered, previous: [1: 11]))
    }

    func testMenuBarInsetChangeKeepsPhysicalDisplayGeometry() {
        let bounds = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let ordinary = SpatialDockDisplay(id: 1, bounds: bounds, fullscreenTopInset: 33)
        let fullscreen = SpatialDockDisplay(id: 1, bounds: bounds, fullscreenTopInset: 0)
        let external = SpatialDockDisplay(id: 2, bounds: CGRect(x: 1728, y: 0, width: 2560, height: 1440))
        XCTAssertNotEqual(ordinary, fullscreen, "Inset remains available to membership classification")
        XCTAssertTrue(SpatialDockDisplay.samePhysicalGeometry([ordinary, external], [external, fullscreen]))
        XCTAssertFalse(SpatialDockDisplay.samePhysicalGeometry([ordinary, external], [ordinary]))
        let resized = SpatialDockDisplay(id: 1, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertFalse(SpatialDockDisplay.samePhysicalGeometry([ordinary, external], [resized, external]))
    }

    func testTransitionFirstWaveDefersOnlyUnverifiedParkedWindows() throws {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
        let local = SpatialDockWindow(id: 1, pid: 42, bounds: rect, minimized: true, scopeDisplay: 1, scopeSpaceID: 10)
        let remote = SpatialDockWindow(id: 2, pid: 43, bounds: rect, minimized: true, scopeDisplay: 1, scopeSpaceID: 11)
        let unscoped = SpatialDockWindow(id: 3, pid: 44, bounds: rect, minimized: true)
        let verifiedSameApp = SpatialDockWindow(id: 4, pid: 42, bounds: rect)
        let verifiedOtherApp = SpatialDockWindow(id: 5, pid: 45, bounds: rect)
        let active: [CGDirectDisplayID: UInt64] = [1: 10, 2: 20]
        XCTAssertEqual(SpatialDockWindowIndex.deferredTransitionWindows(parked: [local, remote, unscoped], activeIDs: active), [local, unscoped])
        XCTAssertEqual(SpatialDockWindowIndex.deferredTransitionWindows(parked: [remote], activeIDs: [2: 20]), [remote])
        let desk = SpatialDockDesktopScope(display: 1, currentID: 10, currentType: 0, ordinaryCount: 2,
                                            ordinaryIDs: [10, 11], allSpaceIDs: [10, 11])
        let records = Dictionary(uniqueKeysWithValues: [local, remote, unscoped, verifiedSameApp, verifiedOtherApp].map { ($0.id, $0) })
        // Parked records may still be onscreen as proxies; do not show
        // them as actionable visible windows. Verified same-app windows survive.
        let meta = SpatialDockSpaceScope.WindowMetadata(visible: records, records: records)
        let scope = SpatialDockSpaceScope.project(desktops: [desk], displays: [one], pids: [42, 43, 44, 45],
            records: records, workspaceOrders: [1: [1, 3, 4, 5]])
        let first = try XCTUnwrap(SpatialDockWindowIndex.transitionProjection(scope: scope, metadata: meta,
            displays: [one], parked: [local, remote, unscoped]))
        XCTAssertTrue(first.authoritativeSpace)
        XCTAssertEqual(first.windows.map(\.id), [4, 5])
        XCTAssertEqual(first.supplementalApps[1], [42, 45])
        XCTAssertEqual(first.deferredWindowVerificationCount, 2)
        XCTAssertEqual(first.activeSpaceIDs, [1: 10])
        XCTAssertEqual(SpatialDockSpaceTransition.retryDelay(elapsed: 0.02), 0.045)
        XCTAssertEqual(SpatialDockSpaceTransition.retryDelay(elapsed: 0.5), 0.12)
        XCTAssertEqual(SpatialDockSpaceTransition.minimumSettle, 0.28, "Fallback must remain conservative")
    }

    func testAuthoritativeTransitionOnlyReconcilesImmediatelyIfWorkRemains() {
        let exact = SpatialDockSnapshot(windows: [], blockedDisplays: [], authoritativeSpace: true)
        XCTAssertFalse(SpatialDockWindowIndex.needsImmediateReconciliation(exact, rescanQueued: false))
        XCTAssertTrue(SpatialDockWindowIndex.needsImmediateReconciliation(exact, rescanQueued: true))
        var deferred = exact
        deferred.deferredWindowVerificationCount = 1
        XCTAssertTrue(SpatialDockWindowIndex.needsImmediateReconciliation(deferred, rescanQueued: false))
        var unknown = exact
        unknown.authoritativeSpace = false
        XCTAssertTrue(SpatialDockWindowIndex.needsImmediateReconciliation(unknown, rescanQueued: false))
        XCTAssertTrue(SpatialDockWindowIndex.needsImmediateReconciliation(nil, rescanQueued: false))
    }

    func testProbeTimingSeparatesQueueExecutionAndMainActorDelivery() {
        let timing = SpatialDockProbeTiming(generation: 42, submitted: 10, workerStarted: 10.2,
            topology: 0.005, metadata: 0.02, membership: 0.02, workerFinished: 10.25, delivered: 10.65)
        XCTAssertEqual(Double(timing.queueMs), 200, accuracy: 1)
        XCTAssertEqual(Double(timing.workerMs), 50, accuracy: 1)
        XCTAssertEqual(Double(timing.deliveryMs), 400, accuracy: 1)
        XCTAssertTrue(timing.stages.contains("epoch=42"))
        XCTAssertTrue(timing.stages.contains("topologyMs=5"))
    }

    #if DEBUG
    @MainActor
    func testLiveTransitionReadBypassesOccupiedInteractionQueue() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SCOPE_LIVE"] == "1" else {
            throw XCTSkip("Opt-in read-only native scope timing")
        }
        _ = NSApplication.shared
        let displays = NSScreen.screens.compactMap { screen -> SpatialDockDisplay? in
            SpatialDockController.displayGeometry(screen)
        }
        guard let topology = SpatialDockSpaceScope.topology(displays: displays), !topology.isEmpty else {
            throw XCTSkip("No authoritative native topology")
        }
        let pids = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }.map(\.processIdentifier))
        let index = SpatialDockWindowIndex()
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        index.holdInteractionQueueForTesting(release, started: started)
        defer { release.signal() }
        XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
        let base = ProcessInfo.processInfo.systemUptime
        var fast: SpatialDockSnapshot?, fastFinished = false, serial: SpatialDockSnapshot?, serialFinished = false
        var fastMs = 0.0, serialMs = 0.0, identityMs = 0.0
        var fastTiming: SpatialDockProbeTiming?, serialTiming: SpatialDockProbeTiming?
        var identity: [CGDirectDisplayID: UInt64]?, identityFinished = false
        index.snapshot(regularPIDs: pids, displays: displays, diagnostic: { serialTiming = $0 }) { value in
            serial = value; serialFinished = true; serialMs = (ProcessInfo.processInfo.systemUptime - base) * 1000
        }
        index.transitionSnapshot(regularPIDs: pids, displays: displays, diagnostic: { fastTiming = $0 }) { value in
            fast = value; fastFinished = true; fastMs = (ProcessInfo.processInfo.systemUptime - base) * 1000
        }
        index.activeSpaceIdentity(displays: displays) { value, observedAt in
            identity = value; identityFinished = true; identityMs = (observedAt - base) * 1000
        }
        let deadline = Date().addingTimeInterval(1)
        while (!fastFinished || !identityFinished) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(fastFinished)
        XCTAssertTrue(identityFinished)
        XCTAssertNotNil(identity)
        XCTAssertFalse(serialFinished, "Fast read may not wait behind AX")
        let value = try XCTUnwrap(fast)
        XCTAssertTrue(value.authoritativeSpace)
        // Simulate an expensive foreign AX operation while the exact snapshot
        // is already available. No real AX actions or Space changes are made.
        let until = Date().addingTimeInterval(0.30)
        RunLoop.main.run(until: until)
        XCTAssertFalse(serialFinished)
        release.signal()
        let end = Date().addingTimeInterval(1)
        while !serialFinished && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        let normal = try XCTUnwrap(serial)
        XCTAssertTrue(normal.authoritativeSpace)
        if normal.activeSpaceIDs == value.activeSpaceIDs {
            XCTAssertEqual(normal.supplementalApps, value.supplementalApps)
            XCTAssertEqual(normal.blockedDisplays, value.blockedDisplays)
        }
        XCTAssertLessThan(fastMs, serialMs)
        XCTAssertLessThan(identityMs, serialMs)
        let fastStages = try XCTUnwrap(fastTiming)
        let serialStages = try XCTUnwrap(serialTiming)
        XCTAssertFalse(fastStages.stale)
        XCTAssertGreaterThan(serialStages.queueMs, 250)
        XCTAssertLessThan(fastStages.queueMs, serialStages.queueMs)
        XCTAssertNotNil(fastStages.topology)
        XCTAssertNotNil(fastStages.metadata)
        XCTAssertNotNil(fastStages.membership)
        print("SPATIAL_TRANSITION_STAGES fast \(fastStages.stages) serial \(serialStages.stages)")
        print(String(format: "SPATIAL_TRANSITION_QUEUE identity %.1fms fast %.1fms serial_occupied %.1fms saved %.1fms", identityMs, fastMs, serialMs, serialMs-fastMs))
    }
    #endif

    /// Independent native calls, on a background worker like the production
    /// transition reader. Reports only counts and timing; no titles, Space IDs,
    /// moves, AX actions or real user input.
    @MainActor
    func testReadOnlyTransitionStageLatency() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPACE_STAGE_PERF"] == "1" else {
            throw XCTSkip("Opt-in read-only Space stage latency")
        }
        _=NSApplication.shared
        let displays=NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        let pids=Set(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && !$0.isTerminated}.map(\.processIdentifier))
        let samples=await Task.detached(priority:.userInitiated) { () -> [String:[Double]] in
            var data:[String:[Double]]=[:]
            func add(_ name:String,_ value:Double){data[name,default:[]].append(value)}
            for step in 0..<20 {
                autoreleasepool {
                    let t0=ProcessInfo.processInfo.systemUptime
                    guard let topology=SpatialDockSpaceScope.topology(displays:displays) else {add("unavailable",1);return}
                    let t1=ProcessInfo.processInfo.systemUptime
                    guard let metadata=SpatialDockSpaceScope.windowMetadata(regularPIDs:pids,measureTiming:true) else {add("unavailable",1);return}
                    let t2=ProcessInfo.processInfo.systemUptime
                    let membership=SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:metadata,knownTopology:topology,includeFullscreen:true)
                    let t3=ProcessInfo.processInfo.systemUptime
                    add("topology",(t1-t0)*1000);add("quartz-metadata",(t2-t1)*1000)
                    if let detail=metadata.timing {
                        add("quartz-fetch",detail.fetch*1000)
                        add("quartz-bridge",detail.bridge*1000)
                        add("quartz-project",detail.projection*1000)
                    }
                    if membership != nil {
                        add("verified-membership",(t3-t2)*1000);add("worker-total",(t3-t0)*1000)
                    } else {add("invalidated",1)}
                    // Separate observational pass; don't count as part of full membership above.
                    if step%4==0 {
                        let active=Set(topology.filter(\.isOrdinary).map(\.currentID))
                        let all=Set(topology.flatMap(\.ordinaryIDs)+topology.flatMap(\.fullscreenIDs))
                        add("ordinary-count",Double(Set(topology.flatMap(\.ordinaryIDs)).count))
                        add("fullscreen-count",Double(Set(topology.flatMap(\.fullscreenIDs)).count))
                        let a=ProcessInfo.processInfo.systemUptime
                        for id in active { _=SpatialDockSpaceScope.workspaceWindowOrder(spaceID:id) }
                        let b=ProcessInfo.processInfo.systemUptime
                        for id in all.subtracting(active) { _=SpatialDockSpaceScope.workspaceWindowOrder(spaceID:id) }
                        let c=ProcessInfo.processInfo.systemUptime
                        add("active-forward-orders",(b-a)*1000);add("other-forward-orders",(c-b)*1000)
                    }
                }
                try? await Task.sleep(nanoseconds:160_000_000)
            }
            return data
        }.value
        func p(_ x:[Double],_ q:Double)->Double {let v=x.sorted();return v.isEmpty ? 0:v[max(0,Int(ceil(Double(v.count)*q))-1)]}
        for key in samples.keys.sorted() {
            let v=samples[key] ?? []
            print(String(format:"SPACE_STAGE_READ_ONLY %@ n=%d P50=%.2f P95=%.2f max=%.2f",key,v.count,p(v,0.5),p(v,0.95),v.max() ?? 0))
        }
        XCTAssertGreaterThan(samples["worker-total"]?.count ?? 0,0,"At least one independently verified snapshot required")
    }

    @MainActor
    func testLiveScopeUsesWindowServerMembershipNotOnlyOnScreen() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SCOPE_LIVE"]=="1" else{throw XCTSkip("Opt-in read-only actual topology")}
        let displays=NSScreen.screens.compactMap{screen->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil};return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let pids=Set(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && !$0.isTerminated}.map(\.processIdentifier))
        let topology=try XCTUnwrap(SpatialDockSpaceScope.topology(displays:displays))
        let start=ProcessInfo.processInfo.systemUptime
        let snapshot=try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:pids))
        let duration=(ProcessInfo.processInfo.systemUptime-start)*1000
        let windows=try XCTUnwrap(SpatialDockSpaceScope.windowIDs(regularPIDs:pids))
        let onscreen=try XCTUnwrap(SpatialDockWindowIndex.currentWindows(regularPIDs:pids))
        for desktop in topology {
            for sid in desktop.ordinaryIDs {
                if let list=SpatialDockSpaceScope.workspaceWindows(spaceID:sid) {
                    let members=SpatialDockSpaceScope.appsForWindows(windows,ids:list)
                    if sid==desktop.currentID,desktop.ordinaryCount>1,displays.count==1 {
                        XCTAssertEqual(snapshot.apps[desktop.display],members)
                    }
                    print("SPATIAL_SCOPE_ORDINARY ordinaryCount=\(desktop.ordinaryCount) members=\(members.count) current=\(sid==desktop.currentID)")
                }
            }
        }
        if let owners=snapshot.windowOwners,let orders=snapshot.windowOrderByDisplay {
            XCTAssertEqual(orders.values.flatMap{$0}.count,owners.count)
            for display in displays {
                let ids=orders[display.id] ?? []
                XCTAssertTrue(ids.allSatisfy{owners[$0]==display.id})
            }
        }
        var durations:[Double]=[],reverseDurations:[Double]=[],directMetadata:[Double]=[],reverseMetadata:[Double]=[]
        for _ in 0..<20 {
            let t=ProcessInfo.processInfo.systemUptime
            let metadata=SpatialDockSpaceScope.windowMetadata(regularPIDs:pids)
            _=SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:metadata)
            durations.append((ProcessInfo.processInfo.systemUptime-t)*1000)
            let oldStart=ProcessInfo.processInfo.systemUptime
            _=SpatialDockWindowIndex.currentWindows(regularPIDs:pids)
            _=SpatialDockSpaceScope.topology(displays:displays)
            if let ids=SpatialDockSpaceScope.windowIDs(regularPIDs:pids) {
                for windows in ids.values { _=SpatialDockSpaceScope.spaces(for:windows) }
            }
            _=SpatialDockSpaceScope.topology(displays:displays)
            reverseDurations.append((ProcessInfo.processInfo.systemUptime-oldStart)*1000)
            let forwardStart=ProcessInfo.processInfo.systemUptime
            for d in topology where d.isOrdinary {_=SpatialDockSpaceScope.workspaceWindows(spaceID:d.currentID)}
            directMetadata.append((ProcessInfo.processInfo.systemUptime-forwardStart)*1000)
            let reverseStart=ProcessInfo.processInfo.systemUptime
            for ids in windows.values {_=SpatialDockSpaceScope.spaces(for:ids)}
            reverseMetadata.append((ProcessInfo.processInfo.systemUptime-reverseStart)*1000)
            Thread.sleep(forTimeInterval:0.02)
        }
        durations.sort();reverseDurations.sort();directMetadata.sort();reverseMetadata.sort()
        print("SPATIAL_SCOPE_IPC direct_median_ms=\(directMetadata[10]) reverse_median_ms=\(reverseMetadata[10])")
        print("SPATIAL_SCOPE_TIMING new_p50_ms=\(durations[10]) new_p95_ms=\(durations[18]) old_p50_ms=\(reverseDurations[10]) old_p95_ms=\(reverseDurations[18])")
        print("SPATIAL_SCOPE_LIVE screens=\(displays.count) running=\(pids.count) onscreenApps=\(Set(onscreen.map(\.pid)).count) currentMembers=\(snapshot.apps.values.flatMap{$0}.count) blocked=\(snapshot.blocked.count) milliseconds=\(duration)")
        XCTAssertEqual(snapshot.desktops.count,displays.count)
        let worker=SpatialDockWindowIndex(), completed=expectation(description:"background scope snapshot")
        worker.snapshot(regularPIDs:pids,displays:displays){ result in
            XCTAssertNotNil(result)
            XCTAssertFalse(result?.activeSpaceIDs.isEmpty ?? true)
            print("SPATIAL_SCOPE_BACKGROUND ok")
            completed.fulfill()
        }
        wait(for:[completed],timeout:4)
        worker.invalidate()
    }

    @MainActor
    func testLocalWindowActivationNeverUsesBackgroundAX() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SCOPE_LIVE"]=="1" else{throw XCTSkip("Opt-in local owned AppKit window")}
        _=NSApplication.shared
        let native=NSWindow(contentRect:CGRect(x:260,y:360,width:360,height:240),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        native.isReleasedWhenClosed=false;native.title="Finder X self-window fixture"
        native.orderFrontRegardless()
        defer{native.orderOut(nil);native.close()}
        let id = try XCTUnwrap(SpatialDockPolicy.windowID(for: native.windowNumber)), pid = getpid()
        let window=SpatialDockWindow(id:id,pid:pid,bounds:CGRect(x:260,y:360,width:360,height:240))
        let identity=try XCTUnwrap(SpatialDockProcessIdentity.read(NSRunningApplication.current))
        let index=SpatialDockWindowIndex(),token=index.beginInteraction()
        let list=expectation(description:"self choices")
        index.choices(group:SpatialDockAppGroup(pid:pid,windows:[window]),display:1,displays:[one],expectedLaunch:identity,token:token){ rows in
            XCTAssertTrue(Thread.isMainThread);XCTAssertEqual(rows.first?.title,native.title);list.fulfill()
        }
        wait(for:[list],timeout:3)
        let focus=expectation(description:"self native main thread")
        index.perform(window:window,display:1,displays:[one],toggleFocused:false,expectedLaunch:identity,token:token){result in
            XCTAssertTrue(Thread.isMainThread);XCTAssertTrue(result);focus.fulfill()
        }
        wait(for:[focus],timeout:3)
        XCTAssertTrue(native.isVisible)
        index.invalidate()
        print("SPATIAL_SELF_LOCAL_MAINTHREAD true")
    }

    @MainActor
    func testLiveOwnedExternalGroupMinimizeAndRestore() throws {
        guard let raw=ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_GROUP_FIXTURE_PID"],let pid=pid_t(raw),
              let app=NSRunningApplication(processIdentifier:pid),
              app.bundleIdentifier?.hasPrefix("local.finderx.dockfixture.")==true,AXIsProcessTrusted() else{throw XCTSkip("Opt-in disposable external window fixture")}
        let displays=NSScreen.screens.compactMap{screen->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil};return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let identity=try XCTUnwrap(SpatialDockProcessIdentity.read(app))
        let windows=try XCTUnwrap(SpatialDockWindowIndex.currentWindows(regularPIDs:[pid]))
        guard app.isActive,windows.count==2,let first=windows.first,
              let display=SpatialDockPolicy.owner(of:first.bounds,displays:displays) else{throw XCTSkip("Fixture must be foreground with two real windows")}
        let group=SpatialDockAppGroup(pid:pid,windows:windows)
        let handles=try XCTUnwrap(DockWindowActionExecutor.windows(of:DockWindowActionExecutor.makeAXApp(pid)))
        XCTAssertEqual(handles.count,2)
        // Preflight the platform itself. Some Stage Manager configurations
        // accept either native AX setter/button without actually minimizing.
        let firstHandle=try XCTUnwrap(handles.first)
        guard AXUIElementSetAttributeValue(firstHandle,kAXMinimizedAttribute as CFString,kCFBooleanTrue) == .success else {throw XCTSkip("OS rejects native minimize on disposable fixture")}
        let preflight=Date().addingTimeInterval(0.7)
        while DockWindowActionExecutor.minimizedState(firstHandle) != .minimized,Date()<preflight {
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        guard DockWindowActionExecutor.minimizedState(firstHandle) == .minimized else {
            throw XCTSkip("OS AX returns success but does not minimize the disposable Stage Manager window (independently reproduced)")
        }
        _=AXUIElementSetAttributeValue(firstHandle,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
        _=app.activate(options:[])
        RunLoop.main.run(until:Date().addingTimeInterval(0.6))
        let index=SpatialDockWindowIndex()
        defer{index.invalidate()}
        let done=expectation(description:"native group minimize")
        index.performEnhancedGroup(group,display:display,displays:displays,behavior:.minimizeWindows,fallbackToHide:false,
            expected:identity,token:index.beginInteraction()){result in
            XCTAssertEqual(result,true);done.fulfill()
        }
        wait(for:[done],timeout:4)
        let limit=Date().addingTimeInterval(1.5)
        while handles.filter({DockWindowActionExecutor.minimizedState($0) == .minimized}).count<2,Date()<limit {
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        print("SPATIAL_GROUP_ACTUAL states=\(handles.map{DockWindowActionExecutor.minimizedState($0)}) visible=\(SpatialDockWindowIndex.currentWindows(regularPIDs:[pid])?.count ?? -1)")
        XCTAssertEqual(handles.filter{DockWindowActionExecutor.minimizedState($0) == .minimized}.count,2)
        let snapshotDone=expectation(description:"confirmed ledger")
        var parked:[SpatialDockWindow]=[]
        index.snapshot(regularPIDs:[pid],displays:displays){snapshot in
            parked=snapshot?.windows.filter(\.minimized) ?? [];snapshotDone.fulfill()
        }
        wait(for:[snapshotDone],timeout:4)
        XCTAssertEqual(parked.count,2)
        let restore=expectation(description:"native group restore")
        index.performEnhancedGroup(SpatialDockAppGroup(pid:pid,windows:parked),display:display,displays:displays,behavior:.minimizeWindows,
            fallbackToHide:false,expected:identity,token:index.beginInteraction()){result in
            XCTAssertEqual(result,true);restore.fulfill()
        }
        wait(for:[restore],timeout:4)
        XCTAssertEqual(handles.filter{DockWindowActionExecutor.minimizedState($0) == .visible}.count,2)
        print("SPATIAL_GROUP_QA restored=\(handles.filter{DockWindowActionExecutor.minimizedState($0) == .visible}.count)")
    }

    @MainActor
    func testLiveHiddenFixtureAppCanBeActivatedFromScope() throws {
        guard let raw=ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_HIDDEN_FIXTURE_PID"],let pid=pid_t(raw),
              let app=NSRunningApplication(processIdentifier:pid),
              app.bundleIdentifier?.hasPrefix("local.finderx.dockfixture.")==true else{throw XCTSkip("Opt-in owned fixture only")}
        guard AXIsProcessTrusted() else{throw XCTSkip("Accessibility unavailable")}
        let displays=NSScreen.screens.compactMap {screen->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil};return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let identity=try XCTUnwrap(SpatialDockProcessIdentity.read(app))
        let before=try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:[pid]))
        guard let display=before.apps.first(where:{$0.value.contains(pid)})?.key else {
            throw XCTSkip("Fixture is not in an active ordinary desktop (e.g. fullscreen)")
        }
        if !app.hide() {
            let ax=AXUIElementCreateApplication(pid)
            _=AXUIElementSetAttributeValue(ax,kAXHiddenAttribute as CFString,kCFBooleanTrue)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.4))
        guard app.isHidden else {throw XCTSkip("Fixture could not be hidden in this session")}
        let scope=try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:[pid]))
        XCTAssertTrue(scope.apps[display]?.contains(pid)==true)
        let old=SpatialDockWindowIndex.currentWindows(regularPIDs:[pid]) ?? []
        XCTAssertTrue(old.isEmpty)
        let index=SpatialDockWindowIndex(),token=index.beginInteraction()
        let activated=expectation(description:"hidden app activation")
        index.activateScopedApp(pid:pid,display:display,displays:displays,expectedIdentity:identity,token:token){success in
            XCTAssertTrue(success);activated.fulfill()
        }
        wait(for:[activated],timeout:4)
        let deadline=Date().addingTimeInterval(2)
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != pid && Date()<deadline{
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,pid)
        XCTAssertFalse(app.isHidden)
        index.invalidate()
        print("SPATIAL_SCOPE_HIDDEN_ACTIVATED true")
    }

    @MainActor
    func testLiveHoverNameAnchoredAboveIconAndDismisses() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SCOPE_LIVE"]=="1" else{throw XCTSkip("Opt-in native hover bubble fixture")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer{panel.close()}
        let pin=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:"/Applications/Fixture.app"),kind:.application,title:"演示应用"))
        let rail=SpatialDockRailPolicy.compose(pins:[pin],groups:[],applications:[])
        panel.renderRail(rail,media:nil,on:screen,icon:{_ in NSImage(systemSymbolName:"app",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)})
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        let frame=try XCTUnwrap(panel.bar.membershipFrames[pin.id])
        let p=panel.bar.convert(CGPoint(x:frame.midX,y:frame.midY),to:nil)
        let e=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        panel.bar.mouseMoved(with:e)
        RunLoop.main.run(until:Date().addingTimeInterval(0.34))
        XCTAssertEqual(panel.bar.visibleHoverTitle,"演示应用")
        let nameFrame=try XCTUnwrap(panel.bar.visibleHoverFrame)
        let iconFrame=try XCTUnwrap(panel.bar.membershipFrames[pin.id])
        let screenIcon=panel.panel.convertToScreen(panel.bar.convert(iconFrame,to:nil))
        XCTAssertGreaterThan(nameFrame.minY,screenIcon.maxY-1)
        XCTAssertEqual(nameFrame.midX,screenIcon.midX,accuracy:12)
        panel.setScopeInteractionEnabled(false)
        XCTAssertNil(panel.bar.visibleHoverTitle)
        print("SPATIAL_HOVER_NAME positioned=true released=true")
    }
}

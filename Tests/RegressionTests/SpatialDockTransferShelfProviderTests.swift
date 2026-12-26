import Foundation
import XCTest
@testable import FinderX

final class SpatialDockTransferShelfProviderTests: XCTestCase {
    @MainActor
    func testActivityComesFromExistingNotificationsAndStopsCleanly() {
        let center = NotificationCenter()
        var transfer: TransferActivityState?
        var shelfCount = 0
        var emitted: [[SpatialDockActivitySnapshot]] = []
        let provider = SpatialDockTransferShelfProvider(center: center,
            readTransfer: { transfer }, readShelfCount: { shelfCount },
            openTransfer: {}, openShelf: {})
        provider.onChange = { emitted.append($0) }
        provider.start()
        provider.start()
        XCTAssertEqual(emitted, [[]])

        shelfCount = 4
        // A countdown tick or time passage does not drive a new scan/reload.
        center.post(name: .fileShelfCountdownDidTick, object: nil)
        XCTAssertEqual(emitted.count, 1)
        center.post(name: .fileShelfDidChange, object: nil)
        XCTAssertEqual(emitted.last?.map(\.kind), [.shelf])
        XCTAssertEqual(emitted.last?.first?.detail, L("4 项", "4 items"))
        XCTAssertTrue(emitted.last?.first?.active == true)
        center.post(name: .fileShelfDidChange, object: nil)
        XCTAssertEqual(emitted.count, 2)

        transfer = TransferActivityState(activeCount: 2, processed: 1, total: 3,
                                         currentFilePercent: 42, cancelling: false, waitingForConflict: false)
        center.post(name: TransferWindowController.activityDidChange, object: nil)
        XCTAssertEqual(emitted.last?.map(\.kind), [.transfer, .shelf])
        XCTAssertEqual(emitted.last?.first?.progress, 0.42)
        XCTAssertTrue(emitted.last?.first?.detail.contains(L("当前文件 42%", "Current file 42%")) == true)
        XCTAssertTrue(emitted.last?.first?.detail.contains(L("2 个任务", "2 transfers")) == true)
        center.post(name: TransferWindowController.activityDidChange, object: nil)
        XCTAssertEqual(emitted.count, 3)

        transfer = TransferActivityState(activeCount: 1, processed: 1, total: 3,
                                         currentFilePercent: nil, cancelling: false, waitingForConflict: true)
        center.post(name: TransferWindowController.activityDidChange, object: nil)
        XCTAssertEqual(emitted.last?.first?.detail, L("等待处理冲突", "Resolve conflict"))
        XCTAssertTrue(emitted.last?.first?.urgency == true)
        XCTAssertNil(emitted.last?.first?.progress)

        transfer = nil
        center.post(name: TransferWindowController.activityDidChange, object: nil)
        XCTAssertEqual(emitted.last?.map(\.kind), [.shelf])
        provider.stop()
        XCTAssertEqual(emitted.last, [])
        let stopCount = emitted.count
        shelfCount = 2
        center.post(name: .fileShelfDidChange, object: nil)
        XCTAssertEqual(emitted.count, stopCount)
        provider.start()
        XCTAssertEqual(emitted.last?.first?.detail, L("2 项", "2 items"))
        provider.stop()
    }

    @MainActor
    func testShelfCountdownUsesRealDeadlineAndOnlyUpdatesChangedSeconds() {
        let center=NotificationCenter()
        var countdown:FileShelfCountdownState? = .running(522)
        var count=3
        var countReads=0,transferReads=0,countdownReads=0
        var emitted:[[SpatialDockActivitySnapshot]]=[]
        let provider=SpatialDockTransferShelfProvider(center:center,readTransfer:{transferReads += 1;return nil},
            readShelfCount:{countReads += 1;return count},readShelfCountdown:{countdownReads += 1;return countdown},
            openTransfer:{},openShelf:{})
        provider.onChange={emitted.append($0)}
        provider.start(showsShelfCountdown:true)
        XCTAssertEqual(emitted.last?.first?.compactTitle,L("暂存架 · 3","Shelf · 3"))
        XCTAssertEqual(emitted.last?.first?.compactDetail,"08:42")
        XCTAssertTrue(emitted.last?.first?.compactDetailMonospaced==true)
        XCTAssertEqual(countReads,1);XCTAssertEqual(transferReads,1)
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(emitted.count,1)
        countdown = .running(521)
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(emitted.last?.first?.compactDetail,"08:41")
        XCTAssertEqual(countReads,1);XCTAssertEqual(transferReads,1,"No transfer or count read on display ticks")
        countdown = .paused(521)
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(emitted.last?.first?.compactTitle,L("3 项 · 暂停","3 · Paused"))
        XCTAssertEqual(emitted.last?.first?.compactDetail,"08:41")
        let pausedEmissions=emitted.count
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(emitted.count,pausedEmissions)
        countdown = .pinned
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(emitted.last?.first?.compactDetail,L("已固定","Pinned"))
        XCTAssertFalse(emitted.last?.first?.compactDetailMonospaced ?? true)
        countdown = .keeping
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(emitted.last?.first?.compactDetail,L("长期","Keep"))
        provider.start(showsShelfCountdown:false)
        let inactiveReads=countdownReads
        let inactiveEmissions=emitted.count
        countdown = .running(3661)
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(countdownReads,inactiveReads)
        XCTAssertEqual(emitted.count,inactiveEmissions)
        provider.start(showsShelfCountdown:true)
        XCTAssertEqual(emitted.last?.first?.compactDetail,"1:01:01")
        count=0
        center.post(name:.fileShelfDidChange,object:nil)
        XCTAssertEqual(emitted.last,[])
        provider.stop()
        let stopped=emitted.count
        center.post(name:.fileShelfCountdownDidTick,object:nil)
        XCTAssertEqual(emitted.count,stopped)
    }

    func testShelfCountdownFormatsActualDuration() {
        XCTAssertEqual(FileShelfCountdownState.duration(0),"00:00")
        XCTAssertEqual(FileShelfCountdownState.duration(522),"08:42")
        XCTAssertEqual(FileShelfCountdownState.duration(3661),"1:01:01")
    }

    #if DEBUG
    @MainActor
    func testSharedShelfDisplayClockRespectsVisibleDemandAndPause() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"]=="1" else {
            throw XCTSkip("Opt-in disposable shelf service fixture")
        }
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("countdown.txt")
        try Data("fixture".utf8).write(to:file)
        let service=try XCTUnwrap(FileShelfService.beginPerformanceFixture(root:folder))
        defer {FileShelfService.endPerformanceFixture(service)}
        XCTAssertEqual(service.add(urls:[file]),1)
        var ticks=0
        let observer=NotificationCenter.default.addObserver(forName:.fileShelfCountdownDidTick,object:service,queue:.main) { _ in
            MainActor.assumeIsolated { ticks += 1 }
        }
        defer {NotificationCenter.default.removeObserver(observer)}
        let a=service.beginCountdownDisplay(),b=service.beginCountdownDisplay()
        RunLoop.main.run(until:Date().addingTimeInterval(1.35))
        // A single shared display timer, not one per consumer.
        XCTAssertEqual(ticks,1)
        service.endCountdownDisplay(a)
        RunLoop.main.run(until:Date().addingTimeInterval(1.0))
        XCTAssertEqual(ticks,2)
        service.setCountdownPaused(true)
        let paused=service.countdownDisplayState()
        let pauseTicks=ticks
        RunLoop.main.run(until:Date().addingTimeInterval(1.1))
        XCTAssertEqual(ticks,pauseTicks)
        XCTAssertEqual(service.countdownDisplayState(),paused)
        service.setCountdownPaused(false)
        let resumeTicks=ticks
        RunLoop.main.run(until:Date().addingTimeInterval(1.35))
        XCTAssertGreaterThan(ticks,resumeTicks)
        service.endCountdownDisplay(b)
        let stopped=ticks
        RunLoop.main.run(until:Date().addingTimeInterval(1.1))
        XCTAssertEqual(ticks,stopped)
        XCTAssertTrue(FileManager.default.fileExists(atPath:file.path))
        print("SPATIAL_SHELF_SHARED_CLOCK twoConsumersOneTick=true pauseFrozen=true demandStops=true")
    }
    #endif

    @MainActor
    func testUnknownByteProgressAndCancellationDoNotClaimOverallPercent() {
        let center = NotificationCenter()
        var state = TransferActivityState(activeCount: 1, processed: 2, total: 7,
                                          currentFilePercent: nil, cancelling: false, waitingForConflict: false)
        var output: [SpatialDockActivitySnapshot] = []
        let provider = SpatialDockTransferShelfProvider(center: center, readTransfer: { state },
            readShelfCount: { 0 }, openTransfer: {}, openShelf: {})
        provider.onChange = { output = $0 }
        provider.start()
        XCTAssertEqual(output.first?.detail, L("2/7 项", "2/7 items"))
        XCTAssertNil(output.first?.progress)
        state = TransferActivityState(activeCount: 1, processed: 2, total: 7,
                                      currentFilePercent: 90, cancelling: true, waitingForConflict: true)
        center.post(name: TransferWindowController.activityDidChange, object: nil)
        XCTAssertEqual(output.first?.detail, L("正在取消…", "Cancelling…"))
        XCTAssertNil(output.first?.progress)
        XCTAssertFalse(output.first?.urgency ?? true)
        provider.stop()
    }

    @MainActor
    func testClickDelegatesOnlyToExistingSurfaces() {
        var opened: [SpatialDockActivityKind] = []
        let provider = SpatialDockTransferShelfProvider(center: NotificationCenter(),
            readTransfer: { nil }, readShelfCount: { 0 },
            openTransfer: { opened.append(.transfer) }, openShelf: { opened.append(.shelf) })
        provider.open(.transfer)
        provider.open(.shelf)
        provider.open(.calendar)
        provider.open(.music)
        XCTAssertEqual(opened, [.transfer, .shelf])
    }
    @MainActor
    func testAcceptFilesUsesReferenceStagingAndRejectsInvalidOrUnacceptedDrops() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("fixture.txt")
        let bytes = Data("original fixture".utf8)
        try bytes.write(to: file)
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/file"))
        let missing = folder.appendingPathComponent("missing")
        var stagedPaths = Set<String>()
        var batches: [[URL]] = []
        var accept = false
        let provider = SpatialDockTransferShelfProvider(center: NotificationCenter(),
            readTransfer: { nil }, readShelfCount: { stagedPaths.count }, openTransfer: {}, openShelf: {},
            addShelfReferences: { urls in
                batches.append(urls)
                if accept { stagedPaths.formUnion(urls.map(\.path)) }
            }, containsShelfPath: { stagedPaths.contains($0) })
        XCTAssertFalse(provider.acceptFiles([missing, remote]))
        XCTAssertTrue(batches.isEmpty)
        XCTAssertFalse(provider.acceptFiles([file]))
        accept = true
        XCTAssertTrue(provider.acceptFiles([file, file, missing, remote]))
        XCTAssertEqual(batches.last, [file.standardizedFileURL])
        XCTAssertTrue(provider.acceptFiles([file]), "A staged duplicate remains an accepted reference")
        XCTAssertEqual(stagedPaths, [file.standardizedFileURL.path])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

}

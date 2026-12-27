import AppKit
import Darwin
import XCTest
@testable import FinderX

final class StatusResourceRegressionTests: XCTestCase {
    func testProcessIdentityRejectsStaleStartTime() throws {
        let current = try XCTUnwrap(ProcessStartIdentity.read(pid: getpid()))
        XCTAssertTrue(current.matches(pid: getpid()))
        XCTAssertEqual(current.uid, getuid())
        let stale = ProcessStartIdentity(seconds: current.seconds + 1, microseconds: current.microseconds, uid: current.uid)
        XCTAssertFalse(stale.matches(pid: getpid()))
    }

    func testWorldSpriteCacheKeepsRecentlyUsedAndRespectsByteBudget() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let cost = image.bytesPerRow * image.height
        var cache = WorldSpriteLRU<Int>(byteLimit: cost * 2)
        cache.insert(image, for: 1)
        cache.insert(image, for: 2)
        XCTAssertNotNil(cache.image(for: 1)) // promote oldest
        cache.insert(image, for: 3)
        XCTAssertNil(cache.image(for: 2))
        XCTAssertNotNil(cache.image(for: 1))
        XCTAssertNotNil(cache.image(for: 3))
        XCTAssertEqual(cache.bytes, cost * 2)
        cache.removeAll(keepingCapacity: false)
        XCTAssertEqual(cache.bytes, 0)
        XCTAssertEqual(cache.count, 0)
    }

    func testOrganizerReturnsUndoableSuccessfulMovesOnPartialFailure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FXOrganizer-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let imageFolder = root.appendingPathComponent(DesktopOrganizer.Category.images.folderName)
        let protectedFolder = root.appendingPathComponent("protected", isDirectory: true)
        try FileManager.default.createDirectory(at: protectedFolder, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: imageFolder, withDestinationURL: protectedFolder)
        let document = root.appendingPathComponent("first.txt")
        let image = root.appendingPathComponent("second.png")
        try Data("fixture only".utf8).write(to: document)
        try Data([1, 2, 3]).write(to: image)
        let originalIdentity = try FileIdentity(document)
        let result = try DesktopOrganizer.executePlan(in: root)
        XCTAssertEqual(result.changes.count, 1)
        XCTAssertEqual(result.failedCount, 1)
        let change = try XCTUnwrap(result.changes.first)
        // macOS temporaryDirectory uses /var while the descriptor-based organizer
        // returns /private/var. The source is already moved; compare its actual parent
        // inode and basename rather than attempting to resolve a nonexistent leaf.
        XCTAssertEqual(change.original.lastPathComponent, document.lastPathComponent)
        XCTAssertEqual(try FileIdentity(change.original.deletingLastPathComponent()),
                       try FileIdentity(document.deletingLastPathComponent()))
        XCTAssertEqual(change.identity, originalIdentity)
        XCTAssertNoThrow(try change.validate())
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: protectedFolder.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: document.path))
    }

    func testTerminationVerificationDistinguishesRunningUnknownAndExited() async {
        let expected = ProcessStartIdentity(seconds: 1, microseconds: 1, uid: getuid())
        let running = await PortManagerService.verifyExit(pid: 42, expected: expected, attempts: 2, interval: 1,
            observe: { _, _ in .running })
        let unknown = await PortManagerService.verifyExit(pid: 42, expected: expected, attempts: 2, interval: 1,
            observe: { _, _ in .unknown })
        let exited = await PortManagerService.verifyExit(pid: 42, expected: expected,
            observe: { _, _ in .exited })
        XCTAssertEqual(running, .stillRunning)
        XCTAssertEqual(unknown, .unverified)
        XCTAssertEqual(exited, .exited)
    }

    func testTerminationVerificationCancellationDoesNotClaimSuccess() async {
        let expected = ProcessStartIdentity(seconds: 1, microseconds: 1, uid: getuid())
        let task = Task { await PortManagerService.verifyExit(pid: 42, expected: expected, attempts: 100,
            observe: { _, _ in .running }) }
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
    }

    func testTerminationConfirmsRealDisposableChildExitAndRejectsStaleIdentity() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["15"]
        try child.run()
        defer { if child.isRunning { child.terminate() }; child.waitUntilExit() }
        let pid = child.processIdentifier
        let identity = try XCTUnwrap(ProcessStartIdentity.read(pid: pid))
        let stale = ProcessStartIdentity(seconds: identity.seconds + 1, microseconds: identity.microseconds, uid: identity.uid)
        XCTAssertFalse(PortManagerService.terminateProcess(pid: pid, expectedIdentity: stale, force: true))
        XCTAssertTrue(child.isRunning)
        XCTAssertEqual(PortManagerService.observeExit(pid: pid, expected: identity), .running)
        XCTAssertTrue(PortManagerService.terminateProcess(pid: pid, expectedIdentity: identity, force: false))
        child.waitUntilExit()
        let result = await PortManagerService.verifyExit(pid: pid, expected: identity)
        XCTAssertEqual(result, .exited)
    }

    func testPortScanBrokerCoalescesConcurrentConsumers() async {
        let counter = ScanCounter()
        let broker = PortScanBroker(scan: {
            await counter.increment()
            try? await Task.sleep(nanoseconds: 150_000_000)
            return []
        })
        async let first = broker.request(id: UUID())
        async let second = broker.request(id: UUID())
        _ = await (first, second)
        let count = await counter.value
        XCTAssertEqual(count, 1)
    }
}

private actor ScanCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

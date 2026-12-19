import XCTest
@testable import FinderX

final class DirectoryContentsTests: XCTestCase {
    func testEmptyDirectoryAndReadErrorAreDifferentOutcomes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(try DirectoryReader.items(at: root).isEmpty)
        XCTAssertThrowsError(try DirectoryReader.items(at: root.appendingPathComponent("missing")))
        try Data().write(to: root.appendingPathComponent(".hidden"))
        XCTAssertEqual(try DirectoryReader.items(at: root).first?.isHidden, true)
    }

    @MainActor
    func testOneReadForTwoPanesAndBurstOfRefreshes() async {
        let reads = ReadCounter()
        let notifications = NotificationCenter()
        let contents = DirectoryContents(read: { _ in
            reads.increment()
            return []
        }, observeDisk: false, notifications: notifications)
        let url = URL(fileURLWithPath: "/test/directory", isDirectory: true)
        let initial = expectation(description: "Both panes get the initial snapshot")
        initial.expectedFulfillmentCount = 2
        let changed = expectation(description: "Both panes get a single refreshed snapshot")
        changed.expectedFulfillmentCount = 2
        var isInitial = true
        let tokens = (0..<2).map { _ in
            contents.observe(url) { result in
                if case .failure(let error) = result { XCTFail(error.localizedDescription) }
                (isInitial ? initial : changed).fulfill()
            }
        }
        defer { tokens.forEach { contents.removeObserver($0, from: url) } }

        await fulfillment(of: [initial], timeout: 3)
        XCTAssertEqual(reads.count, 1)
        isInitial = false
        for _ in 0..<5 {
            notifications.post(name: .directoryContentsDidChange, object: url)
            contents.refresh(url)
        }
        await fulfillment(of: [changed], timeout: 3)
        XCTAssertEqual(reads.count, 2)
    }

    @MainActor
    func testRefreshDuringReadDiscardsStaleSnapshot() async {
        let firstRead = expectation(description: "First scan is in progress")
        let current = expectation(description: "Only the newer scan reaches the pane")
        let finishFirst = DispatchSemaphore(value: 0)
        let reads = ReadCounter()
        let contents = DirectoryContents(read: { _ in
            reads.increment()
            if reads.count == 1 {
                firstRead.fulfill()
                _ = finishFirst.wait(timeout: .now() + 3)
                throw CocoaError(.fileReadNoPermission)
            }
            return []
        }, observeDisk: false)
        let url = URL(fileURLWithPath: "/test/changing", isDirectory: true)
        let token = contents.observe(url) { result in
            switch result {
            case .failure: XCTFail("The first scan was invalidated by a more recent change")
            case .success: current.fulfill()
            }
        }
        defer { contents.removeObserver(token, from: url) }

        await fulfillment(of: [firstRead], timeout: 3)
        contents.refresh(url)
        finishFirst.signal()
        await fulfillment(of: [current], timeout: 3)
        XCTAssertEqual(reads.count, 2)
    }

    @MainActor
    func testPermissionFailureReachesSubscribers() async {
        let contents = DirectoryContents(read: { _ in throw CocoaError(.fileReadNoPermission) }, observeDisk: false)
        let url = URL(fileURLWithPath: "/test/denied", isDirectory: true)
        let done = expectation(description: "The pane receives the read error")
        let token = contents.observe(url) { result in
            guard case .failure(let error) = result else {
                XCTFail("The permissions error must not be mapped to an empty folder")
                done.fulfill()
                return
            }
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoPermission)
            done.fulfill()
        }
        defer { contents.removeObserver(token, from: url) }
        await fulfillment(of: [done], timeout: 3)
    }

    @MainActor
    func testChildDirectoryChangeRefreshesObservedParentPane() async {
        let reads = ReadCounter()
        let notifications = NotificationCenter()
        let contents = DirectoryContents(read: { _ in
            reads.increment()
            return []
        }, observeDisk: false, notifications: notifications)
        let parent = URL(fileURLWithPath: "/test/parent", isDirectory: true)
        let child = parent.appendingPathComponent("child", isDirectory: true)
        let initial = expectation(description: "Parent receives initial snapshot")
        let refreshed = expectation(description: "Parent refreshes when child changes")
        var gotInitial = false
        let token = contents.observe(parent) { _ in
            if !gotInitial {
                gotInitial = true
                initial.fulfill()
            } else {
                refreshed.fulfill()
            }
        }
        defer { contents.removeObserver(token, from: parent) }

        await fulfillment(of: [initial], timeout: 3)
        notifications.post(name: .directoryContentsDidChange, object: child)
        await fulfillment(of: [refreshed], timeout: 3)
        XCTAssertEqual(reads.count, 2)
    }
}

private final class ReadCounter {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
}

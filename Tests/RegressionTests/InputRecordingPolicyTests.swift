import CoreGraphics
import Foundation
import XCTest
@testable import FinderX

final class InputRecordingPolicyTests: XCTestCase {
    func testPersistentStatsIndependentFromLivePulseAndPause() {
        XCTAssertTrue(InputRecordingPolicy.shouldRecord(enabled: true, sessionPaused: false, wantsRunning: true))
        XCTAssertFalse(InputRecordingPolicy.shouldRecord(enabled: false, sessionPaused: false, wantsRunning: true))
        XCTAssertTrue(InputRecordingPolicy.acceptsEvents(sessionPaused: false, wantsRunning: true))
        XCTAssertFalse(InputRecordingPolicy.shouldRecord(enabled: true, sessionPaused: true, wantsRunning: true))
        XCTAssertFalse(InputRecordingPolicy.acceptsEvents(sessionPaused: true, wantsRunning: true))
        XCTAssertFalse(InputRecordingPolicy.shouldRecord(enabled: true, sessionPaused: false, wantsRunning: false))
    }

    func testInputInboxCoalescesWithoutDroppingAcceptedKeyEvents() {
        let inbox = InputEventInbox()
        let stamp = Date(timeIntervalSince1970: 123)
        XCTAssertFalse(inbox.enqueue(type: .keyDown, key: 1, repeatKey: false, timestamp: stamp, uptime: 0))
        inbox.setAccepting(true)
        XCTAssertTrue(inbox.enqueue(type: .keyDown, key: 1, repeatKey: false, timestamp: stamp, uptime: 1))
        XCTAssertFalse(inbox.enqueue(type: .keyDown, key: 2, repeatKey: false, timestamp: stamp, uptime: 2))
        XCTAssertFalse(inbox.enqueue(type: .keyDown, key: 3, repeatKey: true, timestamp: stamp, uptime: 3))
        let events = inbox.drain()
        XCTAssertEqual(events.map(\.keyCode), [1, 2])
        XCTAssertEqual(events.map(\.timestamp), [stamp, stamp])
        XCTAssertTrue(inbox.enqueue(type: .scrollWheel, key: 0, repeatKey: false, uptime: 4))
        XCTAssertFalse(inbox.enqueue(type: .scrollWheel, key: 0, repeatKey: false, uptime: 4.01))
        XCTAssertEqual(inbox.drain().count, 1)
        XCTAssertTrue(inbox.enqueue(type: .scrollWheel, key: 0, repeatKey: false, uptime: 4.2))
        inbox.setAccepting(false)
        XCTAssertTrue(inbox.drain().isEmpty)
        XCTAssertFalse(inbox.enqueue(type: .keyDown, key: 9, repeatKey: false, uptime: 5))
    }
}

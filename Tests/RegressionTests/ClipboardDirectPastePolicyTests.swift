import XCTest
@testable import FinderX

final class ClipboardDirectPastePolicyTests: XCTestCase {
    private func decision(generation: Bool = true, clipboard: Bool = true, target: Bool = true,
                          intent: Bool = true, front: Bool = true, window: Bool = true,
                          timeout: Bool = false) -> ClipboardDirectPastePolicy.Decision {
        ClipboardDirectPastePolicy.decide(generationMatches: generation, clipboardMatches: clipboard,
            targetExists: target, intentMatches: intent, isFrontmost: front,
            windowMatches: window, timedOut: timeout)
    }
    func testExactOriginalTargetOnly() {
        XCTAssertEqual(decision(), .deliver)
        XCTAssertEqual(decision(window: false), .cancel)
        XCTAssertEqual(decision(target: false), .cancel)
        XCTAssertEqual(decision(intent: false), .cancel)
    }
    func testTimeoutNeverDeliversEvenAfterFocusArrives() {
        XCTAssertEqual(decision(front: false), .wait)
        XCTAssertEqual(decision(front: false, timeout: true), .cancel)
        XCTAssertEqual(decision(timeout: true), .cancel)
    }
    func testStaleGenerationAndClipboardReplacementCancel() {
        XCTAssertEqual(decision(generation: false), .cancel)
        XCTAssertEqual(decision(clipboard: false), .cancel)
        XCTAssertEqual(decision(generation: false, front: false), .cancel)
    }
}

import XCTest
@testable import FinderX

final class TransferProgressRelayTests: XCTestCase {
    @MainActor func testFastSmallFilesCoalesceAndLatestFlushesOnCompletion() {
        var observed: [Int] = []
        let relay = FileTransferProgressRelay(interval: 0.04) { observed.append($0.processed) }
        for i in 1...1000 { relay.offer(FileTransferProgress(processed: i, currentFile: "synthetic")) }
        XCTAssertTrue(observed.isEmpty)
        relay.finish()
        XCTAssertEqual(observed, [1000])
        relay.offer(FileTransferProgress(processed: 1001, currentFile: "late"))
        relay.finish()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(observed, [1000])
    }
}

import XCTest
@testable import FinderX

final class FolderSizeCalculatorTests: XCTestCase {
    func testSizeExpiresAndRejectsNewerDirectoryMetadata() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let calculator = FolderSizeCalculator(cacheLifetime: 30, uptime: { clock.now })
        let file = directory.appendingPathComponent("file")
        try Data(count: 10).write(to: file)
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newDate = oldDate.addingTimeInterval(10)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: directory.path)

        let first = await size(calculator, directory)
        XCTAssertEqual(first, 10)
        XCTAssertEqual(calculator.cachedSize(for: directory, modifiedAt: oldDate), 10)
        XCTAssertNil(calculator.cachedSize(for: directory, modifiedAt: oldDate.addingTimeInterval(-10)))
        _ = await size(calculator, directory)
        XCTAssertNil(calculator.cachedSize(for: directory, modifiedAt: newDate))

        try Data(count: 30).write(to: file)
        let second = await size(calculator, directory)
        XCTAssertEqual(second, 30)
        clock.now += 31
        XCTAssertNil(calculator.cachedSize(for: directory))
    }

    func testChildChangeInvalidatesParentSizeAndPreservesUnrelatedEntries() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let web = try makeDirectory(in: root)
        let other = try makeDirectory(in: root)
        let calculator = FolderSizeCalculator()
        try Data(count: 12).write(to: web.appendingPathComponent("source"))
        try Data(count: 8).write(to: other.appendingPathComponent("other"))
        let before = await size(calculator, web)
        _ = await size(calculator, root)
        _ = await size(calculator, other)
        XCTAssertEqual(before, 12)

        let dependencies = try makeDirectory(in: web)
        try Data(count: 200).write(to: dependencies.appendingPathComponent("dependency"))
        calculator.invalidate(containing: dependencies)
        XCTAssertNil(calculator.cachedSize(for: web))
        XCTAssertNil(calculator.cachedSize(for: root))
        XCTAssertEqual(calculator.cachedSize(for: other), 8)
        let after = await size(calculator, web)
        XCTAssertEqual(after, 212)

        calculator.invalidate(containing: root, includingDescendants: true)
        XCTAssertNil(calculator.cachedSize(for: web))
        XCTAssertNil(calculator.cachedSize(for: other))
    }

    func testScanInvalidatedDuringReadPublishesFreshSize() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let began = expectation(description: "Old scan started")
        let updated = expectation(description: "Fresh scan finished")
        let proceed = DispatchSemaphore(value: 0)
        var count = 0
        let calculator = FolderSizeCalculator(measure: { _ in
            count += 1
            if count == 1 {
                began.fulfill()
                _ = proceed.wait(timeout: .now() + 4)
                return 10
            }
            return 50
        })
        calculator.calculateSize(for: root) { _, bytes in
            XCTAssertEqual(bytes, 50)
            updated.fulfill()
        }
        await fulfillment(of: [began], timeout: 4)
        calculator.invalidate(containing: root)
        proceed.signal()
        await fulfillment(of: [updated], timeout: 4)
        XCTAssertEqual(calculator.cachedSize(for: root), 50)
    }

    private func size(_ calculator: FolderSizeCalculator, _ url: URL) async -> Int64 {
        await withCheckedContinuation { continuation in
            calculator.calculateSize(for: url) { _, bytes in continuation.resume(returning: bytes) }
        }
    }

    private func makeDirectory(in parent: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let directory = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private final class TestClock {
        var now: TimeInterval = 100
    }
}

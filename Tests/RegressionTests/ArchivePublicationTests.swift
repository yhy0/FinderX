import Darwin
import XCTest
@testable import FinderX

final class ArchivePublicationTests: XCTestCase {
    func testOverlongBatchNameFailsBeforeAnyOutputIsPublished() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("inputs", isDirectory: true)
        let destination = root.appendingPathComponent("outputs", isDirectory: true)
        for directory in [input, destination] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let sources = ["first.txt", String(repeating: "z", count: 252)].map { input.appendingPathComponent($0) }
        for file in sources { try Data("fixture".utf8).write(to: file) }
        let settings = ArchiveSettings(format: .zip, level: .balanced, flags: ArchiveFlags(.separateItems))
        let request = ArchiveRequest(action: .compress, sources: sources, directory: destination, settings: settings, archiveName: "")

        let done = expectation(description: "Archive operation finished")
        FileOperations.runArchive(request, onActivity: { _ in }, completion: { result in
            guard case .failure(let error) = result else {
                XCTFail("Expected the second name to exceed the filesystem limit")
                done.fulfill()
                return
            }
            XCTAssertEqual((error as NSError).code, Int(ENAMETOOLONG))
            done.fulfill()
        })
        wait(for: [done], timeout: 10)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    func testPublishFailureReportsCompletedOutput() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let staged = root.appendingPathComponent("staged")
        try Data("first".utf8).write(to: staged)
        let publication = ArchivePublication(directory: root)
        let names = [ArchiveOutputName(base: "out", ext: "zip"), ArchiveOutputName(base: "out", ext: "zip")]
        let indices = try publication.preflight(names)
        XCTAssertEqual(indices, [1, 2])
        XCTAssertThrowsError(try publication.publish([
            (staged, names[0], indices[0]),
            (root.appendingPathComponent("missing"), names[1], indices[1])
        ])) { error in
            let partial = error as? PartialArchivePublication
            XCTAssertEqual(partial?.published.map(\.lastPathComponent), ["out.zip"])
            XCTAssertTrue(partial?.localizedDescription.contains("out.zip") == true)
        }
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("out.zip"), encoding: .utf8), "first")
    }

    func testOccupiedNameDoesNotOverwriteAndReservesBatchNames() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("out.zip")
        try Data("original".utf8).write(to: existing)
        let name = ArchiveOutputName(base: "out", ext: "zip")
        let publication = ArchivePublication(directory: root)
        XCTAssertEqual(try publication.preflight([name, name]), [2, 3])
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}

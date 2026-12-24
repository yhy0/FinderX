import XCTest
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import FinderX

final class MediaQuickActionSafetyTests: XCTestCase {
    private func fixtureDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-MediaFixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
    }

    private func writePNG(_ url: URL) throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        let image = try XCTUnwrap(ctx.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func writePDF(_ url: URL, pageSizes: [CGSize]) throws {
        var box = CGRect(x: 0, y: 0, width: 64, height: 64)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for size in pageSizes {
            var pageBox = CGRect(origin: .zero, size: size)
            let boxData = Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            context.setFillColor(CGColor(gray: 0.3, alpha: 1))
            context.fill(CGRect(x: 8, y: 8, width: 8, height: 8))
            context.endPDFPage()
        }
        context.closePDF()
    }

    func testExclusivePublicationPreservesANameOccupiedAfterWriting() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("output.png")
        let result = MediaOutputPublication.file(in: root, baseName: "output", ext: "png") { staged in
            do {
                try Data("rendered".utf8).write(to: staged)
                try Data("other writer".utf8).write(to: existing)
                return true
            } catch { return false }
        }
        let published = try XCTUnwrap(result)
        XCTAssertEqual(published.lastPathComponent, "output 2.png")
        XCTAssertEqual(try Data(contentsOf: existing), Data("other writer".utf8))
        XCTAssertEqual(try Data(contentsOf: published), Data("rendered".utf8))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".FinderX-") })
    }

    func testConversionSkipsDanglingSymlinkAndDoesNotAlterSource() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("photo.png")
        try writePNG(source)
        let original = try Data(contentsOf: source)
        let collision = root.appendingPathComponent("photo.jpg")
        let absent = root.appendingPathComponent("missing-target")
        try FileManager.default.createSymbolicLink(at: collision, withDestinationURL: absent)
        let result = MediaQuickActionService.executeSync(action: .convertImage(.jpeg), urls: [source])
        XCTAssertEqual(result.failedCount, 0)
        let output = try XCTUnwrap(result.outputURLs.first)
        XCTAssertEqual(output.lastPathComponent, "photo 2.jpg")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: collision.path), absent.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: absent.path))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertNotNil(CGImageSourceCreateWithURL(output as CFURL, nil))
    }

    func testPartialWriterAndSymlinkPayloadAreNotPublished() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(MediaOutputPublication.file(in: root, baseName: "partial", ext: "png") { staged in
            try? Data("partial".utf8).write(to: staged)
            return false
        })
        let other = root.appendingPathComponent("other")
        try Data("preserve".utf8).write(to: other)
        XCTAssertNil(MediaOutputPublication.file(in: root, baseName: "link", ext: "png") { staged in
            do { try FileManager.default.createSymbolicLink(at: staged, withDestinationURL: other); return true }
            catch { return false }
        })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["other"])
        XCTAssertEqual(try Data(contentsOf: other), Data("preserve".utf8))
    }

    func testSmallPDFExportsEveryPageAndAvoidsOccupiedDirectoryName() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("sample.pdf")
        try writePDF(source, pageSizes: [CGSize(width: 64, height: 64), CGSize(width: 72, height: 80)])
        let occupied = root.appendingPathComponent("sample_pages")
        try Data("other".utf8).write(to: occupied)
        let result = MediaQuickActionService.executeSync(action: .pdfToPNGs, urls: [source])
        let directory = try XCTUnwrap(result.outputURLs.first)
        XCTAssertEqual(directory.lastPathComponent, "sample_pages 2")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["page_001.png", "page_002.png"])
        XCTAssertEqual(try Data(contentsOf: occupied), Data("other".utf8))
    }

    func testOversizedSecondPDFPageAbortsWithoutPartialFolder() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("over.pdf")
        try writePDF(source, pageSizes: [CGSize(width: 64, height: 64), CGSize(width: 6_000, height: 6_000)])
        let original = try Data(contentsOf: source)
        let result = MediaQuickActionService.executeSync(action: .pdfToPNGs, urls: [source])
        XCTAssertTrue(result.outputURLs.isEmpty)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["over.pdf"])
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testSourceIdentityDetectsAtomicSamePathReplacement() throws {
        let root = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("fixture")
        try Data("old".utf8).write(to: source)
        let version = try XCTUnwrap(MediaInputVersion(source))
        XCTAssertTrue(version.isCurrent)
        try Data("new".utf8).write(to: source, options: .atomic)
        XCTAssertFalse(version.isCurrent)
    }

    func testBudgetRejectsNonFiniteAndOversizedDimensions() {
        XCTAssertNil(MediaResourceBudget.rasterSize(width: .infinity, height: 100, scale: 1))
        XCTAssertNil(MediaResourceBudget.rasterSize(width: 6_000, height: 6_000, scale: 2))
        XCTAssertEqual(MediaResourceBudget.rasterSize(width: 64, height: 32, scale: 2)?.width, 128)
    }
}

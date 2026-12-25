import AppKit
import ImageIO
import XCTest
@testable import FinderX

final class ShelfThumbnailTests: XCTestCase {
    private func fixture(width: Int, height: Int, at url: URL) throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(NSColor(white: 0.91, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Equal-width and height icons like those in a Dock screenshot.
        let side = CGFloat(min(width, height)) * 0.62
        let xGap = side * 1.35
        let palette: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple]
        var x = side * 0.4
        var index = 0
        while x < CGFloat(width) - side {
            ctx.setFillColor(palette[index % palette.count].cgColor)
            ctx.fillEllipse(in: CGRect(x: x, y: (CGFloat(height) - side) / 2, width: side, height: side))
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: x + side * 0.44, y: (CGFloat(height) - side) / 2 + side * 0.21,
                            width: side * 0.12, height: side * 0.58))
            x += xGap
            index += 1
        }
        let image = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    func testAdaptiveDecodeKeepsRetinaDetailButBoundsPanoramaWork() {
        XCTAssertEqual(ShelfThumbnailRaster.decodePixelSide(width: 1920, height: 1080), 128)
        XCTAssertEqual(ShelfThumbnailRaster.decodePixelSide(width: 2048, height: 123), 711)
        XCTAssertEqual(ShelfThumbnailRaster.decodePixelSide(width: 123, height: 2048), 711)
        XCTAssertEqual(ShelfThumbnailRaster.decodePixelSide(width: 100_000, height: 1), 768)
        XCTAssertEqual(ShelfThumbnailRaster.previewCrop(in: CGSize(width: 300, height: 100)),
                       CGRect(x: 0, y: 0, width: 300, height: 100))
        XCTAssertEqual(ShelfThumbnailRaster.previewCrop(in: CGSize(width: 1600, height: 100)),
                       CGRect(x: 650, y: 0, width: 300, height: 100))
        XCTAssertEqual(ShelfThumbnailRaster.previewCrop(in: CGSize(width: 100, height: 1600)),
                       CGRect(x: 0, y: 650, width: 100, height: 300))
    }

    @MainActor
    func testRealPNGDecodesAndNativePreviewMaintainsPixelAspect() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = NSApplication.shared
        let dimensions = [(2048, 123), (1920, 1080), (1080, 1920), (123, 2048)]
        var images: [NSImage] = []
        for (index, dimension) in dimensions.enumerated() {
            let url = directory.appendingPathComponent("fixture-\(index).png")
            try fixture(width: dimension.0, height: dimension.1, at: url)
            let raster = try XCTUnwrap(ShelfThumbnailRaster.decode(url: url))
            XCTAssertLessThanOrEqual(max(raster.width, raster.height), ShelfThumbnailRaster.maxPixelSide)
            XCTAssertGreaterThanOrEqual(max(raster.width, raster.height), 118, "A real Retina-friendly preview, not an undersized strip")
            let expected = min(3.0, max(1.0 / 3.0, CGFloat(dimension.0) / CGFloat(dimension.1)))
            XCTAssertEqual(CGFloat(raster.width) / CGFloat(raster.height), expected, accuracy: 0.08)
            let image = ShelfThumbnailRaster.pointImage(raster)
            XCTAssertEqual(image.size.width / image.size.height, CGFloat(raster.width) / CGFloat(raster.height), accuracy: 0.0001)
            XCTAssertLessThanOrEqual(raster.bytesPerRow * raster.height, 128 * 128 * 8)
            images.append(image)
        }

        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 430, height: 192),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let background = NSView(frame: CGRect(x: 0, y: 0, width: 430, height: 192))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        panel.contentView = background
        for (index, image) in images.enumerated() {
            let cell = ShelfItemCellView(frame: CGRect(x: 0, y: 144 - index * 48, width: 430, height: 48))
            cell.iconView.image = image
            cell.setImageStyle(true)
            cell.nameLabel.stringValue = ["Wide Dock screenshot.png", "Landscape screenshot.png", "Portrait screenshot.png", "Tall strip screenshot.png"][index]
            cell.metaLabel.stringValue = "Fixture · 128 KB"
            background.addSubview(cell)
            cell.layoutSubtreeIfNeeded()
            let preview = cell.iconView
            preview.layoutSubtreeIfNeeded()
            XCTAssertEqual(preview.bounds.width, 44, accuracy: 0.01)
            XCTAssertEqual(preview.bounds.height, 34, accuracy: 0.01)
            let artwork = preview.artworkFrame
            XCTAssertTrue(preview.bounds.contains(artwork))
            XCTAssertGreaterThanOrEqual(max(artwork.width, artwork.height), 34)
            XCTAssertEqual(artwork.width / artwork.height, image.size.width / image.size.height, accuracy: 0.15)
            XCTAssertFalse(artwork.width == artwork.height)
            XCTAssertFalse(preview.convert(preview.bounds, to: cell).intersects(cell.nameLabel.convert(cell.nameLabel.bounds, to: cell)))
        }

        if let target = ProcessInfo.processInfo.environment["FINDERX_SHELF_THUMBNAIL_CAPTURE"], let rep = background.bitmapImageRepForCachingDisplay(in: background.bounds) {
            background.cacheDisplay(in: background.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: target))
        }
        panel.orderOut(nil)
    }

    func testBrokenOrMissingPreviewFallsBackWithoutImage() {
        XCTAssertNil(ShelfThumbnailRaster.decode(url: URL(fileURLWithPath: "/tmp/nonexistent-shelf-preview-\(UUID().uuidString).png")))
    }
}

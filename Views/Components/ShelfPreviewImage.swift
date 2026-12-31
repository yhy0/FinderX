import AppKit
import ImageIO
import QuartzCore


/// Small, bounded shelf previews. Unlike an app icon, a screenshot has content
/// coordinates: do not give a non-square bitmap a square NSImage point size.
enum ShelfThumbnailRaster {
    static let maxPixelSide = 128
    static let maxDecodePixelSide = 768
    static let maxPreviewAspect: CGFloat = 3

    /// Most screenshots are shown whole. A very long strip (e.g. a Dock
    /// screenshot) otherwise becomes a 2pt line; show a centered detail at
    /// the original pixel proportions, never stretch it into a square.
    static func previewCrop(in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        var width = size.width
        var height = size.height
        if width > height * maxPreviewAspect {
            width = floor(height * maxPreviewAspect)
        } else if height > width * maxPreviewAspect {
            height = floor(width * maxPreviewAspect)
        }
        return CGRect(x: floor((size.width - width) / 2),
                      y: floor((size.height - height) / 2),
                      width: width, height: height)
    }

    /// Downsample enough to preserve Retina detail *after* the crop. ImageIO
    /// still gets a hard maximum, even for arbitrarily long image strips.
    static func decodePixelSide(width: Int, height: Int) -> Int {
        guard width > 0, height > 0 else { return maxPixelSide }
        let ratio = Double(max(width, height)) / Double(min(width, height))
        let requested = ceil(Double(maxPixelSide) * max(1, ratio / Double(maxPreviewAspect)))
        return Int(min(Double(maxDecodePixelSide), requested))
    }

    static func decode(url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
        ) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: decodePixelSide(width: width, height: height),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let size = CGSize(width: decoded.width, height: decoded.height)
        let crop = previewCrop(in: size)
        guard crop.width > 0, crop.height > 0 else { return nil }
        if crop.size == size, max(decoded.width, decoded.height) <= maxPixelSide { return decoded }
        guard let cropped = decoded.cropping(to: crop) else { return nil }
        // A CGImage crop may retain its full source backing store. Copy only
        // the small preview pixels so cache cost reflects retained memory.
        let scale = min(1, CGFloat(maxPixelSide) / max(crop.width, crop.height))
        let outWidth = max(1, Int((crop.width * scale).rounded()))
        let outHeight = max(1, Int((crop.height * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: outWidth, height: outHeight,
                                      bitsPerComponent: 8, bytesPerRow: outWidth * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
        return context.makeImage()
    }

    @MainActor
    static func pointImage(_ raster: CGImage) -> NSImage {
        // 2 physical pixels per point; preserve the bitmap's true aspect ratio.
        NSImage(cgImage: raster, size: NSSize(width: CGFloat(raster.width) / 2,
                                             height: CGFloat(raster.height) / 2))
    }

    static func fittedRect(size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let factor = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * factor
        let height = size.height * factor
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }
}

/// A stable preview slot with an aspect-fitted artwork rectangle. Frame the
/// actual artwork (not its empty letterbox); normal file icons stay unframed.
@MainActor
final class ShelfPreviewImageView: NSView {
    static let rowSize = NSSize(width: 44, height: 34)
    private let artworkView = NSImageView()
    private let iconMaxSide: CGFloat
    var isThumbnail = false {
        didSet {
            guard oldValue != isThumbnail else { return }
            needsLayout = true
            updateBorder()
        }
    }
    var image: NSImage? {
        get { artworkView.image }
        set {
            guard artworkView.image !== newValue else { return }
            artworkView.image = newValue
            needsLayout = true
        }
    }
    var artworkFrame: CGRect { artworkView.frame }

    init(iconMaxSide: CGFloat = 30) {
        self.iconMaxSide = iconMaxSide
        super.init(frame: .zero)
        artworkView.wantsLayer = true
        artworkView.imageAlignment = .alignCenter
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.isEditable = false
        artworkView.unregisterDraggedTypes()
        artworkView.layer?.magnificationFilter = .linear
        artworkView.layer?.minificationFilter = .trilinear
        artworkView.layer?.cornerCurve = .continuous
        addSubview(artworkView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // The row / collapsed badge owns click, hover and dragging behavior.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let side = min(iconMaxSide, min(bounds.width, bounds.height))
        let iconBounds = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        var rect = ShelfThumbnailRaster.fittedRect(size: image?.size ?? .zero, in: isThumbnail ? bounds : iconBounds)
        if window != nil, !rect.isEmpty {
            rect = backingAlignedRect(rect, options: [.alignAllEdgesNearest])
        }
        if artworkView.frame != rect { artworkView.frame = rect }
        updateBorder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
        updateBorder()
    }

    private func updateBorder() {
        guard let layer = artworkView.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = isThumbnail ? min(5, min(artworkView.frame.width, artworkView.frame.height) * 0.24) : 0
        layer.cornerCurve = .continuous
        layer.masksToBounds = isThumbnail
        layer.borderWidth = isThumbnail ? 1 / (window?.backingScaleFactor ?? 2) : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.borderColor = isThumbnail ? NSColor.labelColor.withAlphaComponent(0.16).cgColor : nil
        }
        CATransaction.commit()
    }
}

import AppKit
import QuartzCore

/// Motion-only cache resolution. Live panes, file icons, glass materials, borders and text
/// always use their native backing scale. Transient moving textures don't need every Retina
/// pixel: on the measured fixture 1.5x retained the native colors while reducing capture cost.
@MainActor
enum MotionSnapshotCapture {
    static func scale(for nativeScale: CGFloat, size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let areaCap = sqrt(1_500_000 / (size.width * size.height))
        return min(max(1, nativeScale), max(1, min(1.5, areaCap)))
    }

    static func capture(_ view: NSView, rect: NSRect) -> CGImage? {
        guard !rect.isEmpty, rect.width > 2, rect.height > 2 else { return nil }
        let nativeScale = view.window?.backingScaleFactor ?? 1
        let scale = scale(for: nativeScale, size: rect.size)
        if scale < nativeScale, let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(ceil(rect.width * scale))),
            pixelsHigh: max(1, Int(ceil(rect.height * scale))),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) {
            rep.size = rect.size
            view.cacheDisplay(in: rect, to: rep)
            if let image = rep.cgImage { return image }
        }
        // Fall back to native capture if AppKit cannot provide the transient bitmap.
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        return rep.cgImage
    }
}

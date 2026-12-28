import AppKit
import CoreText
import CoreGraphics

/// Native-style red label, rendered only on value/base-size changes.
/// It is not part of the icon raster and never contributes to rail width.
@MainActor
enum SpatialDockBadgeArtwork {
    struct Rendered {
        let image: CGImage
        let frame: CGRect
        let displayText: String
    }
    // A Dock badge is a notification signal rather than a glass tint.
    // Match the warm red of the native badge in both appearances. A very
    // slight tonal transition is enough; no border or unrelated accent color.
    static let topRed = CGColor(srgbRed: 242.0/255, green: 65.0/255, blue: 56.0/255, alpha: 1)
    static let bottomRed = CGColor(srgbRed: 249.0/255, green: 70.0/255, blue: 60.0/255, alpha: 1)
    static let accessibleTopRed = CGColor(srgbRed: 207.0/255, green: 32.0/255, blue: 41.0/255, alpha: 1)
    static let accessibleBottomRed = CGColor(srgbRed: 220.0/255, green: 38.0/255, blue: 49.0/255, alpha: 1)
    static let rasterScale: CGFloat = 4

    static func render(_ raw: String, side: CGFloat, increasedContrast: Bool = false) -> Rendered? {
        guard side > 0, let badge = SpatialDockBadgePolicy.normalized(raw) else { return nil }
        let label = SpatialDockBadgePolicy.display(badge)
        let height = max(13, min(19, side*0.39))
        let maxWidth = max(height, side*0.92)
        var fontSize = height*0.55
        let horizontalPadding = height*0.35
        func line(_ size: CGFloat) -> CTLine {
            let font = CTFontCreateWithName(NSFont.systemFont(ofSize: size, weight: .regular).fontName as CFString, size, nil)
            let text = NSAttributedString(string: label, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
            ])
            return CTLineCreateWithAttributedString(text)
        }
        var textLine = line(fontSize)
        func textBounds(_ line: CTLine) -> CGRect {
            // Optical centering uses the ink, not the typographic line box:
            // a digit has no descenders, while arbitrary labels may have them.
            let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            if !ink.isEmpty { return ink }
            var a: CGFloat = 0, d: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &a, &d, nil)
            return CGRect(x: 0, y: -d, width: width, height: a+d)
        }
        var ink = textBounds(textLine)
        let available = maxWidth-horizontalPadding
        if ink.width > available {
            fontSize *= available/max(1,ink.width)
            textLine = line(fontSize)
            ink = textBounds(textLine)
        }
        // A single narrow digit stays circular, text grows into the icon
        // rather than away from it. Keep the leading/trailing gap symmetric.
        let width = max(height, min(maxWidth, ceil(ink.width+horizontalPadding)))
        let scale = rasterScale // Retina and the actual 2.15× magnification
        let px = Int(ceil(width*scale)), py = Int(ceil(height*scale))
        guard let colors = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: py, bitsPerComponent: 8,
                                  bytesPerRow: px*4, space: colors,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                           cornerWidth: height/2, cornerHeight: height/2, transform: nil))
        ctx.clip()
        let palette = increasedContrast ? [accessibleTopRed,accessibleBottomRed] : [topRed,bottomRed]
        if let gradient = CGGradient(colorsSpace: colors, colors: palette as CFArray, locations: [0,1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: width/2, y: height),
                                   end: CGPoint(x: width/2,y:0), options: [])
        }
        // Slight contrast reinforcement around the small white glyph without
        // turning the badge's warm red into a dark solid disk.
        ctx.setShadow(offset: CGSize(width: 0, height: -0.3), blur: 0.45,
                      color: CGColor(gray: 0, alpha: 0.22))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: width/2-ink.midX, y: height/2-ink.midY)
        CTLineDraw(textLine, ctx)
        ctx.restoreGState()
        guard let image = ctx.makeImage() else { return nil }
        // App icons have transparent margins inside the raster. The observed
        // native Dock places the badge's center inside the *visible* rounded
        // corner, not on the untrimmed raster corner. Keep the same right
        // edge as labels lengthen; adjacent icons retain their full spacing.
        // The artwork layer inherits AppKit's top-down orientation.
        let right = min(side, side*0.81+height/2)
        let centerY = side*0.19
        return .init(image: image, frame: CGRect(x: right-width, y: centerY-height/2,
                                                 width: width, height: height), displayText: label)
    }
}

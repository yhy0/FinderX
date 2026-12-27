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
    // More readable white lettering while retaining the native red family.
    static let red = CGColor(srgbRed: 0.87, green: 0.13, blue: 0.18, alpha: 1)

    static func render(_ raw: String, side: CGFloat) -> Rendered? {
        guard side > 0, let badge = SpatialDockBadgePolicy.normalized(raw) else { return nil }
        let label = SpatialDockBadgePolicy.display(badge)
        let height = max(13, min(18, side*0.36))
        let maxWidth = max(height, side*0.91)
        var fontSize = max(8.5, height*0.65)
        func line(_ size: CGFloat) -> CTLine {
            let font = CTFontCreateWithName(NSFont.systemFont(ofSize: size, weight: .semibold).fontName as CFString, size, nil)
            let text = NSAttributedString(string: label, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
            ])
            return CTLineCreateWithAttributedString(text)
        }
        var textLine = line(fontSize)
        let fontWidth = CTLineGetTypographicBounds(textLine, nil, nil, nil)
        if fontWidth+6 > maxWidth {
            fontSize = max(7.5, fontSize*(maxWidth-6)/max(1,fontWidth))
            textLine = line(fontSize)
        }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(textLine, &ascent, &descent, nil))
        let width = ceil(max(height, min(maxWidth, textWidth+6)))
        let scale: CGFloat = 4 // 2× Retina and up to 2× icon magnification
        let px = Int(ceil(width*scale)), py = Int(ceil(height*scale))
        guard let colors = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: py, bitsPerComponent: 8,
                                  bytesPerRow: px*4, space: colors,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(red)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                           cornerWidth: height/2, cornerHeight: height/2, transform: nil))
        ctx.fillPath()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: (width-textWidth)/2, y: (height-ascent-descent)/2+descent)
        CTLineDraw(textLine, ctx)
        guard let image = ctx.makeImage() else { return nil }
        let centerX = min(side*0.9, side+4-width/2)
        // AppKit view backing layers are top-down; the observed icon
        // artwork layer inherits this orientation.
        let centerY = side*0.10
        return .init(image: image, frame: CGRect(x: centerX-width/2, y: centerY-height/2,
                                                 width: width, height: height), displayText: label)
    }
}

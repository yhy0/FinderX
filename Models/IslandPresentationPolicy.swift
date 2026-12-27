import AppKit

/// Geometry comes from public display APIs, not the menu bar's visibleFrame.
/// The physical camera gap is never used for glyphs or hit targets.
struct IslandNotchGeometry: Equatable {
    let center: CGFloat
    let gap: CGFloat
    let height: CGFloat

    init?(frame: CGRect, safeTop: CGFloat, left: CGRect?, right: CGRect?) {
        guard safeTop >= 16, safeTop <= 80, let left, let right,
              left.width > 0, right.width > 0,
              right.minX - left.maxX >= 60,
              right.minX - left.maxX < frame.width * 0.45,
              abs(left.maxY - frame.maxY) < 2, abs(right.maxY - frame.maxY) < 2 else { return nil }
        center = (left.maxX + right.minX) / 2
        gap = right.minX - left.maxX
        height = safeTop
    }
    var shoulderWidth: CGFloat { 40 }
    var shoulderFlare: CGFloat { 10 }
    var headerWidth: CGFloat { gap + shoulderWidth * 2 }

    func frame(on screen: CGRect, body: CGSize?) -> CGRect {
        let width = max(headerWidth, body?.width ?? 0) + 2 * shoulderFlare
        let height = self.height + (body?.height ?? 0)
        return CGRect(x: (center - width / 2).rounded(), y: screen.maxY - height,
                      width: width, height: height)
    }

    /// One opaque camera-connected silhouette, at every intermediate size.
    /// Top corners flare into the menu bar; the side continuously rounds into
    /// the bottom. There is no separate header or body background.
    func silhouette(in bounds: CGRect) -> CGPath {
        let h = bounds.height
        let flare = min(shoulderFlare, bounds.width / 6, h / 3)
        let left = bounds.minX + flare
        let right = bounds.maxX - flare
        let bottom = bounds.minY
        let top = bounds.maxY
        let radius = min(13 + min(11, max(0, h-height)*0.35), h-flare, (right-left)/3)
        // Keep the top attachment as small as its measured camera + wings.
        // Expanded content grows smoothly outward *below* that attachment,
        // rather than covering neighbouring menu-bar items at the top.
        let topWidth = min(bounds.width, max(headerWidth + 2*flare, bounds.width-32))
        let topLeft = bounds.midX-topWidth/2
        let topRight = bounds.midX+topWidth/2
        let neckLeft = topLeft+flare
        let neckRight = topRight-flare
        let transitionEnd = max(bottom+radius, top-height-7)
        let startY = top-flare
        let transition = max(0, startY-transitionEnd)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: topLeft, y: top))
        p.addQuadCurve(to: CGPoint(x: neckLeft, y: startY), control: CGPoint(x: neckLeft, y: top))
        p.addCurve(to: CGPoint(x: left, y: transitionEnd),
                   control1: CGPoint(x: neckLeft, y: startY-transition*0.55),
                   control2: CGPoint(x: left, y: transitionEnd+transition*0.45))
        p.addLine(to: CGPoint(x: left, y: bottom+radius))
        p.addQuadCurve(to: CGPoint(x: left+radius, y: bottom), control: CGPoint(x: left, y: bottom))
        p.addLine(to: CGPoint(x: right-radius, y: bottom))
        p.addQuadCurve(to: CGPoint(x: right, y: bottom+radius), control: CGPoint(x: right, y: bottom))
        p.addLine(to: CGPoint(x: right, y: transitionEnd))
        p.addCurve(to: CGPoint(x: neckRight, y: startY),
                   control1: CGPoint(x: right, y: transitionEnd+transition*0.45),
                   control2: CGPoint(x: neckRight, y: startY-transition*0.55))
        p.addQuadCurve(to: CGPoint(x: topRight, y: top), control: CGPoint(x: neckRight, y: top))
        p.closeSubpath()
        return p
    }

    /// Shoulder rects in the header view, leaving the measured gap untouched.
    func shoulders(in width: CGFloat) -> (left: CGRect, right: CGRect) {
        let x = (width - headerWidth) / 2
        return (CGRect(x: x, y: 0, width: shoulderWidth, height: height),
                CGRect(x: x + shoulderWidth + gap, y: 0, width: shoulderWidth, height: height))
    }
}

enum IslandPresentationPolicy {
    // Apple identifies these PROLED XDR MacBook Pros as having Dynamic Island.
    // Unknown hardware defaults to the safe AppKit route.
    static func supportsNativeIsland(model: String) -> Bool {
        ["Mac17,10", "Mac17,11", "Mac17,12", "Mac17,13"].contains(model)
    }

    static func mayStartNative(sdk: Bool, os: Bool, nativeHardware: Bool,
                               extensionPresent: Bool, authorized: Bool,
                               foreground: Bool, onNotchedDisplay: Bool) -> Bool {
        sdk && os && nativeHardware && extensionPresent && authorized && foreground && onNotchedDisplay
    }

    static let hardwareModel: String = {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(cString: bytes)
    }()
}

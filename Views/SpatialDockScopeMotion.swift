import AppKit
import QuartzCore

/// Geometry stays in the existing Dock window. Only the glass catches light,
/// so the app artwork, labels and controls never stretch with the material.
@MainActor
enum SpatialDockScopeMotion {
    static let duration: CFTimeInterval = 0.20
    static let departure: CFTimeInterval = 0.12
    static var timing: CAMediaTimingFunction { SpatialDockPillMotion.timing }
    static let sheenKey = "dock.space.sheen"

    /// A run of disappearing apps can be squeezed between a pin and the
    /// player. Interpolate inside that gap as its two edges move. The same
    /// calculation in reverse gives an arriving app its starting position.
    struct Gap {
        let offset: CGFloat
        let scale: CGFloat

        static func project(_ x: CGFloat, from origin: CGRect, to destination: CGRect,
                            anchors: [(CGRect, CGRect)]) -> Self {
            var left = (origin.minX, destination.minX)
            var right = (origin.maxX, destination.maxX)
            for (a, b) in anchors {
                if a.maxX <= x, a.maxX > left.0 { left = (a.maxX, b.maxX) }
                if a.minX >= x, a.minX < right.0 { right = (a.minX, b.minX) }
            }
            let width = right.0 - left.0
            guard width > 0, right.1 >= left.1 else { return Self(offset: 0, scale: 0.65) }
            let ratio = (right.1 - left.1) / width
            return Self(offset: left.1 + (x - left.0) * ratio - x, scale: max(0.12, min(0.76, ratio)))
        }
    }

    private static func direction(_ movement: SpatialDockDesktopMovement) -> CGFloat {
        switch movement {
        case .previous: return -1
        case .next: return 1
        case .neutral: return 0
        }
    }

    /// Keep the center fixed when scaling an AppKit-managed backing layer.
    /// Such layers can have a zero anchor point instead of (0.5, 0.5).
    private static func transform(_ target: CALayer, scale: CGFloat, dx: CGFloat, dy: CGFloat) -> CATransform3D {
        var t = target.transform
        t.m41 += dx + (target.anchorPoint.x - 0.5) * target.bounds.width * t.m11 * (scale - 1)
        t.m42 += dy + (target.anchorPoint.y - 0.5) * target.bounds.height * t.m22 * (scale - 1)
        t.m11 *= scale
        t.m22 *= scale
        return t
    }

    static func enter(_ tile: CALayer, dot: CALayer, movement: SpatialDockDesktopMovement, gap: Gap) {
        let drift = direction(movement) * 8 * gap.scale
        let dx = gap.offset + drift
        let entry = CAKeyframeAnimation(keyPath: "transform")
        entry.values = [
            NSValue(caTransform3D: transform(tile, scale: gap.scale, dx: dx, dy: -6)),
            NSValue(caTransform3D: transform(tile, scale: 1.016, dx: -drift * 0.025, dy: 0.35)),
            NSValue(caTransform3D: tile.transform)
        ]
        entry.keyTimes = [0, 0.88, 1]
        entry.timingFunctions = [timing, CAMediaTimingFunction(name: .easeInEaseOut)]
        entry.duration = duration
        tile.add(entry, forKey: "spatialDock.scope")
        moveDot(dot, from: dot.transform.m41 + dx, to: dot.transform.m41)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0, 0.84, 1]
        fade.keyTimes = [0, 0.12, 0.65, 1]
        fade.duration = duration * 0.9
        tile.add(fade, forKey: "spatialDock.scopeFade")
        fade.keyTimes = [0, 0.30, 0.76, 1]
        dot.add(fade, forKey: "spatialDock.scopeFade")
    }

    private static func moveDot(_ dot: CALayer, from: CGFloat, to: CGFloat) {
        guard abs(to - from) > 0.25 else { return }
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = from
        move.toValue = to
        move.duration = duration
        move.timingFunction = timing
        dot.add(move, forKey: "spatialDock.scope")
    }

    static func collapse(_ tile: CALayer, dot: CALayer, movement: SpatialDockDesktopMovement, gap: Gap) {
        let dx = gap.offset - direction(movement) * 8 * gap.scale
        let exit = CABasicAnimation(keyPath: "transform")
        exit.fromValue = NSValue(caTransform3D: tile.presentation()?.transform ?? tile.transform)
        exit.toValue = NSValue(caTransform3D: transform(tile, scale: gap.scale, dx: dx, dy: -7))
        exit.duration = duration
        exit.timingFunction = timing
        tile.add(exit, forKey: "spatialDock.scope")
        moveDot(dot, from: dot.presentation()?.transform.m41 ?? dot.transform.m41, to: dot.transform.m41 + dx)
    }

    static func fadeOut(_ tile: CALayer, dot: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for target in [tile, dot] {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = target.presentation()?.opacity ?? target.opacity
            fade.toValue = 0
            fade.duration = target === dot ? departure * 0.55 : departure
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            target.opacity = 0
            target.add(fade, forKey: "spatialDock.scopeFade")
        }
        CATransaction.commit()
    }

    /// A transient reflection above the native backdrop and below every icon.
    /// No screenshot, blur filter, repeating clock or new window is needed.
    static func reflect(on glass: CALayer, movement: SpatialDockDesktopMovement) {
        glass.sublayers?.first { $0.name == sheenKey }?.removeFromSuperlayer()
        guard !FinderMotion.shouldReduceMotion, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
              !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast, glass.bounds.width > 1 else { return }
        let clip = CALayer()
        clip.name = sheenKey
        clip.frame = glass.bounds
        clip.cornerRadius = min(20, glass.bounds.height * 0.5)
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        clip.zPosition = 1
        let light = CAGradientLayer()
        let width = min(460, max(150, glass.bounds.width * 0.54))
        light.bounds = CGRect(x: 0, y: 0, width: width, height: clip.bounds.height)
        light.startPoint = CGPoint(x: 0, y: 0.35)
        light.endPoint = CGPoint(x: 1, y: 0.65)
        light.colors = [CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0.05),
                        CGColor(gray: 1, alpha: 0.17), CGColor(red: 0.73, green: 0.95, blue: 1, alpha: 0.08),
                        CGColor(gray: 1, alpha: 0)]
        light.locations = [0, 0.24, 0.48, 0.69, 1]
        light.position = CGPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        clip.addSublayer(light)
        let sign = direction(movement)
        let travel = min(320, clip.bounds.width * 0.38) * sign
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = clip.bounds.midX + travel
        sweep.toValue = clip.bounds.midX - travel
        sweep.duration = 0.32
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let intensity = CAKeyframeAnimation(keyPath: "opacity")
        intensity.values = [0, 1, 0]
        intensity.keyTimes = [0, 0.38, 1]
        intensity.duration = sweep.duration
        clip.opacity = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak clip] in clip?.removeFromSuperlayer() }
        glass.addSublayer(clip)
        light.add(sweep, forKey: "dock.reflection")
        clip.add(intensity, forKey: "dock.reflectionOpacity")
        CATransaction.commit()
    }
}

import AppKit
import QuartzCore

/// Reusable Liquid Glass perimeter comet-flow border highlight.
/// On activation (or one-shot pulse), a two-layer comet highlight (soft accent trail + bright
/// specular head) flows smoothly around the rounded border perimeter and dissolves into a calm
/// hairline border (or disappears cleanly in pulse mode) — zero interior tinting, pure edge light.
@MainActor
final class BorderFlowLightView: NSView {
    private let borderLayer = CAShapeLayer()
    private let trailLayer = CAShapeLayer()
    private let sweepLayer = CAShapeLayer()

    private var cornerRadius: CGFloat
    private let restingLineWidth: CGFloat
    private var tintColorOverride: NSColor?
    private let continuousCorners: Bool

    private var isActive = false
    private var hasAppliedState = false
    private var animToken: Int = 0

    init(
        cornerRadius: CGFloat = 9.0,
        restingLineWidth: CGFloat = 1.5,
        tintColor: NSColor? = nil,
        continuousCorners: Bool = false
    ) {
        self.continuousCorners = continuousCorners
        self.cornerRadius = cornerRadius
        self.restingLineWidth = restingLineWidth
        self.tintColorOverride = tintColor
        super.init(frame: .zero)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        self.continuousCorners = false
        self.cornerRadius = 9.0
        self.restingLineWidth = 1.5
        self.tintColorOverride = nil
        super.init(coder: coder)
        setupLayers()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func setupLayers() {
        wantsLayer = true
        layer?.masksToBounds = true
        isHidden = true

        // Keep shadow off: a closed shadowPath on a CAShapeLayer fills the entire interior.
        borderLayer.fillColor = nil
        borderLayer.lineWidth = restingLineWidth
        borderLayer.lineCap = .round
        borderLayer.lineJoin = .round
        borderLayer.opacity = 0
        borderLayer.shadowOpacity = 0
        borderLayer.shadowPath = nil
        layer?.addSublayer(borderLayer)

        trailLayer.fillColor = nil
        trailLayer.lineWidth = max(2.6, restingLineWidth * 2.13)
        trailLayer.lineCap = .round
        trailLayer.lineJoin = .round
        trailLayer.strokeStart = 0
        trailLayer.strokeEnd = 0
        trailLayer.opacity = 0
        layer?.addSublayer(trailLayer)

        sweepLayer.fillColor = nil
        sweepLayer.lineWidth = max(1.6, restingLineWidth * 1.33)
        sweepLayer.lineCap = .round
        sweepLayer.lineJoin = .round
        sweepLayer.strokeStart = 0
        sweepLayer.strokeEnd = 0
        sweepLayer.opacity = 0
        layer?.addSublayer(sweepLayer)

        updateColors()
    }

    override func layout() {
        super.layout()
        updateGeometry()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func setTintColor(_ color: NSColor?) {
        tintColorOverride = color
        updateColors()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if continuousCorners && changed { updateGeometry() }
    }

    /// Temporarily gives a dedicated drag-and-drop outline priority without
    /// changing the underlying focus state or restarting its animation.
    func setDropTarget(_ active: Bool) {
        alphaValue = active ? 0 : 1
    }

    /// Core Graphics equivalent of CALayer's continuous corner curve.
    static func continuousPerimeter(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
        let limit = max(0, min(rect.width, rect.height) * 0.5)
        let r = max(0, min(cornerRadius, limit))
        let extent: CGFloat = 1.528665
        guard r > 0, r * extent <= limit else {
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
        // Each corner, the direction back along its incoming edge, and the direction
        // along its outgoing edge. Matches CGPath's starting point and direction.
        let corners: [(CGPoint, CGVector, CGVector)] = [
            (CGPoint(x: rect.maxX, y: rect.maxY), CGVector(dx: 0, dy: -1), CGVector(dx: -1, dy: 0)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -1)),
            (CGPoint(x: rect.minX, y: rect.minY), CGVector(dx: 0, dy: 1), CGVector(dx: 1, dy: 0)),
            (CGPoint(x: rect.maxX, y: rect.minY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: 1))
        ]
        for (corner, incoming, outgoing) in corners {
            func point(_ out: CGFloat, _ back: CGFloat) -> CGPoint {
                CGPoint(
                    x: corner.x + (outgoing.dx * out + incoming.dx * back) * r,
                    y: corner.y + (outgoing.dy * out + incoming.dy * back) * r
                )
            }
            path.addLine(to: point(0, extent))
            path.addCurve(to: point(0.074911, 0.631494), control1: point(0, 1.088490), control2: point(0, 0.868407))
            path.addCurve(to: point(0.631494, 0.074911), control1: point(0.169060, 0.372824), control2: point(0.372824, 0.169060))
            path.addCurve(to: point(extent, 0), control1: point(0.868407, 0), control2: point(1.088490, 0))
        }
        path.closeSubpath()
        return path
    }

    func setCornerRadius(_ radius: CGFloat) {
        guard cornerRadius != radius else { return }
        cornerRadius = radius
        updateGeometry()
    }

    /// Activates or deactivates the persistent focus/selection border.
    /// When transitioning from inactive -> active with `animated == true`, plays the perimeter comet sweep.
    func setActive(_ active: Bool, animated: Bool) {
        let changed = (isActive != active) || !hasAppliedState
        let wasActive = isActive
        isActive = active
        hasAppliedState = true
        guard changed else { return }

        updateColors()
        updateGeometry()

        animToken += 1
        let token = animToken
        let shouldAnimate = animated && !FinderMotion.shouldReduceMotion

        borderLayer.removeAllAnimations()
        trailLayer.removeAllAnimations()
        sweepLayer.removeAllAnimations()

        if active {
            isHidden = false
            if shouldAnimate && !wasActive {
                playActivationAnimation()
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                borderLayer.opacity = restingBorderOpacity
                borderLayer.lineWidth = restingLineWidth
                trailLayer.opacity = 0
                sweepLayer.opacity = 0
                CATransaction.commit()
            }
        } else {
            if shouldAnimate {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.20)
                CATransaction.setAnimationTimingFunction(FinderMotion.Timing.smoothEase)
                CATransaction.setCompletionBlock { [weak self] in
                    guard let self, self.animToken == token, !self.isActive else { return }
                    self.isHidden = true
                }
                borderLayer.opacity = 0
                trailLayer.opacity = 0
                sweepLayer.opacity = 0
                CATransaction.commit()
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                borderLayer.opacity = 0
                trailLayer.opacity = 0
                sweepLayer.opacity = 0
                CATransaction.commit()
                isHidden = true
            }
        }
    }

    /// Plays a one-shot comet sweep around the border without leaving a persistent border at rest.
    func triggerPulse() {
        guard !FinderMotion.shouldReduceMotion else { return }
        updateColors()
        updateGeometry()

        animToken += 1
        let token = animToken

        trailLayer.removeAllAnimations()
        sweepLayer.removeAllAnimations()
        if !isActive {
            borderLayer.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            borderLayer.opacity = 0
            CATransaction.commit()
        }

        isHidden = false
        let flowDuration: CFTimeInterval = 0.78
        playCometSweep(duration: flowDuration)

        if !isActive {
            DispatchQueue.main.asyncAfter(deadline: .now() + flowDuration + 0.04) { [weak self] in
                guard let self, self.animToken == token, !self.isActive else { return }
                self.isHidden = true
            }
        }
    }

    private var restingBorderOpacity: Float { isDarkAppearance ? 0.66 : 0.60 }

    private func playActivationAnimation() {
        let smoothFlow = FinderMotion.Timing.easeOutExpo
        let flowDuration: CFTimeInterval = 0.78

        // 1. Calm resting hairline border fades in gently underneath the flowing highlight.
        let borderOpacity = CABasicAnimation(keyPath: "opacity")
        borderOpacity.fromValue = 0.0
        borderOpacity.toValue = restingBorderOpacity
        borderOpacity.duration = 0.32
        borderOpacity.timingFunction = smoothFlow

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.opacity = restingBorderOpacity
        borderLayer.lineWidth = restingLineWidth
        CATransaction.commit()
        borderLayer.add(borderOpacity, forKey: "focusOpacity")

        // 2 & 3. Two-layer comet sweep (soft accent trail + bright specular head).
        playCometSweep(duration: flowDuration)
    }

    private func playCometSweep(duration flowDuration: CFTimeInterval) {
        let smoothFlow = FinderMotion.Timing.easeOutExpo

        // Soft accent trail glides smoothly around the entire rounded border.
        let trailStart = CAKeyframeAnimation(keyPath: "strokeStart")
        trailStart.values = [0.0, 0.0, 0.56, 1.0]
        trailStart.keyTimes = [0.0, 0.26, 0.76, 1.0]
        trailStart.duration = flowDuration
        trailStart.timingFunction = smoothFlow

        let trailEnd = CAKeyframeAnimation(keyPath: "strokeEnd")
        trailEnd.values = [0.0, 0.34, 0.92, 1.0]
        trailEnd.keyTimes = [0.0, 0.26, 0.76, 1.0]
        trailEnd.duration = flowDuration
        trailEnd.timingFunction = smoothFlow

        let trailFade = CAKeyframeAnimation(keyPath: "opacity")
        trailFade.values = [0.0, 0.58, 0.42, 0.0]
        trailFade.keyTimes = [0.0, 0.14, 0.78, 1.0]
        trailFade.duration = flowDuration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trailLayer.strokeStart = 0
        trailLayer.strokeEnd = 0
        trailLayer.opacity = 0
        CATransaction.commit()
        trailLayer.add(trailStart, forKey: "trailStart")
        trailLayer.add(trailEnd, forKey: "trailEnd")
        trailLayer.add(trailFade, forKey: "trailFade")

        // Crisp specular highlight head rides the leading edge of the flowing trail.
        let headStart = CAKeyframeAnimation(keyPath: "strokeStart")
        headStart.values = [0.0, 0.16, 0.76, 1.0]
        headStart.keyTimes = [0.0, 0.26, 0.76, 1.0]
        headStart.duration = flowDuration
        headStart.timingFunction = smoothFlow

        let headEnd = CAKeyframeAnimation(keyPath: "strokeEnd")
        headEnd.values = [0.0, 0.34, 0.94, 1.0]
        headEnd.keyTimes = [0.0, 0.26, 0.76, 1.0]
        headEnd.duration = flowDuration
        headEnd.timingFunction = smoothFlow

        let headFade = CAKeyframeAnimation(keyPath: "opacity")
        headFade.values = [0.0, 1.0, 0.82, 0.0]
        headFade.keyTimes = [0.0, 0.14, 0.78, 1.0]
        headFade.duration = flowDuration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweepLayer.strokeStart = 0
        sweepLayer.strokeEnd = 0
        sweepLayer.opacity = 0
        CATransaction.commit()
        sweepLayer.add(headStart, forKey: "sweepStart")
        sweepLayer.add(headEnd, forKey: "sweepEnd")
        sweepLayer.add(headFade, forKey: "sweepFade")
    }

    private func updateGeometry() {
        guard bounds.width > 4, bounds.height > 4 else { return }
        let inset = restingLineWidth * 0.5 + 0.5
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let r = min(cornerRadius, min(rect.width, rect.height) * 0.5)
        let path = continuousCorners
            ? Self.continuousPerimeter(in: rect, cornerRadius: r)
            : CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.frame = bounds
        borderLayer.path = path

        trailLayer.frame = bounds
        trailLayer.path = path

        sweepLayer.frame = bounds
        sweepLayer.path = path
        CATransaction.commit()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let accent = tintColorOverride ?? NSColor.controlAccentColor
            let specular = accent.blended(withFraction: isDark ? 0.62 : 0.50, of: .white) ?? .white

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            borderLayer.strokeColor = accent.withAlphaComponent(isDark ? 0.86 : 0.82).cgColor
            trailLayer.strokeColor = accent.withAlphaComponent(isDark ? 0.78 : 0.68).cgColor
            sweepLayer.strokeColor = specular.cgColor
            CATransaction.commit()
        }
    }
}

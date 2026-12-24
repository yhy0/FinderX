import AppKit
import QuartzCore

// MARK: - AppearanceTransitionAnimator: Day/Night Celestial Arc & Circular Ripple Reveal

@MainActor
enum AppearanceTransitionAnimator {
    private static var pendingOriginScreenPoint: NSPoint?
    private static var activeOverlays: [AppearanceTransitionOverlayView] = []
    private static var cleanupWorkItem: DispatchWorkItem?

    /// Records the screen-space origin (e.g., toolbar sun/moon button click location) for the next theme transition.
    static func setNextOrigin(_ screenPoint: NSPoint?) {
        pendingOriginScreenPoint = screenPoint
    }

    static func clearPendingOrigin() {
        pendingOriginScreenPoint = nil
    }

    /// Runs a circular ripple reveal + dawn/dusk wavefront glow + Sun↔Moon orbital arc (日升月降 / 月落日升)
    /// across visible Finder X windows when switching between Light and Dark mode.
    static func transition(toDark: Bool, applyChanges: () -> Void) {
        let originScreen = pendingOriginScreenPoint
        pendingOriginScreenPoint = nil

        cancelActiveTransitions()

        guard !FinderMotion.shouldReduceMotion else {
            applyChanges()
            return
        }

        let eligibleWindows = NSApp.windows.filter { win in
            win.isVisible
                && !win.isMiniaturized
                && win.alphaValue > 0.05
                && win.styleMask.contains(.titled)
                && win.contentView != nil
                && win.frame.width >= 260
                && win.frame.height >= 180
        }

        guard !eligibleWindows.isEmpty else {
            applyChanges()
            return
        }

        // Choose the primary window for the upper-sky celestial Sun↔Moon arc so multi-window setups stay clean.
        let celestialHostWindow: NSWindow? =
            eligibleWindows.first(where: { $0.isKeyWindow })
            ?? eligibleWindows.first(where: { $0.isMainWindow })
            ?? eligibleWindows.max(by: { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) })

        // 1. Freeze old-theme snapshots BEFORE flipping NSApp.appearance.
        struct PreparedWindow {
            let window: NSWindow
            let contentView: NSView
            let snapshot: CGImage
            let localOrigin: CGPoint
            let showCelestial: Bool
        }

        var prepared: [PreparedWindow] = []
        for win in eligibleWindows {
            guard let contentView = win.contentView else { continue }
            let bounds = contentView.bounds
            guard bounds.width > 1, bounds.height > 1 else { continue }
            guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { continue }
            contentView.cacheDisplay(in: bounds, to: rep)
            guard let cgImage = rep.cgImage else { continue }

            let fallbackOrigin = CGPoint(x: bounds.midX, y: max(bounds.midY, bounds.maxY - 36))
            let localOrigin: CGPoint
            if let screenPt = originScreen {
                let winPt = win.convertPoint(fromScreen: screenPt)
                let viewPt = contentView.convert(winPt, from: nil)
                if bounds.insetBy(dx: -80, dy: -80).contains(viewPt) {
                    localOrigin = CGPoint(
                        x: max(0, min(bounds.width, viewPt.x)),
                        y: max(0, min(bounds.height, viewPt.y))
                    )
                } else {
                    localOrigin = fallbackOrigin
                }
            } else {
                localOrigin = fallbackOrigin
            }

            prepared.append(PreparedWindow(
                window: win,
                contentView: contentView,
                snapshot: cgImage,
                localOrigin: localOrigin,
                showCelestial: (win === celestialHostWindow)
            ))
        }

        guard !prepared.isEmpty else {
            applyChanges()
            return
        }

        // 2. Mount frozen old-theme overlays immediately on top of each window.
        var createdOverlays: [AppearanceTransitionOverlayView] = []
        for item in prepared {
            let overlay = AppearanceTransitionOverlayView(
                frame: item.contentView.bounds,
                snapshot: item.snapshot,
                toDark: toDark,
                origin: item.localOrigin,
                showCelestial: item.showCelestial,
                backingScale: item.window.backingScaleFactor
            )
            overlay.autoresizingMask = [.width, .height]
            item.contentView.addSubview(overlay, positioned: .above, relativeTo: nil)
            createdOverlays.append(overlay)
        }
        activeOverlays = createdOverlays

        // 3. Apply the actual Light/Dark appearance underneath while the old snapshot masks it.
        applyChanges()

        // 4. Kick off the circular ripple expansion + celestial arc animation.
        for overlay in createdOverlays {
            overlay.startAnimation()
        }

        // 5. Tear down overlays cleanly after completion so idle CPU/GPU returns to 0%.
        let work = DispatchWorkItem {
            cancelActiveTransitions()
        }
        cleanupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppearanceTransitionOverlayView.totalDuration + 0.08, execute: work)
    }

    private static func cancelActiveTransitions() {
        cleanupWorkItem?.cancel()
        cleanupWorkItem = nil
        for overlay in activeOverlays {
            overlay.removeFromSuperview()
        }
        activeOverlays.removeAll()
    }
}

private final class AppearanceTransitionOverlayView: NSView {
    static let rippleDuration: CFTimeInterval = 1.15
    static let totalDuration: CFTimeInterval = 1.62

    private let snapshot: CGImage
    private let toDark: Bool
    private let rippleOrigin: CGPoint
    private let showCelestial: Bool
    private let backingScale: CGFloat

    private let revealContainerLayer = CALayer()
    private let oldBackdropLayer = CALayer()
    private let snapshotLayer = CALayer()
    private let holeMaskLayer = CAShapeLayer()
    private let waveRingLayer = CAShapeLayer()
    private let echoRingLayer = CAShapeLayer()

    private var celestialStageLayer: CALayer?

    init(
        frame: NSRect,
        snapshot: CGImage,
        toDark: Bool,
        origin: CGPoint,
        showCelestial: Bool,
        backingScale: CGFloat
    ) {
        self.snapshot = snapshot
        self.toDark = toDark
        self.rippleOrigin = origin
        self.showCelestial = showCelestial
        self.backingScale = max(1.0, backingScale)
        super.init(frame: frame)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func setupLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = true

        let wasDark = !toDark
        oldBackdropLayer.frame = bounds
        oldBackdropLayer.backgroundColor = (wasDark
            ? NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.96)
            : NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.97, alpha: 0.96)).cgColor

        snapshotLayer.frame = bounds
        snapshotLayer.contents = snapshot
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.contentsScale = backingScale

        revealContainerLayer.frame = bounds
        revealContainerLayer.addSublayer(oldBackdropLayer)
        revealContainerLayer.addSublayer(snapshotLayer)

        holeMaskLayer.frame = bounds
        holeMaskLayer.fillRule = .evenOdd
        holeMaskLayer.fillColor = NSColor.black.cgColor
        holeMaskLayer.path = makeHolePath(radius: 2.0)
        revealContainerLayer.mask = holeMaskLayer

        root.addSublayer(revealContainerLayer)

        // Dawn (warm golden-amber) vs Dusk (cool twilight indigo-violet) wavefront rings.
        let primaryColor: NSColor = toDark
            ? NSColor(calibratedRed: 0.50, green: 0.60, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.26, alpha: 1.0)
        let glowColor: NSColor = toDark
            ? NSColor(calibratedRed: 0.68, green: 0.56, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.89, blue: 0.52, alpha: 1.0)

        waveRingLayer.frame = bounds
        waveRingLayer.fillColor = nil
        waveRingLayer.strokeColor = primaryColor.withAlphaComponent(0.92).cgColor
        waveRingLayer.lineWidth = 6.5
        waveRingLayer.shadowColor = glowColor.cgColor
        waveRingLayer.shadowRadius = 20
        waveRingLayer.shadowOpacity = 0.92
        waveRingLayer.shadowOffset = .zero
        waveRingLayer.opacity = 0
        waveRingLayer.path = makeCirclePath(radius: 2.0)
        root.addSublayer(waveRingLayer)

        echoRingLayer.frame = bounds
        echoRingLayer.fillColor = nil
        echoRingLayer.strokeColor = glowColor.withAlphaComponent(0.68).cgColor
        echoRingLayer.lineWidth = 3.0
        echoRingLayer.shadowColor = glowColor.cgColor
        echoRingLayer.shadowRadius = 10
        echoRingLayer.shadowOpacity = 0.65
        echoRingLayer.shadowOffset = .zero
        echoRingLayer.opacity = 0
        echoRingLayer.path = makeCirclePath(radius: 2.0)
        root.addSublayer(echoRingLayer)

        if showCelestial {
            setupCelestialStage(in: root)
        }
    }

    func startAnimation() {
        let now = CACurrentMediaTime()
        let maxRadius = farthestCornerDistance(from: rippleOrigin, in: bounds) + 56.0
        // Smooth, unhurried liquid expansion curve so the ripple visibly sweeps across the workspace.
        let rippleCurve = CAMediaTimingFunction(controlPoints: 0.26, 0.84, 0.34, 1.0)

        // 1. Expanding circular hole mask revealing the new theme underneath.
        let startHole = makeHolePath(radius: 2.0)
        let endHole = makeHolePath(radius: maxRadius)

        let holeAnim = CABasicAnimation(keyPath: "path")
        holeAnim.fromValue = startHole
        holeAnim.toValue = endHole
        holeAnim.duration = Self.rippleDuration
        holeAnim.timingFunction = rippleCurve
        holeAnim.fillMode = .forwards
        holeAnim.isRemovedOnCompletion = false
        holeMaskLayer.add(holeAnim, forKey: "appearance.rippleHole")

        // 2. Primary glowing wavefront ring expanding in lockstep.
        let startCircle = makeCirclePath(radius: 2.0)
        let endCircle = makeCirclePath(radius: maxRadius)

        let ringPath = CABasicAnimation(keyPath: "path")
        ringPath.fromValue = startCircle
        ringPath.toValue = endCircle

        let ringWidth = CABasicAnimation(keyPath: "lineWidth")
        ringWidth.fromValue = 8.5
        ringWidth.toValue = 1.8

        let ringOpacity = CAKeyframeAnimation(keyPath: "opacity")
        ringOpacity.values = [0.0, 0.96, 0.82, 0.0]
        ringOpacity.keyTimes = [0.0, 0.14, 0.72, 1.0]

        let ringGroup = CAAnimationGroup()
        ringGroup.animations = [ringPath, ringWidth, ringOpacity]
        ringGroup.duration = Self.rippleDuration
        ringGroup.timingFunction = rippleCurve
        ringGroup.fillMode = .forwards
        ringGroup.isRemovedOnCompletion = false
        waveRingLayer.add(ringGroup, forKey: "appearance.waveRing")

        // 3. Soft trailing echo ripple ring.
        let echoPath = CABasicAnimation(keyPath: "path")
        echoPath.fromValue = startCircle
        echoPath.toValue = endCircle

        let echoWidth = CABasicAnimation(keyPath: "lineWidth")
        echoWidth.fromValue = 3.4
        echoWidth.toValue = 0.8

        let echoOpacity = CAKeyframeAnimation(keyPath: "opacity")
        echoOpacity.values = [0.0, 0.58, 0.32, 0.0]
        echoOpacity.keyTimes = [0.0, 0.18, 0.68, 1.0]

        let echoGroup = CAAnimationGroup()
        echoGroup.animations = [echoPath, echoWidth, echoOpacity]
        echoGroup.beginTime = now + 0.10
        echoGroup.duration = Self.rippleDuration * 0.96
        echoGroup.timingFunction = rippleCurve
        echoGroup.fillMode = .backwards
        echoGroup.isRemovedOnCompletion = true
        echoRingLayer.add(echoGroup, forKey: "appearance.echoRing")

        // 4. Prominent Sun↔Moon celestial orbital animation (日升月降 / 月落日升).
        if showCelestial {
            animateCelestialStage(startTime: now)
        }
    }

    // MARK: - Celestial Stage (日升月降 / 月落日升)

    private func setupCelestialStage(in root: CALayer) {
        // Logical 400×184 sky stage scaled responsively for smaller windows and placed in the focal upper-center.
        let logicalSize = CGSize(width: 400, height: 184)
        let scaleFactor = min(1.0, max(0.65, min(bounds.width * 0.76 / logicalSize.width, bounds.height * 0.42 / logicalSize.height)))

        let stage = CALayer()
        stage.bounds = CGRect(origin: .zero, size: logicalSize)
        stage.position = CGPoint(x: bounds.midX, y: bounds.height * 0.58)
        stage.transform = CATransform3DMakeScale(scaleFactor, scaleFactor, 1.0)
        stage.masksToBounds = false
        root.addSublayer(stage)
        celestialStageLayer = stage

        // Deeply feathered atmospheric sky aura (high contrast behind Sun/Moon, zero hard card edges).
        let skyAura = CAGradientLayer()
        skyAura.type = .radial
        skyAura.frame = CGRect(x: -44, y: -34, width: logicalSize.width + 88, height: logicalSize.height + 68)
        skyAura.startPoint = CGPoint(x: 0.5, y: 0.52)
        skyAura.endPoint = CGPoint(x: 1.0, y: 1.0)
        skyAura.locations = [0.0, 0.42, 0.74, 1.0]
        if toDark {
            skyAura.colors = [
                NSColor(calibratedRed: 0.07, green: 0.10, blue: 0.28, alpha: 0.80).cgColor,
                NSColor(calibratedRed: 0.16, green: 0.21, blue: 0.48, alpha: 0.52).cgColor,
                NSColor(calibratedRed: 0.26, green: 0.24, blue: 0.58, alpha: 0.18).cgColor,
                NSColor.clear.cgColor
            ]
        } else {
            skyAura.colors = [
                NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.24, alpha: 0.68).cgColor,
                NSColor(calibratedRed: 1.0, green: 0.58, blue: 0.20, alpha: 0.36).cgColor,
                NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.46, alpha: 0.12).cgColor,
                NSColor.clear.cgColor
            ]
        }
        skyAura.opacity = 0
        skyAura.name = "celestialGlow"
        stage.addSublayer(skyAura)

        // Soft glowing horizon line beneath the orbital arc.
        let horizonLine = CAGradientLayer()
        horizonLine.frame = CGRect(x: 34, y: 31, width: 332, height: 1.5)
        horizonLine.startPoint = CGPoint(x: 0.0, y: 0.5)
        horizonLine.endPoint = CGPoint(x: 1.0, y: 0.5)
        horizonLine.locations = [0.0, 0.22, 0.5, 0.78, 1.0]
        let horizonColor: NSColor = toDark
            ? NSColor(calibratedRed: 0.66, green: 0.76, blue: 1.0, alpha: 0.55)
            : NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.56, alpha: 0.65)
        horizonLine.colors = [
            NSColor.clear.cgColor,
            horizonColor.withAlphaComponent(0.35).cgColor,
            horizonColor.cgColor,
            horizonColor.withAlphaComponent(0.35).cgColor,
            NSColor.clear.cgColor
        ]
        horizonLine.opacity = 0
        horizonLine.name = "celestialHorizon"
        stage.addSublayer(horizonLine)

        // Luminous curved orbital track across the sky.
        let arcTrack = CAShapeLayer()
        let arcPath = CGMutablePath()
        arcPath.move(to: CGPoint(x: 56, y: 32))
        arcPath.addQuadCurve(to: CGPoint(x: 344, y: 32), control: CGPoint(x: 200, y: 178))
        arcTrack.path = arcPath
        arcTrack.fillColor = nil
        arcTrack.strokeColor = (toDark
            ? NSColor(calibratedRed: 0.74, green: 0.82, blue: 1.0, alpha: 0.48)
            : NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.55, alpha: 0.58)).cgColor
        arcTrack.lineWidth = 1.8
        arcTrack.lineDashPattern = [4, 5]
        arcTrack.shadowColor = (toDark
            ? NSColor(calibratedRed: 0.55, green: 0.70, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.26, alpha: 1.0)).cgColor
        arcTrack.shadowRadius = 6
        arcTrack.shadowOpacity = 0.75
        arcTrack.shadowOffset = .zero
        arcTrack.opacity = 0
        arcTrack.name = "celestialArcTrack"
        stage.addSublayer(arcTrack)

        // Outgoing celestial icon (Sun when switching to Dark; Moon when switching to Light).
        let outgoingColor = toDark
            ? NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.24, alpha: 1.0)
            : NSColor(calibratedRed: 0.86, green: 0.91, blue: 1.0, alpha: 1.0)
        let outgoingGlow = toDark
            ? NSColor(calibratedRed: 1.0, green: 0.64, blue: 0.14, alpha: 1.0)
            : NSColor(calibratedRed: 0.58, green: 0.72, blue: 1.0, alpha: 1.0)
        let outgoingSymbol = toDark ? "sun.max.fill" : "moon.stars.fill"
        let outgoingLayer = makeCelestialIconLayer(
            symbolName: outgoingSymbol,
            tint: outgoingColor,
            glowColor: outgoingGlow,
            size: 64
        )
        outgoingLayer.position = CGPoint(x: 200, y: 112)
        outgoingLayer.name = "celestialOutgoing"
        stage.addSublayer(outgoingLayer)

        // Incoming celestial icon (Moon when switching to Dark; Sun when switching to Light).
        let incomingColor = toDark
            ? NSColor(calibratedRed: 0.92, green: 0.95, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.30, alpha: 1.0)
        let incomingGlow = toDark
            ? NSColor(calibratedRed: 0.54, green: 0.68, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.16, alpha: 1.0)
        let incomingSymbol = toDark ? "moon.stars.fill" : "sun.max.fill"
        let incomingLayer = makeCelestialIconLayer(
            symbolName: incomingSymbol,
            tint: incomingColor,
            glowColor: incomingGlow,
            size: 76
        )
        incomingLayer.position = CGPoint(x: 344, y: 32)
        incomingLayer.opacity = 0
        incomingLayer.name = "celestialIncoming"
        stage.addSublayer(incomingLayer)

        if toDark {
            // Lunar halo ring pulsing around the moon at zenith.
            let lunarHalo = CAShapeLayer()
            lunarHalo.bounds = CGRect(x: 0, y: 0, width: 140, height: 140)
            lunarHalo.position = CGPoint(x: 200, y: 112)
            lunarHalo.fillColor = nil
            lunarHalo.strokeColor = NSColor(calibratedRed: 0.72, green: 0.82, blue: 1.0, alpha: 0.82).cgColor
            lunarHalo.lineWidth = 2.4
            lunarHalo.shadowColor = NSColor(calibratedRed: 0.52, green: 0.68, blue: 1.0, alpha: 1.0).cgColor
            lunarHalo.shadowRadius = 14
            lunarHalo.shadowOpacity = 0.9
            lunarHalo.shadowOffset = .zero
            lunarHalo.path = CGPath(ellipseIn: CGRect(x: 42, y: 42, width: 56, height: 56), transform: nil)
            lunarHalo.opacity = 0
            lunarHalo.name = "celestialLunarHalo"
            stage.addSublayer(lunarHalo)

            // 9 twinkling stars scattered across the upper night sky.
            let starPoints: [(CGPoint, CGFloat, Bool)] = [
                (CGPoint(x: 86, y: 118), 5.0, true),
                (CGPoint(x: 118, y: 148), 3.6, false),
                (CGPoint(x: 146, y: 128), 6.2, true),
                (CGPoint(x: 172, y: 164), 3.2, false),
                (CGPoint(x: 238, y: 162), 5.6, true),
                (CGPoint(x: 266, y: 138), 3.8, false),
                (CGPoint(x: 294, y: 152), 6.0, true),
                (CGPoint(x: 318, y: 116), 3.6, false),
                (CGPoint(x: 102, y: 88), 3.2, false),
            ]
            for (idx, (pt, sz, isSparkle)) in starPoints.enumerated() {
                let star: CALayer
                if isSparkle {
                    let s = CAShapeLayer()
                    s.bounds = CGRect(x: 0, y: 0, width: sz * 2.2, height: sz * 2.2)
                    s.path = makeSparklePath(radius: sz * 1.1)
                    s.fillColor = NSColor(calibratedRed: 0.94, green: 0.97, blue: 1.0, alpha: 1.0).cgColor
                    star = s
                } else {
                    let dot = CALayer()
                    dot.bounds = CGRect(x: 0, y: 0, width: sz, height: sz)
                    dot.cornerRadius = sz * 0.5
                    dot.backgroundColor = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: 1.0).cgColor
                    star = dot
                }
                star.position = pt
                star.shadowColor = NSColor(calibratedRed: 0.62, green: 0.78, blue: 1.0, alpha: 1.0).cgColor
                star.shadowRadius = 6
                star.shadowOpacity = 0.95
                star.shadowOffset = .zero
                star.opacity = 0
                star.name = "celestialStar_\(idx)"
                stage.addSublayer(star)
            }
        } else {
            // Rotating subtle golden sunbeam rays behind the rising sun at zenith.
            let rays = CAShapeLayer()
            rays.bounds = CGRect(x: 0, y: 0, width: 170, height: 170)
            rays.position = CGPoint(x: 200, y: 112)
            let rayPath = CGMutablePath()
            let rayCount = 12
            for i in 0..<rayCount {
                let angle = CGFloat(i) * (.pi * 2.0 / CGFloat(rayCount))
                let innerR: CGFloat = 40
                let outerR: CGFloat = (i % 2 == 0) ? 74 : 58
                rayPath.move(to: CGPoint(x: 85 + cos(angle) * innerR, y: 85 + sin(angle) * innerR))
                rayPath.addLine(to: CGPoint(x: 85 + cos(angle) * outerR, y: 85 + sin(angle) * outerR))
            }
            rays.path = rayPath
            rays.strokeColor = NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.44, alpha: 0.78).cgColor
            rays.lineWidth = 2.4
            rays.lineCap = .round
            rays.shadowColor = NSColor(calibratedRed: 1.0, green: 0.76, blue: 0.22, alpha: 1.0).cgColor
            rays.shadowRadius = 10
            rays.shadowOpacity = 0.85
            rays.shadowOffset = .zero
            rays.opacity = 0
            rays.name = "celestialSunRays"
            stage.insertSublayer(rays, below: incomingLayer)

            // Dual golden sunrise halo rings blooming from zenith.
            for idx in 0..<2 {
                let halo = CAShapeLayer()
                halo.bounds = CGRect(x: 0, y: 0, width: 140, height: 140)
                halo.position = CGPoint(x: 200, y: 112)
                halo.fillColor = nil
                halo.strokeColor = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.34, alpha: idx == 0 ? 0.90 : 0.65).cgColor
                halo.lineWidth = idx == 0 ? 3.0 : 2.0
                halo.shadowColor = NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.45, alpha: 1.0).cgColor
                halo.shadowRadius = 14
                halo.shadowOpacity = 0.88
                halo.shadowOffset = .zero
                halo.path = CGPath(ellipseIn: CGRect(x: 42, y: 42, width: 56, height: 56), transform: nil)
                halo.opacity = 0
                halo.name = "celestialSunHalo_\(idx)"
                stage.addSublayer(halo)
            }
        }
    }

    private func animateCelestialStage(startTime now: CFTimeInterval) {
        guard let stage = celestialStageLayer else { return }
        let easeOut = CAMediaTimingFunction(controlPoints: 0.24, 0.92, 0.34, 1.0)
        let easeInOut = FinderMotion.Timing.easeInEaseOut

        // Atmospheric sky aura + horizon + curved orbital track fade in smoothly, hold, then dissolve.
        if let glow = stage.sublayers?.first(where: { $0.name == "celestialGlow" }) {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 1.0, 0.96, 0.0]
            fade.keyTimes = [0.0, 0.20, 0.72, 1.0]
            fade.duration = Self.totalDuration
            glow.add(fade, forKey: "celestial.glowFade")
        }
        if let horizon = stage.sublayers?.first(where: { $0.name == "celestialHorizon" }) {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.92, 0.80, 0.0]
            fade.keyTimes = [0.0, 0.18, 0.68, 1.0]
            fade.duration = Self.totalDuration * 0.95
            horizon.add(fade, forKey: "celestial.horizonFade")
        }
        if let track = stage.sublayers?.first(where: { $0.name == "celestialArcTrack" }) {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.90, 0.75, 0.0]
            fade.keyTimes = [0.0, 0.18, 0.66, 1.0]
            fade.duration = Self.totalDuration * 0.94
            track.add(fade, forKey: "celestial.trackFade")
        }

        // Outgoing body sets along the left arc: Zenith (200, 112) -> Left Horizon (56, 32).
        if let outgoing = stage.sublayers?.first(where: { $0.name == "celestialOutgoing" }) {
            let setPath = CGMutablePath()
            setPath.move(to: CGPoint(x: 200, y: 112))
            setPath.addQuadCurve(to: CGPoint(x: 56, y: 32), control: CGPoint(x: 108, y: 108))

            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = setPath

            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 1.0
            scale.toValue = 0.40

            let rotate = CABasicAnimation(keyPath: "transform.rotation.z")
            rotate.fromValue = 0.0
            rotate.toValue = -0.88

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.98, 0.85, 0.0]
            opacity.keyTimes = [0.0, 0.58, 1.0]

            let group = CAAnimationGroup()
            group.animations = [move, scale, rotate, opacity]
            group.duration = 0.82
            group.timingFunction = easeInOut
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            outgoing.add(group, forKey: "celestial.set")
        }

        // Incoming body rises along the right arc: Right Horizon (344, 32) -> Zenith (200, 112).
        if let incoming = stage.sublayers?.first(where: { $0.name == "celestialIncoming" }) {
            let riseDelay: CFTimeInterval = 0.14
            let lifeDuration = Self.totalDuration - riseDelay

            let risePath = CGMutablePath()
            risePath.move(to: CGPoint(x: 344, y: 32))
            risePath.addQuadCurve(to: CGPoint(x: 200, y: 112), control: CGPoint(x: 292, y: 108))

            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = risePath
            move.duration = 0.88
            move.timingFunction = easeOut

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.40, 1.18, 1.04, 0.96]
            scale.keyTimes = [0.0, 0.58, 0.78, 1.0]
            scale.duration = lifeDuration
            scale.timingFunction = easeOut

            let rotate = CABasicAnimation(keyPath: "transform.rotation.z")
            rotate.fromValue = toDark ? 0.65 : -0.80
            rotate.toValue = 0.0
            rotate.duration = 0.92
            rotate.timingFunction = easeOut

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.20, 0.76, 1.0]
            opacity.duration = lifeDuration

            let group = CAAnimationGroup()
            group.animations = [move, scale, rotate, opacity]
            group.beginTime = now + riseDelay
            group.duration = lifeDuration
            group.fillMode = .backwards
            group.isRemovedOnCompletion = true

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            incoming.position = CGPoint(x: 200, y: 112)
            CATransaction.commit()

            incoming.add(group, forKey: "celestial.rise")
        }

        if toDark {
            // Lunar halo ring blooming as the moon reaches zenith.
            if let lunarHalo = stage.sublayers?.first(where: { $0.name == "celestialLunarHalo" }) {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 0.72
                scale.toValue = 2.15

                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = [0.0, 0.76, 0.0]
                opacity.keyTimes = [0.0, 0.28, 1.0]

                let group = CAAnimationGroup()
                group.animations = [scale, opacity]
                group.beginTime = now + 0.68
                group.duration = 0.82
                group.timingFunction = easeOut
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                lunarHalo.add(group, forKey: "celestial.lunarHalo")
            }

            // 9 staggered twinkling stars during moonrise.
            for idx in 0..<9 {
                guard let star = stage.sublayers?.first(where: { $0.name == "celestialStar_\(idx)" }) else { continue }
                let delay = 0.30 + Double(idx) * 0.06
                let dur = max(0.55, Self.totalDuration - delay)

                let twinkleOpacity = CAKeyframeAnimation(keyPath: "opacity")
                twinkleOpacity.values = [0.0, 1.0, 0.40, 1.0, 0.0]
                twinkleOpacity.keyTimes = [0.0, 0.24, 0.50, 0.74, 1.0]

                let twinkleScale = CAKeyframeAnimation(keyPath: "transform.scale")
                twinkleScale.values = [0.2, 1.30, 0.82, 1.15, 0.35]
                twinkleScale.keyTimes = [0.0, 0.24, 0.50, 0.74, 1.0]

                let group = CAAnimationGroup()
                group.animations = [twinkleOpacity, twinkleScale]
                group.beginTime = now + delay
                group.duration = dur
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                star.add(group, forKey: "celestial.twinkle")
            }
        } else {
            // Rotating golden sunbeams blooming at zenith.
            if let rays = stage.sublayers?.first(where: { $0.name == "celestialSunRays" }) {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 0.55
                scale.toValue = 1.28

                let rot = CABasicAnimation(keyPath: "transform.rotation.z")
                rot.fromValue = 0.0
                rot.toValue = 0.55

                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = [0.0, 0.90, 0.75, 0.0]
                opacity.keyTimes = [0.0, 0.24, 0.66, 1.0]

                let group = CAAnimationGroup()
                group.animations = [scale, rot, opacity]
                group.beginTime = now + 0.56
                group.duration = 0.98
                group.timingFunction = easeOut
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                rays.add(group, forKey: "celestial.sunRays")
            }

            // Dual golden sunburst halo rings blooming when the sun reaches zenith.
            for idx in 0..<2 {
                guard let halo = stage.sublayers?.first(where: { $0.name == "celestialSunHalo_\(idx)" }) else { continue }
                let haloScale = CABasicAnimation(keyPath: "transform.scale")
                haloScale.fromValue = 0.65
                haloScale.toValue = idx == 0 ? 2.45 : 2.95

                let haloOpacity = CAKeyframeAnimation(keyPath: "opacity")
                haloOpacity.values = [0.0, idx == 0 ? 0.84 : 0.62, 0.0]
                haloOpacity.keyTimes = [0.0, 0.26, 1.0]

                let group = CAAnimationGroup()
                group.animations = [haloScale, haloOpacity]
                group.beginTime = now + 0.64 + Double(idx) * 0.14
                group.duration = 0.78
                group.timingFunction = easeOut
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                halo.add(group, forKey: "celestial.sunHalo")
            }
        }
    }

    private func makeSparklePath(radius r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let c = CGPoint(x: r, y: r)
        let inner = r * 0.24
        p.move(to: CGPoint(x: c.x, y: c.y + r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + inner, y: c.y + inner))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + inner, y: c.y - inner))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - inner, y: c.y - inner))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - inner, y: c.y + inner))
        p.closeSubpath()
        return p
    }

    private func makeCelestialIconLayer(symbolName: String, tint: NSColor, glowColor: NSColor, size: CGFloat) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        layer.contentsScale = backingScale
        layer.contentsGravity = .resizeAspect
        layer.contents = renderSymbolCGImage(symbolName: symbolName, tint: tint, pointSize: size * 0.82)
        layer.shadowColor = glowColor.cgColor
        layer.shadowRadius = 18
        layer.shadowOpacity = 0.95
        layer.shadowOffset = .zero
        return layer
    }

    private func renderSymbolCGImage(symbolName: String, tint: NSColor, pointSize: CGFloat) -> CGImage? {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        let configured = base.withSymbolConfiguration(config) ?? base
        let dim = ceil(pointSize * 1.45)
        let pixelDim = Int(ceil(dim * backingScale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelDim,
            pixelsHigh: pixelDim,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: dim, height: dim)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            let symSize = configured.size
            let drawRect = NSRect(
                x: (dim - symSize.width) * 0.5,
                y: (dim - symSize.height) * 0.5,
                width: symSize.width,
                height: symSize.height
            )
            configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            tint.setFill()
            NSRect(x: 0, y: 0, width: dim, height: dim).fill(using: .sourceAtop)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    // MARK: - Geometry Helpers

    private func makeHolePath(radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addEllipse(in: CGRect(
            x: rippleOrigin.x - radius,
            y: rippleOrigin.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        return path
    }

    private func makeCirclePath(radius: CGFloat) -> CGPath {
        CGPath(
            ellipseIn: CGRect(
                x: rippleOrigin.x - radius,
                y: rippleOrigin.y - radius,
                width: radius * 2,
                height: radius * 2
            ),
            transform: nil
        )
    }

    private func farthestCornerDistance(from pt: CGPoint, in rect: CGRect) -> CGFloat {
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
        ]
        var maxDist: CGFloat = 0
        for c in corners {
            let dx = c.x - pt.x
            let dy = c.y - pt.y
            maxDist = max(maxDist, hypot(dx, dy))
        }
        return maxDist
    }
}

import AppKit
import QuartzCore

// MARK: - FinderMotion: Unified Motion Tokens, Spring Physics, Stagger & Semantic Micro-Animations

enum FinderMotion {
    /// Unified animation duration tokens across the app.
    enum Duration {
        /// Crisp micro-fade / morph menu open & close (0.14s).
        static let fast: CFTimeInterval = 0.14
        /// Floating HUD / quick panel fade-in (0.16s).
        static let quick: CFTimeInterval = 0.16
        /// Standard UI tint, stagger fade, and hover transitions (0.18s).
        static let standard: CFTimeInterval = 0.18
        /// Panel exit / medium transition (0.20s).
        static let medium: CFTimeInterval = 0.20
        /// Progress bar layout / soft toast fade-out (0.22s).
        static let exit: CFTimeInterval = 0.22
        /// Expressive pill squash-stretch / wiggle / glint release (0.28s).
        static let smooth: CFTimeInterval = 0.28
    }

    /// Unified Core Animation timing curves across the app.
    enum Timing {
        static var easeOut: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeOut) }
        static var easeIn: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeIn) }
        static var easeInEaseOut: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeInEaseOut) }
        /// Signature exponential deceleration curve used for Liquid Glass glides, reveals, and sweeps.
        static var easeOutExpo: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0) }
        /// Crisp accelerating exit curve for dismissing floating panels and morph menus.
        static var exitAccelerate: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0) }
        /// Smooth standard cubic ease for border/focus transitions.
        static var smoothEase: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1.0) }
        /// Symmetric ease-in-out sweep for indeterminate progress bands.
        static var gentleSweep: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.42, 0.0, 0.58, 1.0) }
    }

    enum SpringPreset {
        /// Fast, crisp UI control response (panels, switches, pills).
        case snappy
        /// Tab/segment active indicator FLIP glide.
        case indicator
        /// Micro tactile press / icon pop.
        case micro
        /// Soft drawer/sheet entrance.
        case gentle
        /// Expressive badge / confirmation bounce.
        case bouncy
        /// 临界阻尼退场预设（ζ = 1.0），用于控制中心与灵动岛收起，做到干脆利落且零过冲回弹。
        case retreat

        var stiffness: CGFloat {
            switch self {
            case .snappy: return 420
            case .indicator: return 380
            case .micro: return 540
            case .gentle: return 260
            case .bouncy: return 340
            case .retreat: return 360
            }
        }

        var damping: CGFloat {
            switch self {
            case .snappy: return 32
            case .indicator: return 30
            case .micro: return 28
            case .gentle: return 28
            case .bouncy: return 19
            case .retreat: return 2 * sqrt(stiffness * mass)
            }
        }

        var mass: CGFloat {
            switch self {
            case .snappy: return 1.0
            case .indicator: return 0.95
            case .micro: return 0.8
            case .gentle: return 1.05
            case .bouncy: return 0.95
            case .retreat: return 1.0
            }
        }
    }

    enum SymbolFeedback {
        case bounce
        case pulse
        case pop
        case wiggle
    }

    static var shouldReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func makeSpring(
        keyPath: String,
        preset: SpringPreset = .snappy,
        from: Any? = nil,
        to: Any? = nil,
        initialVelocity: CGFloat = 0
    ) -> CASpringAnimation {
        let anim = CASpringAnimation(keyPath: keyPath)
        anim.stiffness = preset.stiffness
        anim.damping = preset.damping
        anim.mass = preset.mass
        anim.initialVelocity = initialVelocity
        anim.fromValue = from
        anim.toValue = to
        anim.duration = anim.settlingDuration
        anim.isRemovedOnCompletion = true
        return anim
    }

    /// Subtle tactile press-down scale (1.0 -> 0.965) anchored around layer center.
    static func animatePressDown(_ view: NSView, scale: CGFloat = 0.965) {
        guard !shouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let target = centeredScaleTransform(for: layer.bounds, scale: scale)
        let anim = makeSpring(
            keyPath: "transform",
            preset: .micro,
            from: layer.presentation()?.transform ?? layer.transform,
            to: target
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        layer.add(anim, forKey: "finderMotion.press")
    }

    /// Releases tactile press back to identity with spring bounce.
    static func animatePressUp(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        if shouldReduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
            return
        }
        let anim = makeSpring(
            keyPath: "transform",
            preset: .micro,
            from: layer.presentation()?.transform ?? layer.transform,
            to: CATransform3DIdentity
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
        layer.add(anim, forKey: "finderMotion.press")
    }

    /// Quick tactile pulse (scale down slightly then spring back) for click feedback.
    static func animateTapPop(_ view: NSView, scale: CGFloat = 0.92) {
        guard !shouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let start = centeredScaleTransform(for: layer.bounds, scale: scale)
        let anim = makeSpring(
            keyPath: "transform",
            preset: .bouncy,
            from: start,
            to: CATransform3DIdentity
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
        layer.add(anim, forKey: "finderMotion.tapPop")
    }

    /// Subtle spring hover-lift translation along Y for interactive Liquid Glass cards.
    /// Inherits in-flight position and velocity on rapid hover enter/exit reversals.
    @MainActor
    static func animateHoverLift(
        _ view: NSView,
        hovering: Bool,
        offsetY: CGFloat = 2.0,
        animated: Bool = true,
        animationKey: String = "finderMotion.hoverLift"
    ) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let targetY: CGFloat = hovering ? offsetY : 0
        let targetTransform = hovering ? CATransform3DMakeTranslation(0, offsetY, 0) : CATransform3DIdentity
        if animated && !shouldReduceMotion {
            let fallbackFrom = layer.presentation()?.transform.m42 ?? layer.transform.m42
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = targetTransform
            CATransaction.commit()
            ContinuousSpringEngine.shared.animateScalar(
                layer: layer,
                keyPath: "transform.translation.y",
                fallbackFrom: fallbackFrom,
                to: targetY,
                preset: .snappy,
                animationKey: animationKey
            )
            return
        }
        ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: "transform.translation.y")
        layer.removeAnimation(forKey: animationKey)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = targetTransform
        CATransaction.commit()
    }

    /// Animates a 1D Core Animation scalar keyPath with continuous position & velocity inheritance.
    @MainActor
    static func animateSpringScalar(
        layer: CALayer,
        keyPath: String,
        fallbackFrom: CGFloat,
        to target: CGFloat,
        preset: SpringPreset = .snappy,
        animationKey: String,
        extraInitialVelocity: CGFloat = 0
    ) {
        guard !shouldReduceMotion else {
            ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: keyPath)
            layer.removeAnimation(forKey: animationKey)
            return
        }
        ContinuousSpringEngine.shared.animateScalar(
            layer: layer,
            keyPath: keyPath,
            fallbackFrom: fallbackFrom,
            to: target,
            preset: preset,
            animationKey: animationKey,
            extraInitialVelocity: extraInitialVelocity
        )
    }

    /// Animates a 1D Core Animation scalar keyPath with custom spring stiffness/damping/mass
    /// and continuous position & velocity inheritance.
    @MainActor
    static func animateSpringScalar(
        layer: CALayer,
        keyPath: String,
        fallbackFrom: CGFloat,
        to target: CGFloat,
        stiffness: CGFloat,
        damping: CGFloat,
        mass: CGFloat,
        animationKey: String,
        extraInitialVelocity: CGFloat = 0
    ) {
        guard !shouldReduceMotion else {
            ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: keyPath)
            layer.removeAnimation(forKey: animationKey)
            return
        }
        ContinuousSpringEngine.shared.animateScalar(
            layer: layer,
            keyPath: keyPath,
            fallbackFrom: fallbackFrom,
            to: target,
            stiffness: stiffness,
            damping: damping,
            mass: mass,
            animationKey: animationKey,
            extraInitialVelocity: extraInitialVelocity
        )
    }

    /// Animates a layer's `position` (`position.x` & `position.y`) with per-axis velocity inheritance.
    @MainActor
    static func animateSpringPoint(
        layer: CALayer,
        fallbackFrom: CGPoint,
        to target: CGPoint,
        preset: SpringPreset = .snappy,
        animationKeyPrefix: String,
        durationLimit: CFTimeInterval? = nil,
        preferFallbackFrom: Bool = false
    ) {
        guard !shouldReduceMotion else {
            ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: "position.x")
            ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: "position.y")
            layer.removeAnimation(forKey: "\(animationKeyPrefix).x")
            layer.removeAnimation(forKey: "\(animationKeyPrefix).y")
            return
        }
        ContinuousSpringEngine.shared.animateScalar(
            layer: layer,
            keyPath: "position.x",
            fallbackFrom: fallbackFrom.x,
            to: target.x,
            preset: preset,
            animationKey: "\(animationKeyPrefix).x",
            durationLimit: durationLimit, preferFallbackFrom: preferFallbackFrom
        )
        ContinuousSpringEngine.shared.animateScalar(
            layer: layer,
            keyPath: "position.y",
            fallbackFrom: fallbackFrom.y,
            to: target.y,
            preset: preset,
            animationKey: "\(animationKeyPrefix).y",
            durationLimit: durationLimit, preferFallbackFrom: preferFallbackFrom
        )
    }

    /// Animates a layer's `bounds.size` (`width` & `height`) with per-axis velocity inheritance.
    @MainActor
    static func animateSpringSize(
        layer: CALayer,
        fallbackFrom: CGSize,
        to target: CGSize,
        preset: SpringPreset = .snappy,
        animationKeyPrefix: String,
        durationLimit: CFTimeInterval? = nil,
        preferFallbackFrom: Bool = false
    ) {
        guard !shouldReduceMotion else {
            ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: "bounds.size.width")
            ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: "bounds.size.height")
            layer.removeAnimation(forKey: "\(animationKeyPrefix).w")
            layer.removeAnimation(forKey: "\(animationKeyPrefix).h")
            return
        }
        ContinuousSpringEngine.shared.animateScalar(
            layer: layer,
            keyPath: "bounds.size.width",
            fallbackFrom: fallbackFrom.width,
            to: target.width,
            preset: preset,
            animationKey: "\(animationKeyPrefix).w",
            durationLimit: durationLimit, preferFallbackFrom: preferFallbackFrom
        )
        ContinuousSpringEngine.shared.animateScalar(
            layer: layer,
            keyPath: "bounds.size.height",
            fallbackFrom: fallbackFrom.height,
            to: target.height,
            preset: preset,
            animationKey: "\(animationKeyPrefix).h",
            durationLimit: durationLimit, preferFallbackFrom: preferFallbackFrom
        )
    }

    /// Clears tracked analytical spring states for a layer (e.g. on abrupt reset/orderOut).
    @MainActor
    static func clearSpringTracks(for layer: CALayer) {
        ContinuousSpringEngine.shared.clearTracks(for: layer)
    }

    /// Subtle horizontal stretch / vertical squash morph for a gliding Liquid Glass pill indicator.
    static func animateIndicatorSquashStretch(_ view: NSView) {
        guard !shouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let timing = Timing.easeOutExpo

        let stretchX = CAKeyframeAnimation(keyPath: "transform.scale.x")
        stretchX.values = [1.0, 1.045, 0.992, 1.0]
        stretchX.keyTimes = [0.0, 0.28, 0.70, 1.0]
        stretchX.duration = Duration.smooth
        stretchX.timingFunction = timing
        layer.add(stretchX, forKey: "finderMotion.pillStretchX")

        let squashY = CAKeyframeAnimation(keyPath: "transform.scale.y")
        squashY.values = [1.0, 0.955, 1.01, 1.0]
        squashY.keyTimes = [0.0, 0.28, 0.70, 1.0]
        squashY.duration = Duration.smooth
        squashY.timingFunction = timing
        layer.add(squashY, forKey: "finderMotion.pillSquashY")
    }

    /// Smooth continuous-physics spring FLIP transition for an indicator view moving from `oldFrame` to `newFrame`.
    /// Inherits both in-flight position AND velocity per axis via `ContinuousSpringEngine` so rapid
    /// reversals turn smoothly without pausing or snapping.
    @MainActor
    static func animateIndicatorFrame(
        _ view: NSView,
        from oldFrame: NSRect,
        to newFrame: NSRect,
        preset: SpringPreset = .indicator,
        onLayout: (() -> Void)? = nil
    ) {
        view.wantsLayer = true
        guard let layer = view.layer, !shouldReduceMotion, oldFrame.width > 1, newFrame.width > 1 else {
            cancelIndicatorFrameAnimation(on: view)
            view.frame = newFrame
            onLayout?()
            return
        }

        let anchor = layer.anchorPoint
        let fallbackStartPos = CGPoint(
            x: oldFrame.origin.x + oldFrame.width * anchor.x,
            y: oldFrame.origin.y + oldFrame.height * anchor.y
        )
        let newPos = CGPoint(
            x: newFrame.origin.x + newFrame.width * anchor.x,
            y: newFrame.origin.y + newFrame.height * anchor.y
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.frame = newFrame
        onLayout?()
        CATransaction.commit()

        animateSpringPoint(
            layer: layer,
            fallbackFrom: fallbackStartPos,
            to: newPos,
            preset: preset,
            animationKeyPrefix: "finderMotion.indicatorPos"
        )
        animateSpringSize(
            layer: layer,
            fallbackFrom: oldFrame.size,
            to: newFrame.size,
            preset: preset,
            animationKeyPrefix: "finderMotion.indicatorBounds"
        )
    }

    /// Clear both geometry tracks and their actual per-axis animation keys before a nonanimated layout.
    @MainActor
    static func cancelIndicatorFrameAnimation(on view: NSView) {
        guard let layer = view.layer else { return }
        for key in ["finderMotion.indicatorPos", "finderMotion.indicatorPos.x", "finderMotion.indicatorPos.y",
                    "finderMotion.indicatorBounds", "finderMotion.indicatorBounds.w", "finderMotion.indicatorBounds.h"] {
            layer.removeAnimation(forKey: key)
        }
        for keyPath in ["position.x", "position.y", "bounds.size.width", "bounds.size.height"] {
            ContinuousSpringEngine.shared.clearTrack(for: layer, keyPath: keyPath)
        }
    }

    /// Capped staggered entrance (total stagger delay capped at `maxTotalDelay` <= 0.18s).
    static func staggerEntrance(
        _ views: [NSView],
        stepDelay: CFTimeInterval = 0.024,
        maxTotalDelay: CFTimeInterval = 0.18,
        yOffset: CGFloat = 6,
        preset: SpringPreset = .snappy
    ) {
        guard !views.isEmpty else { return }
        if shouldReduceMotion {
            for view in views {
                view.wantsLayer = true
                view.layer?.opacity = 1
                view.layer?.transform = CATransform3DIdentity
            }
            return
        }

        let now = CACurrentMediaTime()
        let count = views.count
        let effectiveStep: CFTimeInterval
        if count > 1 {
            effectiveStep = min(stepDelay, maxTotalDelay / Double(count - 1))
        } else {
            effectiveStep = 0
        }

        for (index, view) in views.enumerated() {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let delay = effectiveStep * Double(index)

            let startTransform = CATransform3DMakeTranslation(0, -yOffset, 0)
            let moveAnim = makeSpring(
                keyPath: "transform",
                preset: preset,
                from: startTransform,
                to: CATransform3DIdentity
            )
            moveAnim.beginTime = now + delay
            moveAnim.fillMode = .backwards

            let fadeAnim = CABasicAnimation(keyPath: "opacity")
            fadeAnim.fromValue = 0.0
            fadeAnim.toValue = 1.0
            fadeAnim.duration = Duration.standard
            fadeAnim.timingFunction = Timing.easeOut
            fadeAnim.beginTime = now + delay
            fadeAnim.fillMode = .backwards

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 1.0
            layer.transform = CATransform3DIdentity
            CATransaction.commit()

            layer.add(moveAnim, forKey: "finderMotion.staggerMove")
            layer.add(fadeAnim, forKey: "finderMotion.staggerFade")
        }
    }

    /// Snappy spring pop-in for floating panels (Spotlight, FileShelf, etc.).
    static func presentPanelSpring(
        _ contentView: NSView?,
        scaleFrom: CGFloat = 0.97,
        yOffset: CGFloat = 6,
        preset: SpringPreset = .snappy
    ) {
        guard let contentView, !shouldReduceMotion else { return }
        contentView.wantsLayer = true
        guard let layer = contentView.layer else { return }

        let bounds = layer.bounds
        var start = centeredScaleTransform(for: bounds, scale: scaleFrom)
        start = CATransform3DTranslate(start, 0, yOffset, 0)

        let transformAnim = makeSpring(
            keyPath: "transform",
            preset: preset,
            from: start,
            to: CATransform3DIdentity
        )
        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = 0.0
        opacityAnim.toValue = 1.0
        opacityAnim.duration = Duration.fast
        opacityAnim.timingFunction = Timing.easeOut

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0
        CATransaction.commit()

        layer.add(transformAnim, forKey: "finderMotion.panelPop")
        layer.add(opacityAnim, forKey: "finderMotion.panelFade")
    }

    /// Spring transform entrance from a custom anchor/morph `startTransform` to identity.
    static func presentTransformSpring(
        layer: CALayer,
        from startTransform: CATransform3D,
        key: String,
        removeKey: String? = nil,
        stiffness: CGFloat,
        damping: CGFloat,
        mass: CGFloat,
        initialVelocity: CGFloat = 0
    ) {
        if let removeKey {
            layer.removeAnimation(forKey: removeKey)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startTransform)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.stiffness = stiffness
        spring.damping = damping
        spring.mass = mass
        spring.initialVelocity = initialVelocity
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: key)
    }

    /// Accelerating transform exit from the current presentation transform to `endTransform`.
    static func dismissTransform(
        layer: CALayer,
        to endTransform: CATransform3D,
        key: String,
        removeKey: String? = nil,
        duration: CFTimeInterval,
        timing: CAMediaTimingFunction = Timing.exitAccelerate
    ) {
        let fromTransform = layer.presentation()?.transform ?? layer.transform
        if let removeKey {
            layer.removeAnimation(forKey: removeKey)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = endTransform
        CATransaction.commit()

        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: fromTransform)
        anim.toValue = NSValue(caTransform3D: endTransform)
        anim.duration = duration
        anim.timingFunction = timing
        layer.add(anim, forKey: key)
    }

    /// Unified window alpha fade using `NSAnimationContext`.
    static func fadeWindow(
        _ window: NSWindow,
        to alpha: CGFloat,
        duration: CFTimeInterval,
        timing: CAMediaTimingFunction,
        completion: (() -> Void)? = nil
    ) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = timing
            window.animator().alphaValue = alpha
        }, completionHandler: completion)
    }

    /// Triggers native macOS 14+ SF Symbol effects when an `NSImageView` is available,
    /// falling back gracefully to a crisp spring tap-pop on macOS 13 or `NSButton` controls.
    static func triggerSymbolFeedback(on view: NSView, kind: SymbolFeedback = .bounce) {
        guard !shouldReduceMotion else { return }
        if #available(macOS 14.0, *), let imageView = view as? NSImageView {
            switch kind {
            case .bounce:
                imageView.addSymbolEffect(.bounce, options: .nonRepeating)
            case .pulse:
                imageView.addSymbolEffect(.pulse, options: .nonRepeating)
            case .pop:
                imageView.addSymbolEffect(.bounce.up, options: .nonRepeating)
            case .wiggle:
                imageView.addSymbolEffect(.bounce.byLayer, options: .nonRepeating)
            }
            return
        }
        // Fallback for NSButton or macOS 13
        switch kind {
        case .bounce, .pop:
            animateTapPop(view, scale: 0.90)
        case .pulse:
            animateTapPop(view, scale: 0.94)
        case .wiggle:
            animateMicroWiggle(view)
        }
    }

    /// Replaces an NSImageView's symbol with native macOS 14+ `.replace.downUp` transition or spring pop.
    static func replaceSymbol(
        on imageView: NSImageView,
        systemSymbolName: String,
        accessibilityDescription: String? = nil,
        symbolConfiguration: NSImage.SymbolConfiguration? = nil
    ) {
        guard let base = NSImage(systemSymbolName: systemSymbolName, accessibilityDescription: accessibilityDescription) else {
            return
        }
        let img = symbolConfiguration.map { base.withSymbolConfiguration($0) ?? base } ?? base
        if #available(macOS 14.0, *), !shouldReduceMotion {
            imageView.setSymbolImage(img, contentTransition: .replace.downUp)
        } else {
            imageView.image = img
            animateTapPop(imageView, scale: 0.88)
        }
    }

    private static func animateMicroWiggle(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        anim.values = [0, -0.10, 0.09, -0.05, 0.03, 0]
        anim.keyTimes = [0, 0.18, 0.42, 0.65, 0.84, 1.0]
        anim.duration = Duration.smooth
        anim.timingFunction = Timing.easeOut
        layer.add(anim, forKey: "finderMotion.wiggle")
    }

    /// Spatial zoom transition anchored around an optional source rect in the view's coordinate space
    /// (e.g. treemap tile drill-in / drill-out, pane focus zoom).
    static func animateSpatialZoom(
        _ view: NSView,
        fromRect: NSRect? = nil,
        zoomIn: Bool = true,
        preset: SpringPreset = .snappy
    ) {
        guard !shouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let bounds = layer.bounds
        guard bounds.width > 1, bounds.height > 1 else { return }

        let scale: CGFloat = zoomIn ? 0.92 : 1.06
        let cx: CGFloat
        let cy: CGFloat
        if let fromRect, !fromRect.isEmpty {
            let clampedX = min(max(fromRect.midX, 0), bounds.width)
            let rawY = (view.isFlipped != layer.isGeometryFlipped) ? (bounds.height - fromRect.midY) : fromRect.midY
            let clampedY = min(max(rawY, 0), bounds.height)
            cx = clampedX
            cy = clampedY
        } else {
            cx = bounds.midX
            cy = bounds.midY
        }

        var start = CATransform3DIdentity
        start = CATransform3DTranslate(start, cx, cy, 0)
        start = CATransform3DScale(start, scale, scale, 1.0)
        start = CATransform3DTranslate(start, -cx, -cy, 0)

        let transformAnim = makeSpring(
            keyPath: "transform",
            preset: preset,
            from: start,
            to: CATransform3DIdentity
        )
        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = zoomIn ? 0.65 : 0.72
        opacityAnim.toValue = 1.0
        opacityAnim.duration = Duration.standard
        opacityAnim.timingFunction = Timing.easeOut

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0
        CATransaction.commit()

        layer.add(transformAnim, forKey: "finderMotion.spatialZoomTransform")
        layer.add(opacityAnim, forKey: "finderMotion.spatialZoomOpacity")
    }

    /// Brief Liquid Glass arrival flash overlay for newly landed rows/items (e.g. post-transfer drop/paste).
    static func animateArrivalHighlight(
        on view: NSView,
        accentColor: NSColor = .controlAccentColor,
        cornerRadius: CGFloat = 7
    ) {
        guard !shouldReduceMotion else { return }
        view.wantsLayer = true
        guard let hostLayer = view.layer else { return }
        let bounds = hostLayer.bounds
        guard bounds.width > 1, bounds.height > 1 else { return }

        let overlayName = "finderMotion.arrivalFlashLayer"
        hostLayer.sublayers?.removeAll { $0.name == overlayName }

        let flashLayer = CALayer()
        flashLayer.name = overlayName
        flashLayer.frame = bounds
        flashLayer.cornerRadius = cornerRadius
        flashLayer.cornerCurve = .continuous
        flashLayer.backgroundColor = accentColor.withAlphaComponent(0.24).cgColor
        flashLayer.borderWidth = 1.0
        flashLayer.borderColor = accentColor.withAlphaComponent(0.55).cgColor
        flashLayer.opacity = 0.0
        hostLayer.addSublayer(flashLayer)

        let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnim.values = [0.0, 1.0, 0.85, 0.0]
        opacityAnim.keyTimes = [0.0, 0.14, 0.42, 1.0]
        opacityAnim.duration = 0.68
        opacityAnim.timingFunction = Timing.easeOutExpo
        opacityAnim.isRemovedOnCompletion = true

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak flashLayer] in
            flashLayer?.removeFromSuperlayer()
        }
        flashLayer.add(opacityAnim, forKey: "finderMotion.arrivalFlash")
        CATransaction.commit()
    }

    private static func centeredScaleTransform(for bounds: CGRect, scale: CGFloat) -> CATransform3D {
        let cx = bounds.midX
        let cy = bounds.midY
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }
}

// MARK: - Continuous Spring Physics Engine (Analytical Position + Velocity Inheritance)

/// Closed-form 1D damped harmonic oscillator matching `CASpringAnimation` physics.
/// Evaluates exact instantaneous `(value, velocity)` at any interruption time `t`
/// with zero timers and zero per-frame callbacks.
struct SpringTrack: Sendable {
    let from: Double
    let to: Double
    let initialVelocity: Double // units per second
    let stiffness: Double
    let damping: Double
    let mass: Double
    let startTime: CFTimeInterval
    let settlingDuration: CFTimeInterval

    struct State: Sendable {
        let value: Double
        let velocity: Double
        let settled: Bool
    }

    func evaluate(at now: CFTimeInterval) -> State {
        let t = now - startTime
        if t <= 0 {
            return State(value: from, velocity: initialVelocity, settled: false)
        }
        if t >= settlingDuration {
            return State(value: to, velocity: 0, settled: true)
        }

        let m = max(0.01, mass)
        let k = max(1.0, stiffness)
        let c = max(0.0, damping)
        let x0 = from - to
        let v0 = initialVelocity

        let omega0 = sqrt(k / m)
        let zeta = c / (2.0 * sqrt(k * m))

        let displacement: Double
        let velocity: Double

        if zeta < 1.0 - 1e-6 {
            // Underdamped
            let omegaD = omega0 * sqrt(max(0.0, 1.0 - zeta * zeta))
            let decay = exp(-zeta * omega0 * t)
            let a = x0
            let b = (v0 + zeta * omega0 * x0) / omegaD
            let cosT = cos(omegaD * t)
            let sinT = sin(omegaD * t)
            displacement = decay * (a * cosT + b * sinT)
            velocity = decay * ((b * omegaD - a * zeta * omega0) * cosT - (a * omegaD + b * zeta * omega0) * sinT)
        } else if abs(zeta - 1.0) <= 1e-6 {
            // Critically damped
            let decay = exp(-omega0 * t)
            let a = x0
            let b = v0 + omega0 * x0
            displacement = decay * (a + b * t)
            velocity = decay * (b - omega0 * (a + b * t))
        } else {
            // Overdamped
            let s = omega0 * sqrt(max(0.0, zeta * zeta - 1.0))
            let r1 = -zeta * omega0 + s
            let r2 = -zeta * omega0 - s
            let c1 = (v0 - r2 * x0) / (r1 - r2)
            let c2 = x0 - c1
            let e1 = exp(r1 * t)
            let e2 = exp(r2 * t)
            displacement = c1 * e1 + c2 * e2
            velocity = c1 * r1 * e1 + c2 * r2 * e2
        }

        if abs(displacement) < 1e-3 && abs(velocity) < 1e-2 {
            return State(value: to, velocity: 0, settled: true)
        }
        return State(value: to + displacement, velocity: velocity, settled: false)
    }

    /// Converts physical velocity (units/sec) into `CASpringAnimation.initialVelocity`
    /// (which is normalized by target distance `to - from`), with safe zero-distance guard.
    static func normalizedInitialVelocity(unitsPerSecond: Double, from: Double, to: Double) -> CGFloat {
        let distance = to - from
        guard abs(distance) >= 1e-4 else { return 0 }
        let normalized = unitsPerSecond / distance
        return CGFloat(min(max(normalized, -28.0), 28.0))
    }
}

/// Tracks active analytical spring trajectories per `(CALayer, keyPath)` so interrupted
/// Core Animation springs inherit both current position and momentum without polling.
@MainActor
final class ContinuousSpringEngine {
    static let shared = ContinuousSpringEngine()

    private struct TrackKey: Hashable {
        let layerID: ObjectIdentifier
        let keyPath: String
    }

    private struct Entry {
        weak var layer: CALayer?
        let track: SpringTrack
    }

    private var tracks: [TrackKey: Entry] = [:]
    private init() {}

    func animateScalar(
        layer: CALayer,
        keyPath: String,
        fallbackFrom: CGFloat,
        to target: CGFloat,
        preset: FinderMotion.SpringPreset,
        animationKey: String,
        extraInitialVelocity: CGFloat = 0,
        durationLimit: CFTimeInterval? = nil,
        preferFallbackFrom: Bool = false
    ) {
        animateScalar(
            layer: layer,
            keyPath: keyPath,
            fallbackFrom: fallbackFrom,
            to: target,
            stiffness: preset.stiffness,
            damping: preset.damping,
            mass: preset.mass,
            animationKey: animationKey,
            extraInitialVelocity: extraInitialVelocity,
            durationLimit: durationLimit, preferFallbackFrom: preferFallbackFrom
        )
    }

    func animateScalar(
        layer: CALayer,
        keyPath: String,
        fallbackFrom: CGFloat,
        to target: CGFloat,
        stiffness: CGFloat,
        damping: CGFloat,
        mass: CGFloat,
        animationKey: String,
        extraInitialVelocity: CGFloat = 0,
        durationLimit: CFTimeInterval? = nil,
        preferFallbackFrom: Bool = false
    ) {
        let now = CACurrentMediaTime()
        pruneIfNeeded(now: now)

        let key = TrackKey(layerID: ObjectIdentifier(layer), keyPath: keyPath)
        let startValue: Double
        let inheritedVelocity: Double

        if let existing = tracks[key], existing.layer === layer {
            let state = existing.track.evaluate(at: now)
            if !state.settled {
                startValue = preferFallbackFrom ? Double(fallbackFrom) : state.value
                inheritedVelocity = state.velocity + Double(extraInitialVelocity)
            } else {
                startValue = Double(fallbackFrom)
                inheritedVelocity = Double(extraInitialVelocity)
            }
        } else {
            startValue = Double(fallbackFrom)
            inheritedVelocity = Double(extraInitialVelocity)
        }

        let targetValue = Double(target)
        if abs(targetValue - startValue) < 1e-3 && abs(inheritedVelocity) < 0.5 {
            tracks.removeValue(forKey: key)
            layer.removeAnimation(forKey: animationKey)
            return
        }

        let anim = CASpringAnimation(keyPath: keyPath)
        anim.stiffness = stiffness
        anim.damping = damping
        anim.mass = mass
        anim.fromValue = CGFloat(startValue)
        anim.toValue = target
        // Duration is bounded for transitions with an input shield. Speed up the spring
        // rather than truncating it, and account for that time scale in the analytical track.
        let baseSettling = max(0.05, anim.settlingDuration)
        let speed = durationLimit.map { max(1, baseSettling / max(0.05, $0)) } ?? 1
        anim.initialVelocity = SpringTrack.normalizedInitialVelocity(
            unitsPerSecond: inheritedVelocity / speed,
            from: startValue,
            to: targetValue
        )
        let settling = max(0.05, anim.settlingDuration)
        let animationSpeed = durationLimit.map { max(1, settling / max(0.05, $0)) } ?? 1
        anim.duration = settling
        anim.speed = Float(animationSpeed)
        anim.isRemovedOnCompletion = true

        let track = SpringTrack(
            from: startValue,
            to: targetValue,
            // The analytical track must use the same bounded velocity as the rendered spring.
            initialVelocity: Double(anim.initialVelocity) * (targetValue - startValue) * animationSpeed,
            stiffness: Double(stiffness) * animationSpeed * animationSpeed,
            damping: Double(damping) * animationSpeed,
            mass: Double(mass),
            startTime: now,
            settlingDuration: settling / animationSpeed
        )
        tracks[key] = Entry(layer: layer, track: track)
        layer.add(anim, forKey: animationKey)
    }

    func currentScalarState(for layer: CALayer, keyPath: String, at now: CFTimeInterval = CACurrentMediaTime()) -> SpringTrack.State? {
        let key = TrackKey(layerID: ObjectIdentifier(layer), keyPath: keyPath)
        guard let entry = tracks[key], entry.layer === layer else { return nil }
        let state = entry.track.evaluate(at: now)
        return state.settled ? nil : state
    }

    func clearTrack(for layer: CALayer, keyPath: String) {
        tracks.removeValue(forKey: TrackKey(layerID: ObjectIdentifier(layer), keyPath: keyPath))
    }

    func clearTracks(for layer: CALayer) {
        let id = ObjectIdentifier(layer)
        tracks = tracks.filter { $0.key.layerID != id }
    }

    private func pruneIfNeeded(now: CFTimeInterval) {
        guard tracks.count > 32 else { return }
        tracks = tracks.filter { _, entry in
            entry.layer != nil && (now - entry.track.startTime) <= (entry.track.settlingDuration + 0.08)
        }
    }
}

// MARK: - Tactile Haptic Feedback (Trackpad Micro-Haptics)

@MainActor
enum FinderHaptics {
    /// 磁吸对齐/落点吸收等关键临界点（如水滴融入暂存架、拖文件碰屏边唤醒、传输完成）
    static func alignment() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// 轻量确认/操作切换（如聚焦搜索切模式、悬浮批量岛操作、差异跳转）
    static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    /// 档位切换/层级变化（如跨文件夹拖拽切换落点）
    static func levelChange() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}

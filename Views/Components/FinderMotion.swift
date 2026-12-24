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

        var stiffness: CGFloat {
            switch self {
            case .snappy: return 420
            case .indicator: return 380
            case .micro: return 540
            case .gentle: return 260
            case .bouncy: return 340
            }
        }

        var damping: CGFloat {
            switch self {
            case .snappy: return 32
            case .indicator: return 30
            case .micro: return 28
            case .gentle: return 28
            case .bouncy: return 19
            }
        }

        var mass: CGFloat {
            switch self {
            case .snappy: return 1.0
            case .indicator: return 0.95
            case .micro: return 0.8
            case .gentle: return 1.05
            case .bouncy: return 0.95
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
    static func animateHoverLift(
        _ view: NSView,
        hovering: Bool,
        offsetY: CGFloat = 2.0,
        animated: Bool = true,
        animationKey: String = "finderMotion.hoverLift"
    ) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let targetTransform = hovering ? CATransform3DMakeTranslation(0, offsetY, 0) : CATransform3DIdentity
        if animated && !shouldReduceMotion {
            let spring = makeSpring(
                keyPath: "transform",
                preset: .snappy,
                from: layer.presentation()?.transform ?? layer.transform,
                to: targetTransform
            )
            layer.add(spring, forKey: animationKey)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = targetTransform
        CATransaction.commit()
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

    /// Smooth spring FLIP transition for an indicator view moving from `oldFrame` to `newFrame`.
    static func animateIndicatorFrame(
        _ view: NSView,
        from oldFrame: NSRect,
        to newFrame: NSRect,
        preset: SpringPreset = .indicator,
        onLayout: (() -> Void)? = nil
    ) {
        view.wantsLayer = true
        guard let layer = view.layer, !shouldReduceMotion, oldFrame.width > 1, newFrame.width > 1 else {
            view.frame = newFrame
            onLayout?()
            return
        }

        let anchor = layer.anchorPoint
        let oldPos = CGPoint(x: oldFrame.origin.x + oldFrame.width * anchor.x, y: oldFrame.origin.y + oldFrame.height * anchor.y)
        let newPos = CGPoint(x: newFrame.origin.x + newFrame.width * anchor.x, y: newFrame.origin.y + newFrame.height * anchor.y)
        let oldBounds = CGRect(origin: .zero, size: oldFrame.size)
        let newBounds = CGRect(origin: .zero, size: newFrame.size)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.frame = newFrame
        onLayout?()
        CATransaction.commit()

        let posAnim = makeSpring(
            keyPath: "position",
            preset: preset,
            from: NSValue(point: oldPos),
            to: NSValue(point: newPos)
        )
        let boundsAnim = makeSpring(
            keyPath: "bounds",
            preset: preset,
            from: NSValue(rect: oldBounds),
            to: NSValue(rect: newBounds)
        )
        layer.add(posAnim, forKey: "finderMotion.indicatorPos")
        layer.add(boundsAnim, forKey: "finderMotion.indicatorBounds")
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

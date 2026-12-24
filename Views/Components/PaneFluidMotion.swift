import AppKit
import QuartzCore

/// Navigation uses native live views, not a synchronous raster of an entire browser.
/// Selection and directory loading remain authoritative; an input shield protects the
/// presentation/model mismatch while directional reveal and shared icons are in flight.
@MainActor
final class PaneFluidMotion {
    enum Direction { case forward, backward, reflow }
    struct Icon {
        let rect: CGRect
        let image: NSImage?
    }
    struct Context {
        let rect: CGRect
        let icons: [URL: Icon]
    }

    private weak var overlay: MotionTransitionShieldView?
    private weak var animatedLayer: CALayer?
    private var generation = 0
    private var keyMonitor: Any?
    private static let positionKey = "finderx.navigation.live-position"
    private static let opacityKey = "finderx.navigation.live-opacity"

    deinit { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }

    /// Read only viewport geometry and existing displayed icons; no cacheDisplay, file
    /// read, or full bitmap. A slow directory can expose the actual loading state first.
    func capture(browser: NSView, in root: NSView, topInset: CGFloat, bottomInset: CGFloat,
                 icons: [URL: Icon] = [:]) -> Context? {
        guard !FinderMotion.shouldReduceMotion, browser.window?.isVisible == true,
              !browser.isHiddenOrHasHiddenAncestor else { return nil }
        let bodyHeight = root.bounds.height - topInset - bottomInset
        guard bodyHeight > 16, root.bounds.width > 16 else { return nil }
        let body = CGRect(x: root.bounds.minX,
                          y: root.bounds.minY + (root.isFlipped ? topInset : bottomInset),
                          width: root.bounds.width, height: bodyHeight)
        let rect = body.intersection(root.convert(browser.bounds, from: browser))
        guard !rect.isEmpty else { return nil }
        return Context(rect: rect, icons: icons)
    }

    func cancel() {
        generation &+= 1
        animatedLayer?.removeAnimation(forKey: Self.positionKey)
        animatedLayer?.removeAnimation(forKey: Self.opacityKey)
        animatedLayer = nil
        overlay?.onInterrupt = nil
        overlay?.removeFromSuperview()
        overlay = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
    }

    func animate(from context: Context, direction: Direction,
                 destinationIcons: [URL: Icon] = [:], in root: NSView, above browser: NSView) {
        cancel()
        guard !FinderMotion.shouldReduceMotion, root.window?.isVisible == true,
              browser.superview === root, !browser.isHiddenOrHasHiddenAncestor else { return }
        let rect = context.rect.intersection(root.bounds)
        guard rect.width > 16, rect.height > 16 else { return }
        // Animate the already layer-backed scrolling content instead of floating chrome.
        // Using the clip's document avoids moving a scroll bar or stretching file text.
        let document = (browser as? NSScrollView)?.documentView
        guard let live = document?.layer ?? browser.layer else { return }
        animatedLayer = live

        let shield = MotionTransitionShieldView(frame: rect)
        shield.wantsLayer = true
        shield.layer?.masksToBounds = true
        shield.setAccessibilityElement(false)
        root.addSubview(shield, positioned: .above, relativeTo: browser)
        overlay = shield
        shield.onInterrupt = { [weak self] in self?.cancel() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak root] event in
            if let window = root?.window, event.window === window { self?.cancel() }
            return event
        }
        guard let host = shield.layer else { cancel(); return }
        generation &+= 1
        let token = generation
        let duration: CFTimeInterval = direction == .reflow ? FinderMotion.Duration.medium : FinderMotion.Duration.standard
        let timing = FinderMotion.Timing.easeOutExpo

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.generation == token else { return }
            self.cancel()
        }
        let dx: CGFloat = direction == .forward ? min(18, rect.width * 0.065) : (direction == .backward ? -min(18, rect.width * 0.065) : 0)
        if dx != 0 {
            // The model stays at its real final geometry; presentation only moves.
            live.add(animation(key: "transform.translation.x", from: dx, to: 0,
                               duration: duration, timing: timing), forKey: Self.positionKey)
        }
        live.add(animation(key: "opacity", from: direction == .reflow ? 0.65 : 0.78,
                           to: live.opacity, duration: duration, timing: timing), forKey: Self.opacityKey)

        if direction == .reflow {
            // Animate at most eight already-visible icons matched by file URL. Never
            // request or decode missing thumbnails merely to start an animation.
            let matched = context.icons.keys.filter {
                guard let a = context.icons[$0], let b = destinationIcons[$0] else { return false }
                return rect.contains(a.rect) && rect.contains(b.rect) && (a.image != nil || b.image != nil)
            }.sorted {
                let a = context.icons[$0]!.rect, b = context.icons[$1]!.rect
                return a.midY == b.midY ? a.minX < b.minX : a.midY < b.midY
            }.prefix(8)
            for url in matched {
                guard let from = context.icons[url], let to = destinationIcons[url],
                      let image = to.image ?? from.image else { continue }
                // This is a bounded individual icon representation, not a view screenshot.
                var proposed = CGRect(origin: .zero, size: CGSize(width: min(80, max(from.rect.width, to.rect.width)),
                                                                   height: min(80, max(from.rect.height, to.rect.height))))
                guard let bitmap = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { continue }
                let icon = CALayer()
                icon.contents = bitmap
                icon.contentsGravity = .resizeAspect
                let start = shield.convert(from.rect, from: root), end = shield.convert(to.rect, from: root)
                icon.frame = end
                icon.opacity = 0
                host.addSublayer(icon)
                icon.add(animation(key: "position", from: NSValue(point: CGPoint(x: start.midX, y: start.midY)),
                                   to: NSValue(point: CGPoint(x: end.midX, y: end.midY)), duration: duration, timing: timing), forKey: "navigation.iconPosition")
                icon.add(animation(key: "bounds", from: NSValue(rect: CGRect(origin: .zero, size: start.size)),
                                   to: NSValue(rect: CGRect(origin: .zero, size: end.size)), duration: duration, timing: timing), forKey: "navigation.iconBounds")
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [1.0, 0.95, 0.0]; fade.keyTimes = [0, 0.68, 1]; fade.duration = duration
                icon.add(fade, forKey: "navigation.iconOpacity")
            }
        }
        CATransaction.commit()
    }

    private func animation(key: String, from: Any, to: Any, duration: CFTimeInterval,
                           timing: CAMediaTimingFunction) -> CABasicAnimation {
        let anim = CABasicAnimation(keyPath: key)
        anim.fromValue = from; anim.toValue = to; anim.duration = duration; anim.timingFunction = timing
        return anim
    }
}

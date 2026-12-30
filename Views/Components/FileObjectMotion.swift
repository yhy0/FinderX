import AppKit
import QuartzCore

/// Motion helpers for real native file objects. Nothing in this layer changes pasteboard payloads,
/// transfer options, or file-operation state.
@MainActor
enum FileObjectMotion {
    static func magneticStrength(distance: CGFloat, radius: CGFloat, inner: CGFloat = 0) -> CGFloat {
        guard radius > inner else { return distance <= inner ? 1 : 0 }
        let t = min(1, max(0, (radius - distance) / (radius - inner)))
        return t * t * (3 - 2 * t)
    }

    static func configureDrag(_ session: NSDraggingSession, count: Int) {
        // AppKit owns the actual file drag, including cancel/return and cross-app pasteboard.
        if count > 1 { session.draggingFormation = .stack }
        session.animatesToStartingPositionsOnCancelOrFail = !FinderMotion.shouldReduceMotion
    }

    /// The file's native row/view is already present after I/O. A light icon settles into its
    /// actual position without transforming or changing hit testing on the real row or thumbnail.
    static func settleArrival(on target: NSView, url: URL, iconRect: CGRect? = nil) {
        FinderMotion.animateArrivalHighlight(on: target)
        guard !FinderMotion.shouldReduceMotion, target.window?.isVisible == true else { return }
        target.wantsLayer = true
        guard let layer = target.layer, target.bounds.width > 4, target.bounds.height > 4 else { return }
        let edge = min(24, max(12, target.bounds.height - 4))
        var rect = iconRect ?? CGRect(x: 12, y: (target.bounds.height - edge) / 2, width: edge, height: edge)
        if target.isFlipped != layer.isGeometryFlipped {
            rect.origin.y = target.bounds.maxY - rect.maxY + target.bounds.minY
        }
        guard rect.width > 1, rect.height > 1 else { return }
        let image = FileIconCache.shared.icon(forPath: url.path, pointSize: max(rect.width, rect.height))
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let token = CALayer()
        token.contents = cg
        token.contentsGravity = .resizeAspect
        token.contentsScale = target.window?.backingScaleFactor ?? 2
        token.frame = rect
        token.opacity = 0
        layer.addSublayer(token)
        let yDirection: CGFloat = layer.isGeometryFlipped ? -1 : 1
        let pos = CAKeyframeAnimation(keyPath: "position")
        pos.values = [CGPoint(x: rect.midX, y: rect.midY + 10 * yDirection), CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: rect.midX, y: rect.midY)]
        pos.keyTimes = [0, 0.65, 1]; pos.duration = 0.26
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [1.14, 0.97, 1]; scale.keyTimes = [0, 0.65, 1]; scale.duration = 0.26
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 0.9, 0.9, 0]; opacity.keyTimes = [0, 0.2, 0.7, 1]; opacity.duration = 0.26
        let group = CAAnimationGroup(); group.animations = [pos, scale, opacity]; group.duration = 0.26
        group.timingFunction = FinderMotion.Timing.easeOutExpo
        CATransaction.begin(); CATransaction.setCompletionBlock { [weak token] in token?.removeFromSuperlayer() }
        token.add(group, forKey: "finderx.fileObject.arrival")
        CATransaction.commit()
    }
}

/// One active native frame pump per display, shared by shelf size morphs and all droplet flights.
/// Deadline wakeups guarantee cleanup if an inactive/disconnected display stops issuing frames.
@MainActor
final class FileObjectFrameClock {
    static let shared = FileObjectFrameClock()

    @MainActor private final class DisplayLinkProxy: NSObject {
        weak var pump: Pump?
        init(pump: Pump) { self.pump = pump }
        @available(macOS 14, *)
        @objc func frame(_ link: CADisplayLink) {
            if let pump { pump.tick(now: CACurrentMediaTime()) } else { link.invalidate() }
        }
    }

    @MainActor private final class Pump: NSObject {
        struct Track {
            let callback: @MainActor (CFTimeInterval) -> Bool
            let timeout: DispatchWorkItem
        }
        var tracks: [UUID: Track] = [:]
        var link: AnyObject?
        var linkProxy: DisplayLinkProxy?
        var timer: Timer?
        var onEmpty: (() -> Void)?

        func start(screen: NSScreen?) {
            guard link == nil, timer == nil else { return }
            if #available(macOS 14, *), let screen {
                let proxy = DisplayLinkProxy(pump: self)
                let displayLink = screen.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.frame(_:)))
                let maxFPS = max(1, screen.maximumFramesPerSecond)
                displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(60, maxFPS)), maximum: Float(maxFPS), preferred: Float(maxFPS))
                linkProxy = proxy
                link = displayLink
                displayLink.add(to: .main, forMode: .common)
            } else {
                // 旧版系统无 AppKit displayLink API，仅在存在活跃轨道时启用按时间推进的回退定时器。
                let fallback = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] t in
                    MainActor.assumeIsolated {
                        guard let self else { t.invalidate(); return }
                        self.tick(now: CACurrentMediaTime())
                    }
                }
                timer = fallback
                RunLoop.main.add(fallback, forMode: .common)
            }
        }

        func tick(now: CFTimeInterval) {
            for id in Array(tracks.keys) {
                guard let track = tracks[id] else { continue }
                if !track.callback(now) { remove(id) }
            }
        }

        func expire(_ id: UUID, now: CFTimeInterval) {
            guard let track = tracks[id] else { return }
            // A final time-based update reaches the exact endpoint even if a display vanished.
            _ = track.callback(now)
            remove(id)
        }

        func remove(_ id: UUID) {
            tracks.removeValue(forKey: id)?.timeout.cancel()
            if tracks.isEmpty {
                if #available(macOS 14, *), let displayLink = link as? CADisplayLink { displayLink.invalidate() }
                link = nil
                linkProxy = nil
                timer?.invalidate(); timer = nil
                onEmpty?()
            }
        }
    }

    private var pumps: [UInt32: Pump] = [:]
    private var displayByTrack: [UUID: UInt32] = [:]

    static func displayID(_ screen: NSScreen?) -> UInt32 {
        (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    @discardableResult
    func begin(screen: NSScreen?, duration: CFTimeInterval,
               update: @escaping @MainActor (CFTimeInterval) -> Bool) -> UUID {
        let key = Self.displayID(screen)
        let id = UUID()
        let pump = pumps[key] ?? Pump()
        pumps[key] = pump
        pump.onEmpty = { [weak self, weak pump] in
            guard let self, self.pumps[key] === pump else { return }
            self.pumps.removeValue(forKey: key)
        }
        displayByTrack[id] = key
        let timeout = DispatchWorkItem { [weak self, weak pump] in
            guard let self, let pump else { return }
            pump.expire(id, now: CACurrentMediaTime())
            self.displayByTrack.removeValue(forKey: id)
        }
        pump.tracks[id] = Pump.Track(callback: { [weak self] now in
            let keep = update(now)
            if !keep { self?.displayByTrack.removeValue(forKey: id) }
            return keep
        }, timeout: timeout)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, duration + 0.12), execute: timeout)
        pump.start(screen: screen)
        return id
    }

    func stop(_ id: UUID) {
        guard let key = displayByTrack.removeValue(forKey: id) else { return }
        pumps[key]?.remove(id)
    }
}

import AppKit
import QuartzCore
import Darwin

/// Display-link callback statistics. This measures frame opportunities delivered to the main
/// thread, not GPU/compositor completion; the distinction is intentionally visible in the lab.
struct MotionLabFrameReport {
    let frames: Int
    let elapsed: Double
    let targetFPS: Int
    let p95Milliseconds: Double
    let maxMilliseconds: Double
    let droppedFrames: Int
    var resources: MotionLabResourceReport? = nil
    var fps: Double { elapsed > 0 ? Double(max(0, frames - 1)) / elapsed : 0 }

    static func calculate(_ timestamps: [Double], targetFPS: Int) -> Self {
        let intervals = zip(timestamps.dropFirst(), timestamps).map { max(0, $0 - $1) * 1000 }.sorted()
        let p95Index = max(0, Int(ceil(Double(intervals.count) * 0.95)) - 1)
        let budgetMs = targetFPS > 0 ? (1000.0 / Double(targetFPS)) * 1.5 : 25.0
        let dropped = intervals.reduce(0) { $0 + ($1 > budgetMs ? 1 : 0) }
        return Self(frames: timestamps.count,
                    elapsed: max(0, (timestamps.last ?? 0) - (timestamps.first ?? 0)),
                    targetFPS: targetFPS,
                    p95Milliseconds: intervals.isEmpty ? 0 : intervals[p95Index],
                    maxMilliseconds: intervals.last ?? 0,
                    droppedFrames: dropped)
    }
}

/// Process-wide cumulative CPU delta and physical footprint. No sampling timer is started;
/// the active Lab's display link supplies a low-frequency sampling opportunity.
struct MotionLabResourceSample {
    let time: Double
    let cpuSeconds: Double
    let footprintMiB: Double
    let rssMiB: Double
    var platformIdleWakeups: UInt64? = nil
    var interruptWakeups: UInt64? = nil

    static func read() -> Self? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        let memory = DebugLog.currentProcessMemory()
        guard memory.footprintMB > 0 else { return nil }
        var sample = Self(time: CACurrentMediaTime(), cpuSeconds: cpu,
                          footprintMiB: memory.footprintMB, rssMiB: memory.rssMB)
        var power = task_power_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info_data_t>.size / MemoryLayout<natural_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &power) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            sample.platformIdleWakeups = power.task_platform_idle_wakeups
            sample.interruptWakeups = power.task_interrupt_wakeups
        }
        return sample
    }
}

struct MotionLabResourceReport {
    let cpuPercent: Double
    let initialFootprintMiB: Double
    let peakFootprintMiB: Double
    let finalFootprintMiB: Double
    let finalRSSMiB: Double
    var idleWakeupsPerSecond: Double? = nil
    var interruptWakeupsPerSecond: Double? = nil

    static func calculate(start: MotionLabResourceSample, end: MotionLabResourceSample, sampledPeak: Double) -> Self? {
        let elapsed = end.time - start.time
        guard elapsed > 0, end.cpuSeconds >= start.cpuSeconds else { return nil }
        func rate(_ a: UInt64?, _ b: UInt64?) -> Double? {
            guard let a, let b, b >= a else { return nil }
            return Double(b-a) / elapsed
        }
        return Self(cpuPercent: (end.cpuSeconds - start.cpuSeconds) / elapsed * 100,
                    initialFootprintMiB: start.footprintMiB,
                    peakFootprintMiB: max(start.footprintMiB, end.footprintMiB, sampledPeak),
                    finalFootprintMiB: end.footprintMiB, finalRSSMiB: end.rssMiB,
                    idleWakeupsPerSecond: rate(start.platformIdleWakeups, end.platformIdleWakeups),
                    interruptWakeupsPerSecond: rate(start.interruptWakeups, end.interruptWakeups))
    }
}

@MainActor
private final class MotionLabDisplayLinkProxy: NSObject {
    weak var owner: MotionLabFrameMeter?
    init(owner: MotionLabFrameMeter) { self.owner = owner }
    @available(macOS 14.0, *)
    @objc func sample(_ link: CADisplayLink) {
        if let owner { owner.sample(link) } else { link.invalidate() }
    }
}

@MainActor
final class MotionLabFrameMeter: NSObject {
    private var displayLink: AnyObject?
    private var displayLinkProxy: MotionLabDisplayLinkProxy?
    private var timestamps: [Double] = []
    private var stopAt: Double = 0
    private var targetFPS = 60
    private var completion: ((MotionLabFrameReport) -> Void)?
    private var sampleObserver: ((Double, Double, Double) -> Void)?
    private var timeout: DispatchWorkItem?
    private var resourceStart: MotionLabResourceSample?
    private var sampledFootprintPeak: Double = 0
    private var nextResourceSampleAt: Double = 0

    /// Returns false when display-linked sampling is unavailable. Never substitutes Timer counts.
    @discardableResult
    func start(view: NSView, requestedFPS: Int?, seconds: Double = 3,
               onSample: ((Double, Double, Double) -> Void)? = nil,
               completion: @escaping (MotionLabFrameReport) -> Void) -> Bool {
        stop()
        guard #available(macOS 14.0, *), let screen = view.window?.screen, seconds > 0 else { return false }
        let maximum = max(1, screen.maximumFramesPerSecond)
        targetFPS = min(requestedFPS ?? maximum, maximum)
        timestamps = []
        resourceStart = MotionLabResourceSample.read()
        sampledFootprintPeak = resourceStart?.footprintMiB ?? 0
        nextResourceSampleAt = (resourceStart?.time ?? CACurrentMediaTime()) + 0.5
        stopAt = CACurrentMediaTime() + seconds
        self.completion = completion
        self.sampleObserver = onSample
        let proxy = MotionLabDisplayLinkProxy(owner: self)
        let link = view.displayLink(target: proxy, selector: #selector(MotionLabDisplayLinkProxy.sample(_:)))
        // Explicit 60/120 Hz tests request a fixed cadence. Auto may adapt to the screen.
        let minimum = requestedFPS == nil ? min(60, targetFPS) : targetFPS
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(minimum),
                                                        maximum: Float(targetFPS), preferred: Float(targetFPS))
        displayLinkProxy = proxy
        displayLink = link
        link.add(to: .main, forMode: .common)
        // A hidden or offscreen view receives no display callbacks. Resolve with an empty report
        // instead of leaving the measurement UI hanging.
        let work = DispatchWorkItem { [weak self] in self?.finish() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.3, execute: work)
        return true
    }

    @available(macOS 14.0, *)
    fileprivate func sample(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        timestamps.append(now)
        sampleObserver?(now, link.timestamp, link.targetTimestamp)
        if now >= nextResourceSampleAt {
            if let sample = MotionLabResourceSample.read() { sampledFootprintPeak = max(sampledFootprintPeak, sample.footprintMiB) }
            nextResourceSampleAt = now + 0.5
        }
        if now >= stopAt { finish() }
    }

    private func finish() {
        guard let completion else { return }
        var result = MotionLabFrameReport.calculate(timestamps, targetFPS: targetFPS)
        if result.frames >= 2, let start = resourceStart, let end = MotionLabResourceSample.read() {
            result.resources = MotionLabResourceReport.calculate(start: start, end: end, sampledPeak: sampledFootprintPeak)
        }
        stop()
        completion(result)
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        if #available(macOS 14.0, *), let link = displayLink as? CADisplayLink { link.invalidate() }
        displayLink = nil
        displayLinkProxy = nil
        completion = nil
        sampleObserver = nil
        timestamps.removeAll(keepingCapacity: true)
        resourceStart = nil
        sampledFootprintPeak = 0
        nextResourceSampleAt = 0
    }
}

/// A deliberately lightweight native canvas: only mock rectangles, no real files or operations.
/// All variants use the exact same transition endpoints to make A/B/C comparisons meaningful.
@MainActor
final class MotionLabPreviewView: NSView {
    enum Scene: Int { case workspace, navigation, objectFlow, clipboard, shelf }
    enum Variant: Int { case restrained, liquid, expressive }

    var scene: Scene = .workspace { didSet { if oldValue != scene { reset() } } }
    var variant: Variant = .liquid
    private var expanded = false
    private var tiles: [CALayer] = []
    private var lastSize: CGSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        for i in 0..<4 {
            let tile = CALayer()
            tile.cornerRadius = 9
            tile.cornerCurve = .continuous
            tile.borderWidth = 1
            tile.masksToBounds = true
            let text = CATextLayer()
            text.string = ["01", "02", "03", "04"][i]
            text.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            text.fontSize = 13
            text.alignmentMode = .center
            text.foregroundColor = NSColor.labelColor.cgColor
            text.frame = CGRect(x: 0, y: 6, width: 38, height: 18)
            tile.addSublayer(text)
            layer?.addSublayer(tile)
            tiles.append(tile)
        }
        applyColors()
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if lastSize != bounds.size {
            lastSize = bounds.size
            updateGeometry(animated: false)
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for tile in tiles {
            tile.sublayers?.forEach { $0.contentsScale = window?.backingScaleFactor ?? 2 }
        }
    }
    private var overlapPulseParity = false

    func play() {
        expanded.toggle()
        updateGeometry(animated: !FinderMotion.shouldReduceMotion)
    }

    /// Drives simultaneous overlapping geometry + scale spring pulses across all tiles
    /// to stress continuous interruption & compositor layer updates.
    func triggerOverlapPulse() {
        expanded.toggle()
        overlapPulseParity.toggle()
        updateGeometry(animated: !FinderMotion.shouldReduceMotion)
        guard !FinderMotion.shouldReduceMotion else { return }
        let preset: FinderMotion.SpringPreset = variant == .expressive ? .bouncy : .snappy
        for (i, tile) in tiles.enumerated() {
            let currentScale = (tile.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat) ?? 1.0
            let targetScale: CGFloat = ((i + (overlapPulseParity ? 1 : 0)) % 2 == 0) ? 1.04 : 0.96
            FinderMotion.animateSpringScalar(
                layer: tile,
                keyPath: "transform.scale",
                fallbackFrom: currentScale,
                to: targetScale,
                preset: preset,
                animationKey: "motionLab.overlapScale"
            )
        }
    }

    func reset() {
        expanded = false
        overlapPulseParity = false
        for tile in tiles {
            FinderMotion.clearSpringTracks(for: tile)
            tile.removeAllAnimations()
            tile.transform = CATransform3DIdentity
        }
        updateGeometry(animated: false)
    }
    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.8).cgColor
            let colors: [NSColor] = [.systemBlue, .systemTeal, .systemIndigo, .systemPurple]
            for (i, tile) in tiles.enumerated() {
                tile.backgroundColor = colors[i].withAlphaComponent(0.19).cgColor
                tile.borderColor = colors[i].withAlphaComponent(0.55).cgColor
                (tile.sublayers?.first as? CATextLayer)?.foregroundColor = NSColor.labelColor.cgColor
            }
        }
    }

    private func geometry() -> [(CGRect, Float)] {
        let b = bounds.insetBy(dx: 18, dy: 18)
        let w = max(1, b.width), h = max(1, b.height), gap: CGFloat = 8
        let halfW = max(1, (w - gap) / 2), halfH = max(1, (h - gap) / 2)
        func r(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: b.minX + x, y: b.minY + y, width: max(1, width), height: max(1, height))
        }
        switch scene {
        case .workspace:
            if expanded {
                return [(r(0,0,w,h),1), (r(w-1,halfH+gap,1,halfH),0),
                        (r(0,0,halfW,1),0), (r(halfW+gap,0,halfW,1),0)]
            }
            return [(r(0,halfH+gap,halfW,halfH),1), (r(halfW+gap,halfH+gap,halfW,halfH),1),
                    (r(0,0,halfW,halfH),1), (r(halfW+gap,0,halfW,halfH),1)]
        case .navigation:
            let row = max(1,(h-3*gap)/4)
            if expanded {
                return [(r(0,halfH+gap,halfW,halfH),1), (r(halfW+gap,halfH+gap,halfW,halfH),1),
                        (r(0,0,halfW,halfH),1), (r(halfW+gap,0,halfW,halfH),1)]
            }
            return (0..<4).map { (r(0,CGFloat(3-$0)*(row+gap),w,row),1) }
        case .objectFlow:
            let side = max(20,min(w*0.22,h*0.45))
            let startX = w*0.17, endX = w*0.67
            let centerY = (h-side)/2
            return [(r(w*0.55,0,w*0.45,h),0.55)] + (0..<3).map {
                let offset = CGFloat($0)*9
                return (r((expanded ? endX : startX)+offset,centerY+offset,side,side),1)
            }
        case .clipboard:
            let cardW = max(40, (w-2*gap)/3.0), cardH = h*0.78
            let offset = expanded ? -cardW-gap : 0
            return (0..<4).map { index in
                (r(CGFloat(index)*(cardW+gap)+offset, (h-cardH)*0.5, cardW, cardH),1)
            }
        case .shelf:
            // The real shelf contact uses its own curved liquid contour; this mock is only
            // the timing/position comparison for collapsed versus opened containers.
            let shelfW = expanded ? w*0.56 : w*0.22
            let shelfH = expanded ? h*0.88 : min(42,h*0.25)
            let shelfX = w-shelfW, shelfY = (h-shelfH)*0.5
            let cardH = max(12,shelfH/4)
            return [(r(shelfX,shelfY,shelfW,shelfH),1)] + (0..<3).map { index in
                let y = shelfY+CGFloat(index)*(cardH+2)+6
                return (r(shelfX+8,y,max(1,shelfW-16),cardH),expanded ? 1 : 0)
            }
        }
    }

    private func updateGeometry(animated: Bool) {
        guard bounds.width > 40, bounds.height > 40 else { return }
        let targets = geometry()
        for (i, tile) in tiles.enumerated() {
            let (rect, opacity) = targets[i]
            let targetPosition = CGPoint(x: rect.midX, y: rect.midY)
            let targetSize = rect.size
            if !animated {
                FinderMotion.clearSpringTracks(for: tile)
                tile.removeAllAnimations()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tile.position = targetPosition
                tile.bounds = CGRect(origin: .zero, size: targetSize)
                tile.opacity = opacity
                CATransaction.commit()
                continue
            }
            if variant == .liquid || variant == .expressive {
                // Exercise the continuous velocity-inheriting spring engine directly.
                let pres = tile.presentation() ?? tile
                let preset: FinderMotion.SpringPreset = variant == .expressive ? .bouncy : .indicator
                FinderMotion.animateSpringPoint(
                    layer: tile,
                    fallbackFrom: pres.position,
                    to: targetPosition,
                    preset: preset,
                    animationKeyPrefix: "motionLab.pos"
                )
                FinderMotion.animateSpringSize(
                    layer: tile,
                    fallbackFrom: pres.bounds.size,
                    to: targetSize,
                    preset: preset,
                    animationKeyPrefix: "motionLab.size"
                )
                FinderMotion.animateSpringScalar(
                    layer: tile,
                    keyPath: "opacity",
                    fallbackFrom: CGFloat(pres.opacity),
                    to: CGFloat(opacity),
                    preset: .snappy,
                    animationKey: "motionLab.opacity"
                )
            } else {
                let pres = tile.presentation() ?? tile
                let oldPosition = pres.position, oldBounds = pres.bounds, oldOpacity = pres.opacity
                tile.removeAllAnimations()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tile.position = targetPosition
                tile.bounds = CGRect(origin: .zero, size: targetSize)
                tile.opacity = opacity
                CATransaction.commit()
                func animate(_ key: String, from: Any, to: Any) {
                    let animation = CABasicAnimation(keyPath: key)
                    animation.fromValue = from; animation.toValue = to
                    animation.duration = FinderMotion.Duration.standard
                    animation.timingFunction = FinderMotion.Timing.easeOut
                    tile.add(animation, forKey: "motionLab." + key)
                }
                animate("position", from: NSValue(point: oldPosition), to: NSValue(point: targetPosition))
                animate("bounds", from: NSValue(rect: oldBounds), to: NSValue(rect: CGRect(origin: .zero, size: targetSize)))
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = oldOpacity; fade.toValue = opacity
                fade.duration = FinderMotion.Duration.standard
                tile.add(fade, forKey: "motionLab.opacity")
            }
        }
    }
}

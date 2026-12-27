import AppKit
import QuartzCore

/// Three concentric utilization rings: outer CPU, middle RAM, inner GPU.
/// The compact capsule is visual only; hover reveals aligned metric columns
/// and precise values. A dashed neutral track is unavailable, not zero.
@MainActor
final class SpatialDockResourceRingsView: NSView {
    static let compactWidth: CGFloat = 52
    static let expandedWidth: CGFloat = 174
    static let metricLabels = ["CPU", "RAM", "GPU"]
    /// A single system-accent family, in three mineral-ink tones. The rail
    /// already supplies the native refraction, so the activity only adds a
    /// translucent inset veil rather than an additional glass effect.
    struct Palette {
        let shell: NSColor
        let border: NSColor
        let label: NSColor
        let arcs: [NSColor]
        let unknown: NSColor
        let trackAlpha: CGFloat

        static func make(dark: Bool, solid: Bool, accent: NSColor) -> Palette {
            let surface = LiquidGlassTokens.DockActivitySurface(dark:dark,solid:solid)
            let hue = accent.usingColorSpace(.sRGB) ?? surface.primary
            let arcs = [0.38, 0.20, 0.07].map {
                surface.readable(surface.primary.blended(withFraction:$0,of:hue) ?? surface.primary)
            }
            return .init(shell:surface.shell,border:surface.border,label:surface.secondary,
                         arcs:arcs,unknown:surface.secondary.withAlphaComponent(solid ? 0.60 : 0.40),
                         trackAlpha:solid ? 0.32 : 0.18)
        }
    }
    private var palette: Palette {
        Palette.make(dark: isDarkAppearance,
                     solid: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
                     accent: LiquidGlassTokens.cyanAccent)
    }
    private var resolvedPalette: Palette?
    private var tracks: [CAShapeLayer] = []
    private var arcs: [CAShapeLayer] = []
    private var values: [NSTextField] = []
    private var labels: [NSTextField] = []
    private var usage: SpatialDockResourceUsage?
    private var wide = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false) // the parent activity announces all three readings
        for label in Self.metricLabels {
            let track = CAShapeLayer(), arc = CAShapeLayer()
            for part in [track, arc] {
                part.fillColor = nil
                part.lineCap = .round
                layer?.addSublayer(part)
            }
            track.name = "dock.resource.track.\(label)"
            arc.name = "dock.resource.arc.\(label)"
            arc.strokeEnd = 0
            tracks.append(track); arcs.append(arc)
            let value = NSTextField(labelWithString: "—")
            value.alignment = .center
            value.isHidden = true
            value.lineBreakMode = .byClipping
            value.textColor = .white
            value.setAccessibilityElement(false)
            addSubview(value); values.append(value)
            let caption = NSTextField(labelWithString: label)
            caption.alignment = .center
            caption.isHidden = true
            caption.lineBreakMode = .byClipping
            caption.textColor = .white
            caption.setAccessibilityElement(false)
            addSubview(caption); labels.append(caption)
        }
        refreshAppearance()
    }
    required init?(coder: NSCoder) { nil }

    func apply(_ next: SpatialDockResourceUsage, expanded: Bool) {
        let previous = usage
        let newWide = expanded != wide
        usage = next; wide = expanded
        if newWide { needsLayout = true; layoutSubtreeIfNeeded() }
        guard next != previous || newWide else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, percent) in next.values.enumerated() {
            let old = arcs[i].presentation()?.strokeEnd ?? arcs[i].strokeEnd
            let target = CGFloat(percent ?? 0) / 100
            tracks[i].lineDashPattern = percent == nil ? [2, 3] : nil
            tracks[i].lineCap = percent == nil ? .butt : .round
            tracks[i].strokeColor = trackColor(index:i,available:percent != nil)
            values[i].isHidden = !expanded; labels[i].isHidden = !expanded
            arcs[i].isHidden = percent == nil || percent == 0
            arcs[i].strokeEnd = target
            arcs[i].removeAnimation(forKey: "dock.resource.end")
            // The first real sample/availability transition is honest, not an
            // animation from an imaginary zero reading.
            if let before = previous?.values[i], percent != nil, before != percent,
               !FinderMotion.shouldReduceMotion, abs(old - target) > 0.005 {
                let motion = CABasicAnimation(keyPath: "strokeEnd")
                motion.fromValue = old; motion.toValue = target
                motion.duration = 0.18
                motion.timingFunction = SpatialDockPillMotion.timing
                arcs[i].add(motion, forKey: "dock.resource.end")
            }
            let text = percent.map { "\($0)%" } ?? "—"
            if values[i].stringValue != text { values[i].stringValue = text }
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        // Fine, evenly spaced rings retain air even in the 52pt resting slot.
        // Expansion uses three two-line columns, aligned to shared baselines
        // and optical margins instead of three cramped horizontal rows.
        let art = min(34,bounds.height-8,bounds.width-10)
        guard art > 15 else { return }
        let line = art * 2.8 / 34
        let separation = art * 5.1 / 34
        let radius = (art-line)/2
        let center = CGPoint(x:wide ? 26 : bounds.midX, y:bounds.midY)
        let valueFont=NSFont.monospacedDigitSystemFont(ofSize:11.5,weight:.semibold)
        let labelFont=NSFont.systemFont(ofSize:10,weight:.regular)
        let columnStart: CGFloat = 49
        let columnEnd = bounds.width - 8
        let columnWidth = max(1,(columnEnd-columnStart)/3)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for i in 0..<3 {
            let circle=CGMutablePath()
            circle.addArc(center:center,radius:radius-CGFloat(i)*separation,startAngle:.pi/2,
                          endAngle:.pi/2 - 2 * .pi,clockwise:true)
            for part in [tracks[i],arcs[i]] { part.frame=bounds;part.path=circle;part.lineWidth=line }
            let x = columnStart + CGFloat(i)*columnWidth
            labels[i].font=labelFont; labels[i].frame=CGRect(x:x,y:bounds.midY+1,width:columnWidth,height:12)
            values[i].font=valueFont; values[i].frame=CGRect(x:x,y:bounds.midY-15,width:columnWidth,height:15)
            labels[i].isHidden = !wide;values[i].isHidden = !wide
        }
        CATransaction.commit()
    }

    private func trackColor(index: Int, available: Bool) -> CGColor {
        let colors = resolvedPalette ?? palette
        // Unmeasured is dashed neutral; measured zero retains a fine track.
        return (available ? colors.arcs[index].withAlphaComponent(colors.trackAlpha) : colors.unknown).cgColor
    }

    func refreshAppearance(dark: Bool? = nil, solid: Bool? = nil) {
        let colors = if let dark, let solid {
            Palette.make(dark:dark,solid:solid,accent:LiquidGlassTokens.cyanAccent)
        } else { palette }
        resolvedPalette = colors
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for i in tracks.indices {
            tracks[i].strokeColor=trackColor(index:i,available:usage?.values[i] != nil)
            arcs[i].strokeColor=colors.arcs[i].cgColor
            values[i].textColor=colors.arcs[i]
            labels[i].textColor=colors.label
        }
        CATransaction.commit()
        if FinderMotion.shouldReduceMotion { clearAnimations() }
    }

    func clearAnimations() { arcs.forEach { $0.removeAllAnimations() } }
    func reset() { usage = nil; clearAnimations() }
}

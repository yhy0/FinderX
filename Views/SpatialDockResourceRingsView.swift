import AppKit
import QuartzCore

/// Three concentric utilization rings: outer CPU, middle RAM, inner GPU.
/// The compact capsule is visual only; hover reveals aligned metric columns
/// and precise values. A dashed neutral track is unavailable, not zero.
@MainActor
final class SpatialDockResourceRingsView: NSView {
    static let dockHeight: CGFloat = 44
    static let compactWidth: CGFloat = dockHeight
    static let expandedWidth: CGFloat = 174
    static let metricLabels = ["CPU", "RAM", "GPU"]
    /// Resource load is not the same thing as a sustained pressure alarm.
    /// Match the dashboard's per-resource warning thresholds; RAM uses actual
    /// kernel pressure, not the percentage of memory currently occupied.
    enum LoadTone: Equatable {
        case normal, warning, critical, unavailable

        static func forMetric(_ index: Int, usage: SpatialDockResourceUsage?) -> LoadTone {
            guard let usage, let value = usage.values[index] else { return .unavailable }
            switch index {
            case 0: return value >= 80 ? .critical : value >= 75 ? .warning : .normal
            case 1:
                switch usage.memoryPressure {
                case .critical: return .critical
                case .warning: return .warning
                default: return .normal
                }
            default: return value >= 85 ? .critical : value >= 80 ? .warning : .normal
            }
        }
    }

    /// High-clarity chart accents in blue, mint and fresh lime. Orange/red
    /// are reserved for actual warning states. Normal numeric text remains
    /// native foreground ink; each thin track retains its metric identity.
    /// One native glass rail supplies refraction: don't add a coloured fill
    /// or a second material behind the rings.
    struct Palette {
        let shell: NSColor
        let border: NSColor
        let label: NSColor
        let arcs: [NSColor]
        let valueInks: [NSColor]
        let warningArc: NSColor
        let warningInk: NSColor
        let criticalArc: NSColor
        let criticalInk: NSColor
        let unknown: NSColor
        let trackAlpha: CGFloat

        static func make(dark: Bool, solid: Bool) -> Palette {
            let surface = LiquidGlassTokens.DockActivitySurface(dark:dark,solid:solid)
            let appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            var palette: Palette?
            appearance?.performAsCurrentDrawingAppearance {
                // Coordinated blue/mint/lime ramp, rather than unrelated
                // saturated swatches. The two modes have separate source
                // tones because luminous ink and printed ink differ.
                func rgb(_ hex: UInt32) -> NSColor {
                    NSColor(srgbRed:CGFloat((hex >> 16) & 255)/255,
                            green:CGFloat((hex >> 8) & 255)/255,
                            blue:CGFloat(hex & 255)/255,alpha:1)
                }
                let tones: [UInt32] = dark
                    ? [0x76A4F6, 0x53DDB6, 0xC3E85D]
                    : [0x2867C7, 0x008A72, 0x77931C]
                // Graphical indicators and text have different contrast
                // requirements. Exceed the 3:1 graphic minimum with 3.5:1,
                // and retain the stronger 4.5:1 for high contrast mode.
                let graphicContrast: CGFloat = solid ? 4.5 : 3.5
                let arcs = tones.map { surface.readable(rgb($0),minimum:graphicContrast) }
                let values = Array(repeating:surface.primary,count:3)
                palette = .init(shell:surface.shell,border:surface.border,label:surface.secondary,
                                arcs:arcs,valueInks:values,
                                warningArc:surface.readable(.systemOrange,minimum:graphicContrast),
                                warningInk:surface.readable(.systemOrange),
                                criticalArc:surface.readable(.systemRed,minimum:graphicContrast),
                                criticalInk:surface.readable(.systemRed),
                                unknown:surface.secondary.withAlphaComponent(solid ? 0.60 : 0.40),
                                trackAlpha:solid ? 0.32 : 0.18)
            }
            // Aqua and Dark Aqua are built into AppKit; a neutral fallback
            // still keeps unavailable/normal states readable if resolution fails.
            return palette ?? .init(shell:surface.shell,border:surface.border,label:surface.secondary,
                                    arcs:Array(repeating:surface.primary,count:3),
                                    valueInks:Array(repeating:surface.primary,count:3),
                                    warningArc:surface.readable(.systemOrange),warningInk:surface.readable(.systemOrange),
                                    criticalArc:surface.readable(.systemRed),criticalInk:surface.readable(.systemRed),
                                    unknown:surface.secondary.withAlphaComponent(0.40),trackAlpha:0.18)
        }

        func ink(index: Int, tone: LoadTone, text: Bool) -> NSColor {
            switch tone {
            case .normal: return text ? valueInks[index] : arcs[index]
            case .warning: return text ? warningInk : warningArc
            case .critical: return text ? criticalInk : criticalArc
            case .unavailable: return label
            }
        }
    }
    private var palette: Palette {
        Palette.make(dark: isDarkAppearance,
                     solid: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }
    private var resolvedPalette: Palette?
    private var tracks: [CAShapeLayer] = []
    private var arcs: [CAShapeLayer] = []
    private var values: [NSTextField] = []
    private var labels: [NSTextField] = []
    private var usage: SpatialDockResourceUsage?
    private var wide = false
    var preservesCompactLeadingInset = false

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
            if LoadTone.forMetric(i,usage:previous) != LoadTone.forMetric(i,usage:next) || previous == nil {
                applyTints(index:i, colors:resolvedPalette ?? palette)
            }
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
        // Fine, evenly spaced rings retain air even in the 44pt square resting slot.
        // Expansion uses three two-line columns, aligned to shared baselines
        // and optical margins instead of three cramped horizontal rows.
        let art = min(34,bounds.height-8,bounds.width-10)
        guard art > 15 else { return }
        let line = art * 3.2 / 34
        let separation = art * 5.1 / 34
        let radius = (art-line)/2
        let expandedX = preservesCompactLeadingInset ? bounds.minX + Self.compactWidth / 2 : 26
        let center = CGPoint(x:wide ? expandedX : bounds.midX, y:bounds.midY)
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

    private func applyTints(index: Int, colors: Palette) {
        let tone = LoadTone.forMetric(index,usage:usage)
        tracks[index].strokeColor=trackColor(index:index,available:tone != .unavailable)
        arcs[index].strokeColor=colors.ink(index:index,tone:tone,text:false).cgColor
        values[index].textColor=colors.ink(index:index,tone:tone,text:true)
    }

    func refreshAppearance(dark: Bool? = nil, solid: Bool? = nil) {
        let colors = if let dark, let solid {
            Palette.make(dark:dark,solid:solid)
        } else { palette }
        resolvedPalette = colors
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for i in tracks.indices {
            applyTints(index:i, colors:colors)
            labels[i].textColor=colors.label
        }
        CATransaction.commit()
        if FinderMotion.shouldReduceMotion { clearAnimations() }
    }

    func clearAnimations() { arcs.forEach { $0.removeAllAnimations() } }
    func reset() { usage = nil; clearAnimations() }
}

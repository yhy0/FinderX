import AppKit
import QuartzCore

/// Reusable Bencho Context Meter-style single-row color-coded proportional segmented bar.
/// Renders proportional segments with subtle gaps, hover tooltip breakdown, and compact inline legend pills.
final class SegmentedMeterBarView: NSView {
    struct Segment: Equatable {
        let id: String
        let label: String
        let value: Double
        let formattedValue: String
        let color: NSColor

        init(id: String, label: String, value: Double, formattedValue: String, color: NSColor) {
            self.id = id
            self.label = label
            self.value = value.isFinite ? max(0, value) : 0
            self.formattedValue = formattedValue
            self.color = color
        }
    }

    private(set) var segments: [Segment] = []
    private var totalCapacity: Double?
    private var barHeight: CGFloat = 7
    private var showsLegend: Bool = true
    private var emptyPlaceholderText: String = ""

    private let trackContainer = NSView()
    private var segmentLayers: [CALayer] = []
    private let legendStack = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var trackHeightConstraint: NSLayoutConstraint?

    override var isFlipped: Bool { true }

    init(barHeight: CGFloat = 7, showsLegend: Bool = true) {
        self.barHeight = barHeight
        self.showsLegend = showsLegend
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)

        trackContainer.wantsLayer = true
        trackContainer.translatesAutoresizingMaskIntoConstraints = false
        trackContainer.layer?.cornerRadius = barHeight / 2
        trackContainer.layer?.masksToBounds = true
        addSubview(trackContainer)

        legendStack.orientation = .horizontal
        legendStack.alignment = .centerY
        legendStack.distribution = .gravityAreas
        legendStack.spacing = 10
        legendStack.translatesAutoresizingMaskIntoConstraints = false
        legendStack.isHidden = !showsLegend
        addSubview(legendStack)

        emptyLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        emptyLabel.textColor = LiquidGlassTokens.readableSecondaryText
        emptyLabel.lineBreakMode = .byTruncatingTail
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        let hConstraint = trackContainer.heightAnchor.constraint(equalToConstant: barHeight)
        trackHeightConstraint = hConstraint

        var constraints: [NSLayoutConstraint] = [
            trackContainer.topAnchor.constraint(equalTo: topAnchor),
            trackContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            trackContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            hConstraint,
        ]

        if showsLegend {
            constraints.append(contentsOf: [
                legendStack.topAnchor.constraint(equalTo: trackContainer.bottomAnchor, constant: 5),
                legendStack.leadingAnchor.constraint(equalTo: leadingAnchor),
                legendStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                legendStack.bottomAnchor.constraint(equalTo: bottomAnchor),
                emptyLabel.topAnchor.constraint(equalTo: trackContainer.bottomAnchor, constant: 4),
                emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
                emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            ])
        } else {
            constraints.append(trackContainer.bottomAnchor.constraint(equalTo: bottomAnchor))
        }

        NSLayoutConstraint.activate(constraints)
        applyAppearance()
    }

    func update(
        segments: [Segment],
        totalCapacity: Double? = nil,
        emptyText: String = "",
        animated: Bool = true
    ) {
        let active = segments.filter { $0.value > 0 }
        let capacity = totalCapacity.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        guard active != self.segments || capacity != self.totalCapacity || emptyText != self.emptyPlaceholderText else { return }
        let legendChanged = active != self.segments || emptyText != self.emptyPlaceholderText
        self.segments = active
        self.totalCapacity = capacity
        self.emptyPlaceholderText = emptyText

        if legendChanged { rebuildLegend() }
        updateTooltip()
        layoutSegmentLayers(animated: animated && !FinderMotion.shouldReduceMotion)
    }

    override func layout() {
        super.layout()
        layoutSegmentLayers(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        // Re-resolve dynamic segment colors in legend, not just the track.
        rebuildLegend()
        layoutSegmentLayers(animated: false)
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            trackContainer.layer?.backgroundColor = (
                isDark
                    ? NSColor.white.withAlphaComponent(0.08)
                    : NSColor.black.withAlphaComponent(0.065)
            ).cgColor
        }
    }

    private func layoutSegmentLayers(animated: Bool) {
        let bounds = trackContainer.bounds
        guard bounds.width > 1, bounds.height > 0 else { return }

        let active = segments.filter { $0.value > 0 }
        let sum = active.reduce(0.0) { $0 + $1.value }
        let denominator = max(totalCapacity ?? sum, sum)

        // Reuse or recreate layers to match segment count
        while segmentLayers.count > active.count {
            segmentLayers.removeLast().removeFromSuperlayer()
        }
        while segmentLayers.count < active.count {
            let layer = CALayer()
            layer.cornerRadius = min(2.0, barHeight / 2)
            trackContainer.layer?.addSublayer(layer)
            segmentLayers.append(layer)
        }

        guard denominator > 0, !active.isEmpty else { return }

        let gap: CGFloat = active.count > 1 ? 2.0 : 0.0
        let totalGap = gap * CGFloat(max(0, active.count - 1))
        let usableWidth = max(0, bounds.width - totalGap)
        let fillFraction = min(1.0, sum / denominator)
        let totalFillWidth = usableWidth * CGFloat(fillFraction)

        // Exact occupied fraction; tiny segments must not inflate the
        // total occupied space. Hover/AX expose every nonzero category.
        let widths = active.map { seg -> CGFloat in
            totalFillWidth * CGFloat(seg.value / max(sum, 1e-9))
        }

        CATransaction.begin()
        if !animated {
            CATransaction.setDisableActions(true)
        } else {
            CATransaction.setAnimationDuration(FinderMotion.Duration.standard)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            var cursorX: CGFloat = 0
            for (index, seg) in active.enumerated() {
                let layer = segmentLayers[index]
                let w = widths[index]
                layer.frame = CGRect(x: cursorX, y: 0, width: w, height: bounds.height)
                layer.backgroundColor = seg.color.cgColor
                cursorX += w + gap
            }
        }
        CATransaction.commit()
    }

    private func rebuildLegend() {
        guard showsLegend else { return }
        legendStack.arrangedSubviews.forEach {
            legendStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        if segments.isEmpty {
            legendStack.isHidden = true
            emptyLabel.stringValue = emptyPlaceholderText
            emptyLabel.isHidden = emptyPlaceholderText.isEmpty
            return
        }

        emptyLabel.isHidden = true
        legendStack.isHidden = false

        let visibleSegments = Array(segments.prefix(5))
        for seg in visibleSegments {
            let item = NSStackView()
            item.orientation = .horizontal
            item.alignment = .centerY
            item.spacing = 4
            item.translatesAutoresizingMaskIntoConstraints = false

            let dot = NSView()
            dot.wantsLayer = true
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.layer?.cornerRadius = 3
            effectiveAppearance.performAsCurrentDrawingAppearance {
                dot.layer?.backgroundColor = seg.color.cgColor
            }
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 6),
                dot.heightAnchor.constraint(equalToConstant: 6),
            ])

            let text = NSTextField(labelWithString: "\(seg.label) \(seg.formattedValue)")
            text.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            text.textColor = LiquidGlassTokens.readableSecondaryText
            text.lineBreakMode = .byTruncatingTail
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            item.addArrangedSubview(dot)
            item.addArrangedSubview(text)
            legendStack.addArrangedSubview(item)
        }
    }

    private func updateTooltip() {
        guard !segments.isEmpty else {
            toolTip = emptyPlaceholderText.isEmpty ? nil : emptyPlaceholderText
            setAccessibilityValue(emptyPlaceholderText)
            return
        }
        let sum = segments.reduce(0.0) { $0 + $1.value }
        let denominator = max(sum, totalCapacity ?? sum)
        let lines = segments.map { seg -> String in
            let ratio = denominator > 0 ? seg.value / denominator : 0
            let pct = ratio.isFinite ? Int((ratio * 100.0).rounded()) : 0
            return "\(seg.label): \(seg.formattedValue) (\(pct)%)"
        }
        toolTip = lines.joined(separator: "\n")
        setAccessibilityValue(toolTip)
    }
}

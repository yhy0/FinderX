import AppKit
import QuartzCore

/// A single camera-connected black silhouette. Compact shoulders give way
/// to the controls inside the same silhouette; never stack a second capsule.
@MainActor
final class IslandNotchHeaderView: NSView {
    var geometry: IslandNotchGeometry? { didSet { needsLayout = true } }
    private let shape = CAShapeLayer()
    private let icon = NSImageView()
    private let trailing = NSTextField(labelWithString: "")
    private let artwork = NSImageView()
    private let trailingIcon = NSImageView()
    private var trailingSymbol: String?
    // Tiny version of the existing vinyl treatment. All motion is composited
    // by Core Animation; no timer, audio capture or per-frame AppKit work.
    private let record = CAGradientLayer()
    private let recordLabel = CALayer()
    private let spindle = CALayer()
    private let grooves = (0..<3).map { _ in CALayer() }
    private let waveBars = (0..<5).map { _ in CALayer() }
    private var mediaPlaying: Bool?
    private var mediaSource: SpatialMediaSource?
    var showsShoulders = true { didSet { if oldValue != showsShoulders { refreshShoulderVisibility() } } }
    var onPress: (() -> Void)?
    private var interactive = false
    private var lastSymbol: String?
    private var lastArtwork: Data?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        shape.fillColor = NSColor.black.cgColor
        layer?.addSublayer(shape)
        record.type = .conic
        record.startPoint = CGPoint(x: 0.5, y: 0.5)
        record.endPoint = CGPoint(x: 1, y: 0.5)
        record.colors = [0.08, 0.29, 0.12, 0.06, 0.09, 0.31, 0.13, 0.06, 0.08].map {
            NSColor(calibratedWhite: $0, alpha: 1).cgColor
        }
        record.borderWidth = 0.5
        record.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        record.masksToBounds = true
        record.isHidden = true
        layer?.addSublayer(record)
        for groove in grooves {
            groove.borderColor = NSColor.black.withAlphaComponent(0.35).cgColor
            groove.borderWidth = 0.5
            record.addSublayer(groove)
        }
        recordLabel.backgroundColor = SpatialDockMediaPill.playbackAccent(for: nil).cgColor
        spindle.backgroundColor = NSColor(calibratedWhite: 0.1, alpha: 1).cgColor
        recordLabel.addSublayer(spindle)
        record.addSublayer(recordLabel)
        for bar in waveBars {
            bar.backgroundColor = SpatialDockMediaPill.playbackAccent(for: nil).cgColor
            bar.cornerRadius = 1
            bar.isHidden = true
            layer?.addSublayer(bar)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionPreferenceChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        for view in [icon, artwork, trailing, trailingIcon] { addSubview(view) }
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = .white
        trailingIcon.imageScaling = .scaleProportionallyDown
        trailingIcon.contentTintColor = .white
        trailingIcon.isHidden = true
        artwork.imageScaling = .scaleProportionallyUpOrDown
        artwork.wantsLayer = true
        artwork.layer?.cornerRadius = 5
        artwork.layer?.cornerCurve = .continuous
        artwork.layer?.masksToBounds = true
        trailing.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        trailing.textColor = .white
        trailing.alignment = .center
        trailing.lineBreakMode = .byTruncatingTail
        trailing.maximumNumberOfLines = 1
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }

    func update(symbol: String, value: String, title: String, artworkData: Data? = nil,
                interactive: Bool = false, trailingSymbol: String? = nil, mediaPlaying: Bool? = nil,
                mediaSource: SpatialMediaSource? = nil) {
        self.mediaPlaying = mediaPlaying
        if self.mediaSource != mediaSource {
            self.mediaSource = mediaSource
            let accent = SpatialDockMediaPill.playbackAccent(for: mediaSource).cgColor
            CATransaction.begin(); CATransaction.setDisableActions(true)
            recordLabel.backgroundColor = accent
            for bar in waveBars { bar.backgroundColor = accent }
            CATransaction.commit()
        }
        self.interactive = interactive
        setAccessibilityRole(interactive ? .button : .staticText)
        if lastSymbol != symbol {
            lastSymbol = symbol
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        }
        if lastArtwork != artworkData {
            lastArtwork = artworkData
            artwork.image = artworkData.flatMap(NSImage.init(data:))
        }
        if self.trailingSymbol != trailingSymbol {
            self.trailingSymbol = trailingSymbol
            trailingIcon.image = trailingSymbol.flatMap {
                NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            }
        }
        refreshShoulderVisibility()
        if trailing.stringValue != value {
            trailing.stringValue = value
            setAccessibilityValue(value)
        }
        if toolTip != title {
            toolTip = title
            setAccessibilityLabel(title)
        }
    }

    private func refreshShoulderVisibility() {
        let isMedia = mediaPlaying != nil
        artwork.isHidden = !showsShoulders || artwork.image == nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        record.isHidden = !showsShoulders || !isMedia || artwork.image != nil
        for bar in waveBars { bar.isHidden = !showsShoulders || mediaPlaying != true }
        CATransaction.commit()
        icon.isHidden = !showsShoulders || artwork.image != nil || isMedia
        trailingIcon.isHidden = !showsShoulders || trailingSymbol == nil || mediaPlaying == true
        trailing.isHidden = !showsShoulders || trailingSymbol != nil || isMedia
        setAccessibilityElement(showsShoulders)
        refreshMediaMotion()
    }

    override func layout() {
        super.layout()
        guard let geometry, bounds.height > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = geometry.silhouette(in: CGRect(origin: .zero, size: bounds.size))
        CATransaction.commit()
        let regions = geometry.shoulders(in: bounds.width)
        let h = geometry.height
        let y = bounds.height - h
        let size: CGFloat = min(20, h-8)
        let iconRect = CGRect(x: regions.left.midX-size/2, y: y+(h-size)/2, width: size, height: size)
        icon.frame = iconRect; artwork.frame = iconRect
        CATransaction.begin(); CATransaction.setDisableActions(true)
        record.bounds = CGRect(origin: .zero, size: iconRect.size)
        record.position = CGPoint(x: iconRect.midX, y: iconRect.midY)
        record.cornerRadius = size/2
        for (i, groove) in grooves.enumerated() {
            let inset = size * CGFloat(i+1) * 0.10
            groove.frame = record.bounds.insetBy(dx: inset, dy: inset)
            groove.cornerRadius = groove.bounds.width/2
        }
        recordLabel.frame = record.bounds.insetBy(dx: size*0.29, dy: size*0.29)
        recordLabel.cornerRadius = recordLabel.bounds.width/2
        spindle.frame = recordLabel.bounds.insetBy(dx: recordLabel.bounds.width*0.36, dy: recordLabel.bounds.height*0.36)
        spindle.cornerRadius = spindle.bounds.width/2
        let barHeight = min(14, h-8)
        for (i, bar) in waveBars.enumerated() {
            bar.position = CGPoint(x: regions.right.midX + CGFloat(i-2)*3.3, y: y+h/2)
            bar.bounds = CGRect(x: 0, y: 0, width: 2, height: barHeight * [0.42,0.76,1,0.66,0.38][i])
        }
        CATransaction.commit()
        trailing.frame = CGRect(x: regions.right.minX+1, y: y+(h-17)/2,
                               width: regions.right.width-2, height: 17)
        trailingIcon.frame = CGRect(x: regions.right.midX-size/2, y: y+(h-size)/2,
                                   width: size, height: size)
    }

    @objc private func motionPreferenceChanged() { refreshMediaMotion() }

    func refreshMediaMotion() {
        guard showsShoulders, !isHidden, window?.isVisible == true,
              mediaPlaying == true, !FinderMotion.shouldReduceMotion else {
            stopMediaMotion()
            return
        }
        if !record.isHidden, record.animation(forKey: "island.vinyl") == nil {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0; spin.toValue = -2 * Double.pi
            spin.duration = 8; spin.repeatCount = .infinity
            spin.timingFunction = CAMediaTimingFunction(name: .linear)
            record.add(spin, forKey: "island.vinyl")
        } else if record.isHidden { record.removeAnimation(forKey: "island.vinyl") }
        for (i, bar) in waveBars.enumerated() where !bar.isHidden {
            guard bar.animation(forKey: "island.playing") == nil else { continue }
            let pulse = CAKeyframeAnimation(keyPath: "transform.scale.y")
            pulse.values = [0.45,0.9,0.34,1,0.64,0.45]
            pulse.calculationMode = .cubic
            pulse.duration = [1.31,1.07,1.39,1.19,1.47][i]
            pulse.timeOffset = Double(i)*0.19
            pulse.repeatCount = .infinity
            bar.add(pulse, forKey: "island.playing")
        }
    }

    func stopMediaMotion() {
        record.removeAnimation(forKey: "island.vinyl")
        for bar in waveBars { bar.removeAnimation(forKey: "island.playing") }
    }

    #if DEBUG
    var fixtureVisibleMediaBars: Int { waveBars.filter { !$0.isHidden }.count }
    var fixtureAnimatingMediaBars: Int { waveBars.filter { $0.animation(forKey: "island.playing") != nil }.count }
    var fixtureVinylVisible: Bool { !record.isHidden }
    var fixtureMediaInk: NSColor? { recordLabel.backgroundColor.flatMap(NSColor.init(cgColor:)) }
    var fixtureVinylFrame: CGRect { record.frame }
    var fixtureWaveFrames: [CGRect] { waveBars.map(\.frame) }
    var fixtureSilhouette: CGPath? { shape.path }
    var fixtureVisibleShoulderSymbols: Int { [icon, artwork, trailingIcon].filter { !$0.isHidden }.count + (record.isHidden ? 0 : 1) + (waveBars.allSatisfy(\.isHidden) ? 0 : 1) }
    var fixtureVisibleValue: String? { trailing.isHidden ? nil : trailing.stringValue }
    #endif

    override func mouseUp(with event: NSEvent) { if interactive { onPress?() } }
    override func accessibilityPerformPress() -> Bool {
        guard interactive, let onPress else { return false }; onPress(); return true
    }
}

/// A single tracking region across the header and body prevents collapse
/// when the mouse travels from a shoulder into an expanded micro-control.
@MainActor
final class IslandHoverRootView: NSView {
    var tracksIsland = false
    var attached = false
    var bodyVisible = true
    var headerHeight: CGFloat = 0
    var bodyTargetSize: CGSize = .zero
    var stackBottomInset: CGFloat = 0
    weak var header: IslandNotchHeaderView?
    weak var body: NSView?
    override func layout() {
        super.layout()
        header?.frame = bounds
        if bodyVisible {
            if attached {
                // Keep controls laid out at their final metrics during morph;
                // root clips the intermediate frame to its real window.
                let width = max(1, bodyTargetSize.width)
                let height = max(1, bodyTargetSize.height)
                body?.frame = CGRect(x: (bounds.width-width)/2,
                    y: bounds.height-headerHeight-height, width: width, height: height)
            } else if stackBottomInset > 0 {
                body?.frame = CGRect(
                    x: 0,
                    y: stackBottomInset,
                    width: bounds.width,
                    height: max(1, bounds.height - stackBottomInset)
                )
            } else {
                body?.frame = bounds
            }
        }
    }
    var onHover: ((Bool) -> Void)?
    var onScrollWheel: ((CGFloat) -> Void)?
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let region = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                   owner: self)
        addTrackingArea(region)
        area = region
    }
    override func mouseEntered(with event: NSEvent) { if tracksIsland { onHover?(true) } }
    override func mouseExited(with event: NSEvent) { if tracksIsland { onHover?(false) } }
    override func scrollWheel(with event: NSEvent) {
        if AppSettings.shared.dynamicIslandHUDEnabled,
           AppSettings.shared.islandScrollVolumeEnabled,
           abs(event.scrollingDeltaY) > 0.1 {
            onScrollWheel?(event.scrollingDeltaY)
            return
        }
        super.scrollWheel(with: event)
    }
}

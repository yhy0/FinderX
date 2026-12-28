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
        for view in [icon, artwork, trailing, trailingIcon] { addSubview(view) }
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = .white
        trailingIcon.imageScaling = .scaleProportionallyDown
        trailingIcon.contentTintColor = .white
        trailingIcon.isHidden = true
        artwork.imageScaling = .scaleProportionallyUpOrDown
        artwork.wantsLayer = true
        artwork.layer?.cornerRadius = 5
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
                interactive: Bool = false, trailingSymbol: String? = nil) {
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
        artwork.isHidden = !showsShoulders || artwork.image == nil
        icon.isHidden = !showsShoulders || artwork.image != nil
        trailingIcon.isHidden = !showsShoulders || trailingSymbol == nil
        trailing.isHidden = !showsShoulders || trailingSymbol != nil
        setAccessibilityElement(showsShoulders)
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
        trailing.frame = CGRect(x: regions.right.minX+1, y: y+(h-17)/2,
                               width: regions.right.width-2, height: 17)
        trailingIcon.frame = CGRect(x: regions.right.midX-size/2, y: y+(h-size)/2,
                                   width: size, height: size)
    }

    #if DEBUG
    var fixtureSilhouette: CGPath? { shape.path }
    var fixtureVisibleShoulderSymbols: Int { [icon, artwork, trailingIcon].filter { !$0.isHidden }.count }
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
}

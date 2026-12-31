import AppKit
import Foundation
import QuartzCore

/// Interactive squarified treemap. Native keyed tile layers are retained across drill
/// transitions; only scalar presentation geometry is sampled, never a full view bitmap.
@MainActor
final class SpaceTreemapView: NSView {
    private enum TileKey: Hashable { case entry(URL), other }
    private struct TileData {
        let key: TileKey
        let entry: DirectorySpaceReport.Entry?
        let bytes: Int64
        let title: String
        let color: NSColor
        let sizeText: String
    }
    private struct Tile { let data: TileData; let rect: NSRect }
    private struct Geometry { let rect: CGRect; let opacity: Float }
    private final class TileVisual {
        let root = CALayer()
        let title = CATextLayer()
        let size = CATextLayer()
        init() {
            root.masksToBounds = true
            root.cornerCurve = .continuous
            root.isGeometryFlipped = true
            for text in [title, size] {
                text.alignmentMode = .left
                text.truncationMode = .end
                text.isWrapped = false
                root.addSublayer(text)
            }
            let nameFont = NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
            title.font = nameFont; title.fontSize = nameFont.pointSize
            let sizeFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            size.font = sizeFont; size.fontSize = sizeFont.pointSize
        }
    }

    private let tileHost = CALayer()
    private var entries: [DirectorySpaceReport.Entry] = []
    private var tiles: [Tile] = []
    private var visuals: [TileKey: TileVisual] = [:]
    private var preparedBefore: [TileKey: Geometry]?
    private var activeInitialGeometry: [TileKey: Geometry] = [:]
    private var committedAt: CFTimeInterval = 0
    private var generation: Int = 0
    private var isDrilling = false
    private var selectedURLs: Set<URL> = []
    var scanningStatusText: String? { didSet { if oldValue != scanningStatusText && tiles.isEmpty { needsDisplay = true } } }
    private var hoveredKey: TileKey? { didSet { if oldValue != hoveredKey { updateVisualStyles() } } }
    private var trackingAreaRef: NSTrackingArea?

    var onSelect: (([DirectorySpaceReport.Entry]) -> Void)?
    var onDoubleClick: ((DirectorySpaceReport.Entry) -> Void)?
    var onContextMenu: ((DirectorySpaceReport.Entry) -> NSMenu?)?

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        tileHost.isGeometryFlipped = true
        tileHost.masksToBounds = true
        tileHost.cornerRadius = 10
        tileHost.cornerCurve = .continuous
        layer?.addSublayer(tileHost)
    }
    required init?(coder: NSCoder) { nil }

    func update(entries: [DirectorySpaceReport.Entry], selectedURLs: Set<URL>) {
        self.entries = entries.filter { ($0.bytes ?? 0) > 0 }
        self.selectedURLs = selectedURLs
        recomputeTiles()
        refreshTileLayers()
        needsDisplay = true
    }

    func updateSelection(_ urls: Set<URL>) {
        guard urls != selectedURLs else { return }
        selectedURLs = urls
        updateVisualStyles()
    }

    func tileRect(for url: URL) -> NSRect? {
        tiles.first(where: { $0.data.key == .entry(url.standardizedFileURL) })?.rect
    }
    var otherListedTileRect: NSRect? { tiles.first(where: { $0.data.key == .other })?.rect }
    var renderedTileCount: Int { tiles.count }
    var retainedTileLayerCount: Int { visuals.count }
    var hasInFlightDrill: Bool { isDrilling || preparedBefore != nil }

    /// Freeze only the old tile rectangles and opacity before replacing the model. Existing
    /// visuals stay in their native layer tree, so a reversal does not allocate a texture.
    func prepareDrillTransition() {
        guard !FinderMotion.shouldReduceMotion, window?.isVisible == true, bounds.width > 12, bounds.height > 12 else {
            settleDrillTransition()
            return
        }
        generation &+= 1
        var before: [TileKey: Geometry] = [:]
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (key, visual) in visuals {
            let initial = activeInitialGeometry[key]
            let p = isDrilling ? visual.root.presentation() : nil
            let useInitial = isDrilling && (p == nil || CACurrentMediaTime()-committedAt < 1.0/120.0)
            let rect = useInitial ? initial?.rect ?? visual.root.frame : p?.frame ?? visual.root.frame
            let opacity = useInitial ? initial?.opacity ?? visual.root.opacity : p?.opacity ?? visual.root.opacity
            visual.root.removeAllAnimations()
            guard opacity > 0.015, rect.width > 0.5, rect.height > 0.5 else {
                visual.root.removeFromSuperlayer(); continue
            }
            // Restrict to two generations of visible tiles; rapid reversal cannot accumulate old layers.
            before[key] = Geometry(rect: rect, opacity: opacity)
            visual.root.frame = rect
            visual.root.opacity = opacity
        }
        if before.count > 96 {
            let keep = Set(before.sorted { $0.value.opacity > $1.value.opacity }.prefix(96).map(\.key))
            before = before.filter { keep.contains($0.key) }
        }
        for key in Array(visuals.keys) where before[key] == nil {
            visuals.removeValue(forKey: key)?.root.removeFromSuperlayer()
        }
        CATransaction.commit()
        preparedBefore = before
        isDrilling = false
        activeInitialGeometry.removeAll(keepingCapacity: true)
        hoveredKey = nil
        toolTip = nil
    }

    /// Animate model-to-presentation rects around the selected tile. Tile labels remain
    /// unscaled and clipped, rather than stretching a full bitmap of the old treemap.
    func animateDrillTransition(fromRect rawTile: NSRect? = nil, zoomIn: Bool) {
        guard let before = preparedBefore, !FinderMotion.shouldReduceMotion, !before.isEmpty,
              let rawTile, rawTile.width > 1, rawTile.height > 1, bounds.width > 12, bounds.height > 12 else {
            settleDrillTransition(); return
        }
        preparedBefore = nil
        generation &+= 1
        let gen = generation
        isDrilling = true
        let duration = 0.28
        let W = bounds.width, H = bounds.height
        let rw = min(W, max(20, rawTile.width)), rh = min(H, max(20, rawTile.height))
        let midX = min(max(rawTile.midX, rw/2), W-rw/2)
        let midY = min(max(rawTile.midY, rh/2), H-rh/2)
        let sx = max(0.06, min(0.98, rw/W)), sy = max(0.06, min(0.98, rh/H))
        func mapped(_ rect: CGRect, compress: Bool) -> CGRect {
            if compress {
                return CGRect(x: midX + (rect.minX-W/2)*sx, y: midY + (rect.minY-H/2)*sy,
                              width: max(1, rect.width*sx), height: max(1, rect.height*sy))
            }
            let ex = min(6, 1/sx), ey = min(6, 1/sy)
            return CGRect(x: W/2+(rect.minX-midX)*ex, y: H/2+(rect.minY-midY)*ey,
                          width: max(1,rect.width*ex), height: max(1,rect.height*ey))
        }
        let after = Dictionary(uniqueKeysWithValues: tiles.compactMap { tile -> (TileKey, CGRect)? in
            let rect = tile.rect.insetBy(dx: 2, dy: 2)
            guard rect.width > 1, rect.height > 1 else { return nil }
            return (tile.data.key, rect)
        })
        CATransaction.begin(); CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.generation == gen else { return }
            self.settleDrillTransition()
        }
        for key in Set(before.keys).union(after.keys) {
            guard let visual = visuals[key], let anyRect = after[key] ?? before[key]?.rect else { continue }
            let start = before[key] ?? Geometry(rect: mapped(anyRect, compress: zoomIn), opacity: 0)
            let end = after[key] ?? mapped(start.rect, compress: !zoomIn)
            let opacity: Float = after[key] == nil ? 0 : 1
            visual.root.frame = end
            visual.root.opacity = opacity
            visual.root.zPosition = after[key] == nil ? (zoomIn ? 1 : 3) : 2
            activeInitialGeometry[key] = start
            func animate(_ keyPath: String, from: Any, to: Any, timing: CAMediaTimingFunction) {
                let animation = CABasicAnimation(keyPath: keyPath)
                animation.fromValue = from; animation.toValue = to
                animation.duration = duration; animation.timingFunction = timing
                visual.root.add(animation, forKey: "fx.treemap.\(keyPath)")
            }
            animate("position", from: NSValue(point: CGPoint(x: start.rect.midX, y: start.rect.midY)), to: NSValue(point: visual.root.position), timing: FinderMotion.Timing.easeOutExpo)
            animate("bounds", from: NSValue(rect: CGRect(origin: .zero, size: start.rect.size)), to: NSValue(rect: visual.root.bounds), timing: FinderMotion.Timing.easeOutExpo)
            animate("opacity", from: start.opacity, to: opacity, timing: FinderMotion.Timing.easeOut)
        }
        committedAt = CACurrentMediaTime()
        CATransaction.commit()
    }

    func cancelDrillTransition() { settleDrillTransition() }

    private func settleDrillTransition() {
        generation &+= 1
        preparedBefore = nil
        activeInitialGeometry.removeAll(keepingCapacity: true)
        isDrilling = false
        refreshTileLayers()
    }

    private func refreshTileLayers() {
        // A live report may tick during a transition. Finish the old geometry before
        // installing a different layout rather than letting input target stale content.
        if isDrilling {
            let current = Dictionary(uniqueKeysWithValues: tiles.map { ($0.data.key, $0.rect.insetBy(dx: 2, dy: 2)) })
            let geometryMatches = current.allSatisfy { key, rect in
                guard rect.width > 1, rect.height > 1 else { return true }
                guard let visual = visuals[key], visual.root.opacity == 1 else { return false }
                return visual.root.frame == rect
            }
            let liveCount = visuals.values.filter { $0.root.opacity == 1 }.count
            if geometryMatches && liveCount == current.values.filter({ $0.width > 1 && $0.height > 1 }).count {
                updateVisualStyles(); return
            }
            generation &+= 1; isDrilling = false; activeInitialGeometry.removeAll(keepingCapacity: true)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tileHost.frame = bounds
        var live = Set<TileKey>()
        for tile in tiles {
            let rect = tile.rect.insetBy(dx: 2, dy: 2)
            guard rect.width > 1, rect.height > 1 else { continue }
            let key = tile.data.key
            live.insert(key)
            let visual = visuals[key] ?? TileVisual()
            if visuals[key] == nil { visuals[key] = visual; tileHost.addSublayer(visual.root) }
            visual.root.removeAllAnimations()
            if preparedBefore?[key] == nil { visual.root.frame = rect; visual.root.opacity = 1 }
            visual.root.zPosition = 0
            configure(visual, for: tile, finalSize: rect.size)
        }
        if preparedBefore == nil {
            for key in Array(visuals.keys) where !live.contains(key) { visuals.removeValue(forKey: key)?.root.removeFromSuperlayer() }
        }
        CATransaction.commit()
    }

    private func configure(_ visual: TileVisual, for tile: Tile, finalSize: CGSize) {
        let scale = window?.backingScaleFactor ?? 2
        visual.title.contentsScale = scale; visual.size.contentsScale = scale
        visual.title.string = tile.data.title
        visual.size.string = tile.data.sizeText
        visual.title.frame = CGRect(x: 6, y: 5, width: max(0,finalSize.width-12), height: 15)
        visual.size.frame = CGRect(x: 6, y: 21, width: max(0,finalSize.width-12), height: 14)
        visual.title.isHidden = finalSize.width < 54 || finalSize.height < 26
        visual.size.isHidden = finalSize.width < 54 || finalSize.height < 40
        visual.root.cornerRadius = min(6,min(finalSize.width,finalSize.height)*0.25)
        visual.root.cornerCurve = .continuous
        style(visual, for: tile)
    }

    private func style(_ visual: TileVisual, for tile: Tile) {
        let isDark = isDarkAppearance
        let selected = tile.data.entry.map { selectedURLs.contains($0.url.standardizedFileURL) } ?? false
        let hovered = tile.data.key == hoveredKey
        let alpha: CGFloat = selected ? (isDark ? 0.62 : 0.50) : hovered ? (isDark ? 0.44 : 0.34) : (isDark ? 0.28 : 0.20)
        visual.root.backgroundColor = tile.data.color.withAlphaComponent(alpha).cgColor
        visual.root.borderColor = (selected ? NSColor.controlAccentColor : tile.data.color.withAlphaComponent(isDark ? 0.55 : 0.45)).cgColor
        visual.root.borderWidth = selected ? 2 : 0.75
        visual.title.foregroundColor = NSColor.labelColor.cgColor
        visual.size.foregroundColor = NSColor.secondaryLabelColor.cgColor
    }

    private func updateVisualStyles() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for tile in tiles { if let visual = visuals[tile.data.key] { style(visual, for: tile) } }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        recomputeTiles()
        refreshTileLayers()
        needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateVisualStyles(); needsDisplay = true }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refreshTileLayers() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { settleDrillTransition() }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingAreaRef, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect])
    }
    override func mouseMoved(with event: NSEvent) {
        guard !isDrilling, preparedBefore == nil else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let tile = tiles.first { $0.rect.contains(pt) }
        hoveredKey = tile?.data.key
        if let e = tile?.data.entry { toolTip = "\(e.url.lastPathComponent) · \(e.measuredSize)\n\(e.url.path)" }
        else { toolTip = tile.map { "\($0.data.title) · \($0.data.sizeText)" } }
    }
    override func mouseExited(with event: NSEvent) { hoveredKey = nil }
    override func mouseDown(with event: NSEvent) {
        // CALayer presentation geometry is not NSView hit-test geometry. Consume the
        // first click that settles an in-flight transition; never act on a different tile.
        if isDrilling || preparedBefore != nil { settleDrillTransition(); return }
        let pt = convert(event.locationInWindow, from: nil)
        guard let tile = tiles.first(where: { $0.rect.contains(pt) }) else {
            selectedURLs = []; onSelect?([]); updateVisualStyles(); return
        }
        guard let entry = tile.data.entry else { return } // Other is not a filesystem item.
        if event.clickCount == 2 { onDoubleClick?(entry); return }
        selectedURLs = [entry.url.standardizedFileURL]; onSelect?([entry]); updateVisualStyles()
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        if isDrilling || preparedBefore != nil { settleDrillTransition(); return nil }
        let pt = convert(event.locationInWindow, from: nil)
        guard let entry = tiles.first(where: { $0.rect.contains(pt) })?.data.entry else { return nil }
        if !selectedURLs.contains(entry.url.standardizedFileURL) {
            selectedURLs = [entry.url.standardizedFileURL]; onSelect?([entry]); updateVisualStyles()
        }
        return onContextMenu?(entry)
    }

    private func recomputeTiles() {
        tiles.removeAll(keepingCapacity: true)
        let inset = bounds.insetBy(dx: 4, dy: 4)
        guard inset.width > 12, inset.height > 12, !entries.isEmpty else { return }
        // Show at most 48 tiles. If the ranked list contains more, allot the remaining
        // listed bytes to a deliberately non-actionable Other tile (not a fake file path).
        var unique = Set<URL>()
        let sorted = entries.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }.filter { unique.insert($0.url.standardizedFileURL).inserted }
        let explicitCount = sorted.count > 48 ? 47 : 48
        var visible: [TileData] = sorted.prefix(explicitCount).map {
            TileData(key: .entry($0.url.standardizedFileURL), entry: $0, bytes: $0.bytes ?? 0,
                     title: $0.url.lastPathComponent, color: Self.tileColor(for: $0), sizeText: $0.measuredSize)
        }
        if sorted.count > 48 {
            let remainder = sorted.dropFirst(explicitCount).reduce(Double(0)) { $0 + Double(max(0,$1.bytes ?? 0)) }
            let bytes = Int64(min(Double(Int64.max)-1024, remainder))
            visible.append(TileData(key: .other, entry: nil, bytes: bytes,
                                    title: L("其他已列项目", "Other listed items"), color: .systemGray,
                                    sizeText: FileItem.formattedSize(bytes)))
        }
        let total = visible.reduce(Double(0)) { $0 + Double(max(0,$1.bytes)) }
        guard total > 0 else { return }
        let areas = visible.map { Double(max(1,$0.bytes))/total*Double(inset.width*inset.height) }
        var rects: [(TileData, NSRect)] = []
        squarify(items: Array(zip(visible,areas)), rect: inset, out: &rects)
        tiles = rects.map { Tile(data: $0.0, rect: $0.1) }
    }

    private func squarify(
        items: [(TileData, Double)],
        rect: NSRect,
        out: inout [(TileData, NSRect)]
    ) {
        guard !items.isEmpty, rect.width > 0.5, rect.height > 0.5 else { return }
        if items.count == 1 {
            out.append((items[0].0, rect))
            return
        }

        let shortSide = Double(min(rect.width, rect.height))
        var row: [(TileData, Double)] = [items[0]]
        var rowArea = items[0].1
        var index = 1

        func worstAspect(_ areas: [Double], sum: Double, side: Double) -> Double {
            guard side > 0, sum > 0 else { return .infinity }
            let s2 = side * side
            let sum2 = sum * sum
            var maxRatio = 0.0
            for a in areas where a > 0 {
                let r1 = (s2 * a) / sum2
                let r2 = sum2 / (s2 * a)
                maxRatio = max(maxRatio, max(r1, r2))
            }
            return maxRatio
        }

        while index < items.count {
            let next = items[index]
            let currentWorst = worstAspect(row.map(\.1), sum: rowArea, side: shortSide)
            let candidateWorst = worstAspect(row.map(\.1) + [next.1], sum: rowArea + next.1, side: shortSide)
            if candidateWorst <= currentWorst {
                row.append(next)
                rowArea += next.1
                index += 1
            } else {
                break
            }
        }

        let horizontalSplit = rect.width >= rect.height
        let stripThickness = CGFloat(rowArea / max(1, Double(horizontalSplit ? rect.height : rect.width)))

        var cursor: CGFloat = horizontalSplit ? rect.minY : rect.minX
        for (entry, area) in row {
            let length = stripThickness > 0 ? CGFloat(area / Double(stripThickness)) : 0
            let tileRect: NSRect
            if horizontalSplit {
                tileRect = NSRect(x: rect.minX, y: cursor, width: min(stripThickness, rect.width), height: length)
            } else {
                tileRect = NSRect(x: cursor, y: rect.minY, width: length, height: min(stripThickness, rect.height))
            }
            out.append((entry, tileRect))
            cursor += length
        }

        let remaining: NSRect
        if horizontalSplit {
            let used = min(stripThickness, rect.width)
            remaining = NSRect(x: rect.minX + used, y: rect.minY, width: max(0, rect.width - used), height: rect.height)
        } else {
            let used = min(stripThickness, rect.height)
            remaining = NSRect(x: rect.minX, y: rect.minY + used, width: rect.width, height: max(0, rect.height - used))
        }

        if index < items.count {
            squarify(items: Array(items[index...]), rect: remaining, out: &out)
        }
    }

    private static func tileColor(for entry: DirectorySpaceReport.Entry) -> NSColor {
        if entry.isDirectory && !entry.isPackage {
            return .systemBlue
        }
        if entry.isPackage {
            return .systemIndigo
        }
        switch FileTypeCategory.classify(url: entry.url) {
        case .video: return .systemPurple
        case .images: return .systemPink
        case .audio: return .systemOrange
        case .archives: return .systemYellow
        case .code: return .systemTeal
        case .documents, .others: return .systemGray
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let bg = NSColor.labelColor.withAlphaComponent(isDarkAppearance ? 0.05 : 0.035)
        bg.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        guard tiles.isEmpty else { return }
        let text = scanningStatusText ?? L("暂无可视化数据", "No size data to visualize")
        let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineSpacing = 4
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para
        ]
        let box = (text as NSString).boundingRect(with: NSSize(width: max(120,bounds.width-32),height:120), options: [.usesLineFragmentOrigin,.usesFontLeading], attributes: attrs)
        (text as NSString).draw(in: CGRect(x:(bounds.width-box.width)/2,y:(bounds.height-box.height)/2,width:box.width,height:box.height),withAttributes:attrs)
    }
}

import AppKit
import Foundation

/// Interactive CoreGraphics squarified treemap visualization for directory space breakdown.
@MainActor
final class SpaceTreemapView: NSView {
    private struct Tile {
        let entry: DirectorySpaceReport.Entry
        let rect: NSRect
        let color: NSColor
    }

    private var entries: [DirectorySpaceReport.Entry] = []
    private var tiles: [Tile] = []
    private var selectedURLs: Set<URL> = []
    var scanningStatusText: String? { didSet { if oldValue != scanningStatusText { needsDisplay = true } } }
    private var hoveredIndex: Int? {
        didSet { if oldValue != hoveredIndex { needsDisplay = true } }
    }
    private var trackingAreaRef: NSTrackingArea?

    var onSelect: (([DirectorySpaceReport.Entry]) -> Void)?
    var onDoubleClick: ((DirectorySpaceReport.Entry) -> Void)?
    var onContextMenu: ((DirectorySpaceReport.Entry) -> NSMenu?)?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
    }

    required init?(coder: NSCoder) { nil }

    func update(entries: [DirectorySpaceReport.Entry], selectedURLs: Set<URL>) {
        self.entries = entries.filter { ($0.bytes ?? 0) > 0 }
        self.selectedURLs = selectedURLs
        recomputeTiles()
        needsDisplay = true
    }

    func updateSelection(_ urls: Set<URL>) {
        guard urls != selectedURLs else { return }
        selectedURLs = urls
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        recomputeTiles()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = tiles.firstIndex { $0.rect.contains(pt) }
        hoveredIndex = idx
        if let idx {
            let e = tiles[idx].entry
            toolTip = "\(e.url.lastPathComponent) · \(e.measuredSize)\n\(e.url.path)"
        } else {
            toolTip = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = tiles.firstIndex(where: { $0.rect.contains(pt) }) else {
            selectedURLs = []
            onSelect?([])
            needsDisplay = true
            return
        }
        let entry = tiles[idx].entry
        if event.clickCount == 2 {
            onDoubleClick?(entry)
            return
        }
        selectedURLs = [entry.url.standardizedFileURL]
        onSelect?([entry])
        needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = tiles.firstIndex(where: { $0.rect.contains(pt) }) else { return nil }
        let entry = tiles[idx].entry
        if !selectedURLs.contains(entry.url.standardizedFileURL) {
            selectedURLs = [entry.url.standardizedFileURL]
            onSelect?([entry])
            needsDisplay = true
        }
        return onContextMenu?(entry)
    }

    private func recomputeTiles() {
        tiles.removeAll()
        let insetBounds = bounds.insetBy(dx: 4, dy: 4)
        guard insetBounds.width > 12, insetBounds.height > 12, !entries.isEmpty else { return }

        // Cap visible tiles for legibility; group tail into largest 48 items
        let visible = Array(entries.prefix(48))
        let total = Double(visible.reduce(Int64(0)) { $0 + max(0, $1.bytes ?? 0) })
        guard total > 0 else { return }

        let totalArea = Double(insetBounds.width * insetBounds.height)
        let areas = visible.map { Double(max(1, $0.bytes ?? 1)) / total * totalArea }
        var rects: [(DirectorySpaceReport.Entry, NSRect)] = []
        squarify(items: Array(zip(visible, areas)), rect: insetBounds, out: &rects)

        tiles = rects.map { entry, rect in
            Tile(entry: entry, rect: rect, color: Self.tileColor(for: entry))
        }
    }

    private func squarify(
        items: [(DirectorySpaceReport.Entry, Double)],
        rect: NSRect,
        out: inout [(DirectorySpaceReport.Entry, NSRect)]
    ) {
        guard !items.isEmpty, rect.width > 0.5, rect.height > 0.5 else { return }
        if items.count == 1 {
            out.append((items[0].0, rect))
            return
        }

        let shortSide = Double(min(rect.width, rect.height))
        var row: [(DirectorySpaceReport.Entry, Double)] = [items[0]]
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
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bg = NSColor.labelColor.withAlphaComponent(isDark ? 0.05 : 0.035)
        bg.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()

        if tiles.isEmpty {
            let text = scanningStatusText ?? L("暂无可视化数据", "No size data to visualize")
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineSpacing = 4
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: para
            ]
            let bounding = (text as NSString).boundingRect(
                with: NSSize(width: max(120, bounds.width - 32), height: 120),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            let drawRect = NSRect(
                x: (bounds.width - bounding.width) / 2,
                y: (bounds.height - bounding.height) / 2,
                width: bounding.width,
                height: bounding.height
            )
            (text as NSString).draw(in: drawRect, withAttributes: attrs)
            return
        }

        for (index, tile) in tiles.enumerated() {
            let drawn = tile.rect.insetBy(dx: 2, dy: 2)
            guard drawn.width > 1, drawn.height > 1 else { continue }
            let isSelected = selectedURLs.contains(tile.entry.url.standardizedFileURL)
            let isHovered = hoveredIndex == index

            let baseAlpha: CGFloat
            if isSelected {
                baseAlpha = isDark ? 0.62 : 0.50
            } else if isHovered {
                baseAlpha = isDark ? 0.44 : 0.34
            } else {
                baseAlpha = isDark ? 0.28 : 0.20
            }

            let radius: CGFloat = min(6, min(drawn.width, drawn.height) * 0.25)
            let path = NSBezierPath(roundedRect: drawn, xRadius: radius, yRadius: radius)
            tile.color.withAlphaComponent(baseAlpha).setFill()
            path.fill()

            if isSelected {
                NSColor.controlAccentColor.setStroke()
                path.lineWidth = 2.0
                path.stroke()
            } else {
                tile.color.withAlphaComponent(isDark ? 0.55 : 0.45).setStroke()
                path.lineWidth = 0.75
                path.stroke()
            }

            // Draw name + size labels if tile is large enough
            if drawn.width >= 54 && drawn.height >= 26 {
                let textRect = drawn.insetBy(dx: 6, dy: 5)
                let titlePara = NSMutableParagraphStyle()
                titlePara.lineBreakMode = .byTruncatingTail
                let nameAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: titlePara
                ]
                let name = tile.entry.url.lastPathComponent as NSString
                name.draw(in: NSRect(x: textRect.minX, y: textRect.minY, width: textRect.width, height: 15), withAttributes: nameAttrs)

                if drawn.height >= 40 {
                    let sizeAttrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: titlePara
                    ]
                    let sizeStr = tile.entry.measuredSize as NSString
                    sizeStr.draw(in: NSRect(x: textRect.minX, y: textRect.minY + 16, width: textRect.width, height: 14), withAttributes: sizeAttrs)
                }
            }
        }
    }
}

import AppKit

/// Keep meaningful size/status columns in view even when a long path or
/// narrow split would otherwise force AppKit to expand the first column.
enum MaintenanceTableColumnFit {
    struct Fixed {
        let id: String
        let preferred: CGFloat
        let minimum: CGFloat
    }

    /// Fixed columns shrink in the supplied order (metadata before size).
    /// The project/name column absorbs the remaining width, never the reverse.
    static func widths(viewport: CGFloat, spacing: CGFloat, primaryID: String,
                       primaryMinimum: CGFloat, fixed: [Fixed]) -> [String: CGFloat] {
        let available = max(0, floor(viewport - spacing))
        var sizes = fixed.map { max($0.minimum, $0.preferred) }
        var deficit = max(0, sizes.reduce(0, +) + primaryMinimum - available)
        for i in fixed.indices where deficit > 0 {
            let reduction = min(deficit, sizes[i] - fixed[i].minimum)
            sizes[i] -= reduction
            deficit -= reduction
        }
        let remaining = available - sizes.reduce(0,+)
        var result = Dictionary(uniqueKeysWithValues: zip(fixed.map(\.id), sizes))
        result[primaryID] = max(primaryMinimum, remaining)
        return result
    }

    @MainActor
    static func nativeOverhead(of table: NSTableView) -> CGFloat {
        let columns = table.tableColumns.enumerated().filter { !$0.element.isHidden }
        let occupied = columns.map { table.rect(ofColumn: $0.offset).maxX }.max() ?? 0
        let configured = columns.reduce(CGFloat.zero) { $0 + $1.element.width }
        return max(0, occupied - configured)
    }

    @MainActor
    static func apply(to table: NSTableView, viewport: CGFloat, primaryID: String,
                      primaryMinimum: CGFloat, fixed: [Fixed]) {
        guard viewport > 80 else { return }
        // Native .plain/.inset tables may add automatic header/column
        // gutters beyond intercellSpacing (e.g. 17pt per column on macOS
        // 27). Derive the actual occupied geometry from AppKit, not an
        // assumed count of gaps. Hidden columns do not consume width.
        let spacing = nativeOverhead(of: table)
        let resolved = widths(viewport: viewport, spacing: spacing, primaryID: primaryID,
                              primaryMinimum: primaryMinimum, fixed: fixed)
        for (id, width) in resolved {
            guard let col = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id)),
                  !col.isHidden else { continue }
            let minimum = id == primaryID ? primaryMinimum : (fixed.first { $0.id == id }?.minimum ?? 0)
            if col.minWidth != minimum { col.minWidth = minimum }
            if col.maxWidth < width { col.maxWidth = width }
            if abs(col.width - width) > 0.5 { col.width = width }
        }
    }
}

/// The split view's resize notification and owner layout can fire BEFORE
/// NSScrollView has tiled its new clip. The next callback used to size
/// columns against the previous pane. Refit immediately after the native
/// tile settles, with no timer/polling and no redundant writes.
@MainActor
final class ColumnFittingScrollView: GlassScrollView {
    var onViewportWidthChange: (() -> Void)? {
        didSet { lastWidth = 0; refitIfNeeded() }
    }
    private var lastWidth: CGFloat = 0
    private var fitting = false

    override func tile() {
        super.tile()
        refitIfNeeded()
    }

    override func layout() {
        super.layout()
        refitIfNeeded()
    }

    private func refitIfNeeded() {
        let width = contentView.bounds.width
        guard !fitting, width > 80, abs(width - lastWidth) > 0.25,
              let onViewportWidthChange else { return }
        lastWidth = width
        fitting = true
        defer { fitting = false }
        onViewportWidthChange()
    }
}

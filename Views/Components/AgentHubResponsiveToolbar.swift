import AppKit

/// Preserve the native section bar and existing actionable controls. An
/// independent layout host measures its children without imposing a
/// combined toolbar intrinsic minimum on the workspace split controller.
@MainActor
final class AgentHubResponsiveToolbar: NSView {
    private let tabs: SpaceCategoryPillBar
    private let picker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let utilities: [NSView]
    private let status: NSTextField
    private let actions: [NSView]
    var onSelect: ((Int) -> Void)?
    private(set) var stacked = false
    private var prefersPicker = false
    private let rowHeight: CGFloat = 28
    private var gap: CGFloat { LiquidGlassTokens.Spacing.control }
    private var rowGap: CGFloat { LiquidGlassTokens.Spacing.control }

    init(tabs: SpaceCategoryPillBar, titles: [String], utilities: [NSView],
         status: NSTextField, actions: [NSView]) {
        self.tabs = tabs
        self.utilities = utilities
        self.status = status
        self.actions = actions
        super.init(frame: .zero)
        picker.controlSize = .regular
        picker.cell?.lineBreakMode = .byTruncatingTail
        picker.target = self
        picker.action = #selector(picked(_:))
        picker.setAccessibilityLabel(L("Agent Hub 分类", "Agent Hub section"))
        picker.toolTip = L("切换分类", "Switch section")
        for view in [tabs, picker] + utilities + [status] + actions {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        updateTitles(titles, selectedIndex: tabs.selectedIndex)
        picker.isHidden = true
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        let rows: CGFloat = stacked ? 3 : 2
        return NSSize(width: NSView.noIntrinsicMetric, height: rows * rowHeight + (rows - 1) * rowGap)
    }

    func updateTitles(_ titles: [String], selectedIndex: Int) {
        picker.removeAllItems()
        picker.addItems(withTitles: titles)
        syncSelection(selectedIndex)
        needsLayout = true
    }

    func syncSelection(_ index: Int) {
        if picker.indexOfSelectedItem != index,
           (0..<picker.numberOfItems).contains(index) { picker.selectItem(at: index) }
    }

    private func naturalWidth(_ view: NSView) -> CGFloat {
        if view is NSProgressIndicator { return 16 }
        let intrinsic = view.intrinsicContentSize.width
        if view is NSPopUpButton { return min(200, max(84, ceil(intrinsic))) }
        return max(0, ceil(intrinsic))
    }

    private func totalWidth(_ views: [NSView]) -> CGFloat {
        views.map(naturalWidth).reduce(0, +) + CGFloat(max(0, views.count - 1)) * gap
    }

    func updateLayout(for width: CGFloat) {
        guard width > 0 else { return }
        let nextPicker = naturalWidth(tabs) > width
        let nextStacked = !nextPicker && naturalWidth(tabs) + gap + totalWidth(utilities) > width
        let changedRows = stacked != nextStacked
        guard changedRows || prefersPicker != nextPicker else { return }
        stacked = nextStacked
        prefersPicker = nextPicker
        tabs.isHidden = prefersPicker
        picker.isHidden = !prefersPicker
        syncSelection(tabs.selectedIndex)
        if changedRows { invalidateIntrinsicContentSize() }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 0 else { return }
        updateLayout(for: width)

        func place(_ view: NSView, x: CGFloat, row: Int, available: CGFloat? = nil) {
            let w = max(0, available ?? naturalWidth(view))
            let intrinsic = view.intrinsicContentSize.height
            let h = view is NSProgressIndicator ? 16 : max(0, min(rowHeight, intrinsic > 0 ? intrinsic : 26))
            view.frame = NSRect(x: x, y: CGFloat(row) * (rowHeight + rowGap) + (rowHeight - h) / 2, width: w, height: h)
        }

        // Utility group and action group keep their captions/targets and
        // use the same 8pt related-control rhythm. Only the status label may
        // truncate; its full value remains a tooltip.
        let utilityWidth = totalWidth(utilities)
        let section = prefersPicker ? picker as NSView : tabs
        let sectionWidth = stacked ? min(width, naturalWidth(section)) : min(naturalWidth(section), max(0, width - utilityWidth - gap))
        place(section, x: 0, row: 0, available: sectionWidth)
        var x = max(0, width - utilityWidth)
        for control in utilities {
            place(control, x: x, row: stacked ? 1 : 0)
            x += naturalWidth(control) + gap
        }

        let visibleActions = actions.filter { !$0.isHidden }
        let actionWidth = totalWidth(visibleActions)
        let actionRow = stacked ? 2 : 1
        x = max(0, width - actionWidth)
        status.toolTip = status.stringValue
        place(status, x: 0, row: actionRow,
              available: max(0, x - gap))
        for control in visibleActions {
            place(control, x: x, row: actionRow)
            x += naturalWidth(control) + gap
        }
    }

    @objc private func picked(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard index >= 0 else { return }
        onSelect?(index)
    }

    #if DEBUG
    var visibleControls: [NSView] { ([tabs, picker] + utilities + [status] + actions).filter { !$0.isHidden } }
    #endif
}

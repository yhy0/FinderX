import AppKit

/// A width-adaptive host that deliberately does not propagate the native
/// segmented control's required intrinsic width to the main split view.
/// The controls themselves are reused, so resizing preserves selection,
/// search editing, capacity display and keyboard/accessibility semantics.
@MainActor
final class MaintenancePrimaryHeaderView: NSView {
    enum LayoutMode: Equatable { case inline, stacked, compact }
    private(set) var layoutMode: LayoutMode = .compact
    let tabs: SpaceCategoryPillBar
    let picker = NSPopUpButton(frame: .zero, pullsDown: false)
    let volume: NSView
    let filter: NSSearchField
    var onSelect: ((Int) -> Void)?

    private static let rowHeight: CGFloat = 34
    private static let rowGap: CGFloat = LiquidGlassTokens.Spacing.control
    private static let itemGap: CGFloat = 10
    private static let filterPreferred: CGFloat = 188
    private static let filterMinimum: CGFloat = 120

    init(tabs: SpaceCategoryPillBar, titles: [String], volume: NSView, filter: NSSearchField) {
        self.tabs = tabs
        self.volume = volume
        self.filter = filter
        super.init(frame: .zero)
        picker.addItems(withTitles: titles)
        picker.controlSize = .regular
        picker.bezelStyle = .rounded
        picker.cell?.lineBreakMode = .byTruncatingTail
        picker.target = self
        picker.action = #selector(picked(_:))
        picker.setAccessibilityLabel(L("Finder X 功能分区", "Finder X section"))
        picker.toolTip = L("切换功能分区", "Switch section")
        // These siblings are laid out explicitly. No leading/trailing
        // constraints to this host: a required renderer width cannot leak
        // into the containing NSStackView/NSSplitView minimum thickness.
        for control in [tabs, picker, volume, filter] {
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
        }
        tabs.isHidden = true
        tabs.onWillReplaceRenderer = { [weak self] in
            guard let self else { return }
            self.preserveNavigationFocus(beforeHiding: self.tabs)
        }
        syncSelection()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    // A stable programmatic focus landing, not an extra keyboard tab stop.
    // AppKit otherwise advances to the first valid input (the search field)
    // when the compact or segmented selector is hidden.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }

    func focusNavigation() {
        window?.makeFirstResponder(self)
    }

    private func preserveNavigationFocus(beforeHiding outgoing: NSView) {
        if let responder = window?.firstResponder as? NSView,
           responder === outgoing || responder.isDescendant(of: outgoing) {
            focusNavigation()
        }
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "f" {
            window?.makeFirstResponder(filter)
        } else if event.keyCode == 48 && modifiers.isEmpty {
            window?.selectNextKeyView(nil)
        } else if event.keyCode == 48 && modifiers == .shift {
            window?.selectPreviousKeyView(nil)
        } else {
            super.keyDown(with: event)
        }
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric,
               height: layoutMode == .stacked ? Self.rowHeight * 2 + Self.rowGap : Self.rowHeight)
    }

    func syncSelection() {
        if picker.indexOfSelectedItem != tabs.selectedIndex {
            picker.selectItem(at: tabs.selectedIndex)
        }
    }

    private var tabWidth: CGFloat { ceil(tabs.intrinsicContentSize.width) }
    // Keep capacity information legible, while allowing an unusually long
    // localized number to truncate with its existing full-value tooltip.
    private var volumeWidth: CGFloat { min(270, max(208, ceil(volume.fittingSize.width))) }

    private func mode(for width: CGFloat) -> LayoutMode {
        // The search can flex before giving up an entire row. Keep both
        // inter-group gaps and the capacity's natural width.
        if width >= tabWidth + volumeWidth + Self.filterMinimum + Self.itemGap * 2 { return .inline }
        if width >= max(tabWidth, volumeWidth + Self.filterMinimum + Self.itemGap) { return .stacked }
        return .compact
    }

    func updateLayout(for width: CGFloat) {
        guard width > 0 else { return }
        let desired = mode(for: width)
        guard layoutMode != desired else { return }
        if desired == .compact {
            preserveNavigationFocus(beforeHiding: tabs)
        } else {
            preserveNavigationFocus(beforeHiding: picker)
        }
        layoutMode = desired
        tabs.isHidden = desired == .compact
        picker.isHidden = desired != .compact
        syncSelection()
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 0 else { return }
        // Parent updates mode before layout. The initial pass can happen
        // before viewDidLayout; compute it here too, without looping.
        let desired = mode(for: width)
        if layoutMode != desired { updateLayout(for: width) }

        let gap = Self.itemGap
        let row = Self.rowHeight
        func place(_ view: NSView, x: CGFloat, rowY: CGFloat, width: CGFloat, height: CGFloat) {
            view.frame = NSRect(x: x, y: rowY + max(0, (row - height) / 2),
                                width: max(0, width), height: height)
        }
        let volumeW = volumeWidth
        let searchH = max(24, ceil(filter.intrinsicContentSize.height))
        switch layoutMode {
        case .inline:
            place(tabs, x: 0, rowY: 0, width: tabWidth, height: tabs.intrinsicContentSize.height)
            let searchW = min(Self.filterPreferred, max(Self.filterMinimum, width - tabWidth - volumeW - gap * 2))
            place(volume, x: width - searchW - gap - volumeW, rowY: 0, width: volumeW, height: 28)
            place(filter, x: width - searchW, rowY: 0, width: searchW, height: searchH)
        case .stacked:
            place(tabs, x: 0, rowY: 0, width: tabWidth, height: tabs.intrinsicContentSize.height)
            let searchW = min(Self.filterPreferred, max(Self.filterMinimum, width - volumeW - gap))
            place(volume, x: width - searchW - gap - volumeW, rowY: row + Self.rowGap, width: volumeW, height: 28)
            place(filter, x: width - searchW, rowY: row + Self.rowGap, width: searchW, height: searchH)
        case .compact:
            // At the declared main-content minimum (620pt minus margins),
            // all three remain directly accessible on one row, including the
            // complete section menu. First let search shrink, then capacity.
            let searchW = min(Self.filterPreferred, max(Self.filterMinimum, width - volumeW - 144 - gap * 2))
            let compactVolume = max(0, min(volumeW, width - searchW - 144 - gap * 2))
            let availablePicker = max(0, width - searchW - compactVolume - gap * 2)
            let pickerW = min(availablePicker, max(144, min(220, ceil(picker.intrinsicContentSize.width))))
            place(picker, x: 0, rowY: 0, width: pickerW, height: 28)
            place(volume, x: width - searchW - gap - compactVolume, rowY: 0, width: compactVolume, height: 28)
            place(filter, x: width - searchW, rowY: 0, width: searchW, height: searchH)
        }
    }

    @objc private func picked(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard index >= 0 else { return }
        onSelect?(index)
    }
}

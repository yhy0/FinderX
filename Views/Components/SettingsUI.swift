import AppKit
import Foundation

// Static search metadata lives with the actual preference controls, not a second
// list of settings that can drift or accidentally index user-specific data.
@MainActor
final class SettingsPreferenceRow: NSStackView {
    var searchTitle = ""
    var searchDetail = ""
    var searchAliases = ""
}

@MainActor
final class SettingsSectionLabel: NSTextField {}

// MARK: - Shared Settings Layout Factory

@MainActor
enum SettingsUI {
    static func makeSectionHeader(_ title: String) -> NSTextField {
        let label = SettingsSectionLabel(labelWithString: title)
        label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        label.textColor = .labelColor
        configureTruncatingLabel(label)
        label.toolTip = title
        return label
    }

    /// Applies macOS Settings proximity rhythm: tighter gap between a section header and its card,
    /// generous breathing room between consecutive sections.
    static func applySectionSpacing(to stack: NSStackView) {
        let views = stack.arrangedSubviews
        for (index, item) in views.enumerated() {
            let isHeader = isSectionHeaderContainer(item)
            if isHeader {
                stack.setCustomSpacing(8, after: item)
            } else if index + 1 < views.count, isSectionHeaderContainer(views[index + 1]) {
                stack.setCustomSpacing(22, after: item)
            }
        }
    }

    private static func isSectionHeaderContainer(_ view: NSView) -> Bool {
        if view is SettingsSectionLabel { return true }
        if let row = view as? NSStackView, row.orientation == .horizontal {
            return row.arrangedSubviews.contains { $0 is SettingsSectionLabel }
        }
        return false
    }

    static func makeCard(rows: [NSView], inset: CGFloat = 16, verticalPadding: CGFloat = 13) -> NSView {
        let box = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
        box.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, row) in rows.enumerated() {
            if idx > 0 {
                let sep = SoftSeparatorView(axis: .horizontal)
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(inset * 2)).isActive = true
                sep.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: inset).isActive = true
            }
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            row.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: verticalPadding),
                row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -verticalPadding),
                row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: inset),
                row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -inset)
            ])
            stack.addArrangedSubview(wrapper)
            wrapper.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: box.topAnchor),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor)
        ])
        return box
    }

    static func makeRow(
        title: String,
        subtitle: String?,
        control: NSView,
        titleWeight: NSFont.Weight = .regular,
        wrappingSubtitle: Bool = true,
        searchAliases: String = ""
    ) -> NSView {
        let titleLabel = NSTextField(wrappingLabelWithString: title)
        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: titleWeight)
        titleLabel.textColor = .labelColor
        configureWrappingLabel(titleLabel)

        // The viewport owns the width; textual content consumes the remainder
        // after the native action controls. Never advertise an unbounded
        // single-line subtitle as the window's minimum width.
        let leftStack = NSStackView(views: [titleLabel])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 3
        leftStack.setHuggingPriority(.defaultLow, for: .horizontal)
        leftStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.widthAnchor.constraint(equalTo: leftStack.widthAnchor).isActive = true

        if let sub = subtitle {
            let subLabel = wrappingSubtitle
                ? NSTextField(wrappingLabelWithString: sub)
                : NSTextField(labelWithString: sub)
            subLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            subLabel.textColor = LiquidGlassTokens.readableSecondaryText
            if wrappingSubtitle { configureWrappingLabel(subLabel) }
            else { configureTruncatingLabel(subLabel) }
            leftStack.addArrangedSubview(subLabel)
            subLabel.widthAnchor.constraint(equalTo: leftStack.widthAnchor).isActive = true
        }

        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        if let group = control as? NSStackView {
            keepActionGroupCompact(group)
        }
        let row = SettingsPreferenceRow(views: [leftStack, control])
        row.searchTitle = title
        row.searchDetail = subtitle ?? ""
        row.searchAliases = searchAliases
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 16
        return row
    }

    // A group may otherwise distribute surplus to its individually flexible
    // buttons (notably shortcut recorders). Keep explicit widths authoritative.
    private static func keepActionGroupCompact(_ group: NSStackView) {
        group.setHuggingPriority(.required, for: .horizontal)
        for item in group.arrangedSubviews {
            if let nested = item as? NSStackView { keepActionGroupCompact(nested) }
            else if item is NSControl { item.setContentHuggingPriority(.defaultHigh, for: .horizontal) }
        }
    }

    static func configureWrappingLabel(_ label: NSTextField) {
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.cell?.wraps = true
        label.cell?.isScrollable = false
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // Layout the label at the width assigned by the parent, not vice versa.
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
    }

    static func configureTruncatingLabel(_ label: NSTextField, mode: NSLineBreakMode = .byTruncatingTail) {
        label.maximumNumberOfLines = 1
        label.lineBreakMode = mode
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    static func makeToggleRow(
        title: String,
        subtitle: String?,
        toggle: NSSwitch,
        accessory: NSView? = nil
    ) -> NSView {
        if let accessory {
            let rightStack = NSStackView(views: [accessory, toggle])
            rightStack.orientation = .horizontal
            rightStack.alignment = .centerY
            rightStack.spacing = 6
            return makeRow(title: title, subtitle: subtitle, control: rightStack, titleWeight: .medium, wrappingSubtitle: true)
        }
        return makeRow(title: title, subtitle: subtitle, control: toggle, titleWeight: .medium, wrappingSubtitle: true)
    }
}

/// An opt-in detail section. Search can reveal its real controls without
/// creating a duplicate editor or changing their persisted values.
@MainActor
final class SettingsDisclosureView: NSView {
    let content: NSView
    let heading: String
    private let toggle = NSButton()
    private let stack = NSStackView()
    private(set) var isExpanded: Bool

    init(title: String, content: NSView, expanded: Bool = false) {
        self.content = content
        self.heading = title
        self.isExpanded = expanded
        super.init(frame: .zero)
        toggle.title = title
        toggle.bezelStyle = .inline
        toggle.target = self
        toggle.action = #selector(toggleClicked)
        toggle.imagePosition = .imageLeading
        toggle.font = .systemFont(ofSize: 13, weight: .medium)
        toggle.setAccessibilityLabel(title)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        stack.addArrangedSubview(toggle)
        stack.addArrangedSubview(content)
        content.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        update()
    }

    required init?(coder: NSCoder) { nil }
    @objc private func toggleClicked() { setExpanded(!isExpanded) }
    func setExpanded(_ expanded: Bool) {
        isExpanded = expanded
        update()
    }
    private func update() {
        toggle.image = NSImage(systemSymbolName: isExpanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        toggle.setAccessibilityValue(isExpanded ? L("已展开", "Expanded") : L("已折叠", "Collapsed"))
        content.isHidden = !isExpanded
    }
}

import AppKit
import Foundation

// MARK: - Shared Settings Layout Factory

@MainActor
enum SettingsUI {
    static func makeSectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .bold)
        label.textColor = .labelColor
        return label
    }

    static func makeCard(rows: [NSView], inset: CGFloat = 14, verticalPadding: CGFloat = 11) -> NSView {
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
        wrappingSubtitle: Bool = false
    ) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: titleWeight)
        titleLabel.textColor = .labelColor

        let leftStack = NSStackView(views: [titleLabel])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 2

        if let sub = subtitle {
            let subLabel = wrappingSubtitle
                ? NSTextField(wrappingLabelWithString: sub)
                : NSTextField(labelWithString: sub)
            subLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            subLabel.textColor = .secondaryLabelColor
            leftStack.addArrangedSubview(subLabel)
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [leftStack, spacer, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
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

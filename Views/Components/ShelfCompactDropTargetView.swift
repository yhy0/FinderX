import AppKit

/// The empty drag target is a distinct, lightweight presentation of the same
/// shelf, not an additional window or a separate staging feature.
@MainActor
final class ShelfCompactDropTargetView: NSView {
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = .controlAccentColor
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(title)
        addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 32),
            icon.heightAnchor.constraint(equalToConstant: 32),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
        ])
        setTargeted(false)
    }

    required init?(coder: NSCoder) { nil }

    func setTargeted(_ targeted: Bool) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 28, weight: .medium)
        icon.image = NSImage(systemSymbolName: targeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down",
                             accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        title.stringValue = targeted ? L("松手暂存", "Drop to Shelf") : L("拖到这里暂存", "Drag Files Here")
        title.textColor = targeted ? .controlAccentColor : .labelColor
        setAccessibilityLabel(title.stringValue)
    }

    // Native drag acceptance and hit testing belong to the stable outer drop view.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

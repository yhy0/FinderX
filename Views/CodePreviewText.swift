import AppKit

@MainActor
enum CodePreviewText {
    static func configure(_ view: NSTextView) {
        view.isEditable = false
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 16, height: 12)
    }

    static func render(_ document: CodeDocument, tokens: [CodeToken], in view: NSTextView) {
        let text = NSMutableAttributedString(string: document.text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.textColor
        ])
        for token in tokens {
            text.addAttribute(.foregroundColor, value: color(for: token.kind), range: token.range)
        }
        view.textStorage?.setAttributedString(text)
        view.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    private static func color(for token: CodeToken.Kind) -> NSColor {
        switch token {
        case .keyword: return .systemPurple
        case .string: return .systemRed
        case .comment: return .secondaryLabelColor
        case .number: return .systemBlue
        case .name: return .systemTeal
        case .meta: return .systemOrange
        }
    }
}

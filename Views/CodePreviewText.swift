import AppKit

@MainActor
enum CodePreviewText {
    static func configure(_ view: NSTextView) {
        view.isEditable = false
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.usesFindBar = true
        view.textContainerInset = NSSize(width: 16, height: 12)
    }

    static func render(_ document: CodeDocument, tokens: [CodeToken], in view: NSTextView) {
        view.textStorage?.setAttributedString(attributedString(for: document.text, tokens: tokens))
        view.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    static func append(_ chunk: CodeDocument, tokens: [CodeToken], in view: NSTextView) {
        guard !chunk.text.isEmpty else { return }
        view.textStorage?.append(attributedString(for: chunk.text, tokens: tokens))
    }

    private static func attributedString(for source: String, tokens: [CodeToken]) -> NSAttributedString {
        // Shared with standalone QuickLookPreview.appex (compiled without LiquidGlassTokens).
        let text = NSMutableAttributedString(string: source, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.textColor
        ])
        for token in tokens {
            text.addAttribute(.foregroundColor, value: color(for: token.kind), range: token.range)
        }
        return text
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

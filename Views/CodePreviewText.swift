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

    static func applyHighlightBatch(_ tokens: ArraySlice<CodeToken>, offset: Int,
                                    chunkLength: Int, in view: NSTextView) {
        guard let storage = view.textStorage, offset >= 0, chunkLength >= 0,
              offset <= storage.length, chunkLength <= storage.length - offset else { return }
        storage.beginEditing()
        defer { storage.endEditing() }
        for token in tokens {
            let range = token.range
            guard range.location >= 0, range.location <= chunkLength, range.length > 0,
                  range.length <= chunkLength - range.location else { continue }
            storage.addAttribute(.foregroundColor, value: color(for: token.kind),
                                 range: NSRange(location: offset + range.location, length: range.length))
        }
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

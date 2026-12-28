import Foundation

/// Pure final-delivery decision; caller must sample current focus and pasteboard
/// immediately before posting. A timeout or unknown window is not a success.
struct ClipboardDirectPastePolicy {
    enum Decision: Equatable { case wait, deliver, cancel }

    struct FallbackFeedback: Equatable {
        let symbol: String
        let title: String
        let detail: String?
    }

    static func fallbackFeedback(clipboardMatches: Bool) -> FallbackFeedback {
        FallbackFeedback(
            symbol: clipboardMatches ? "doc.on.clipboard" : "exclamationmark.circle",
            title: clipboardMatches ? L("已复制，未自动粘贴", "Copied · not auto-pasted")
                : L("剪贴板已变化，取消粘贴", "Clipboard changed · paste cancelled"),
            detail: clipboardMatches ? L("原目标不可确认，请手动粘贴", "Original destination not verified; paste manually") : nil)
    }
    static func decide(generationMatches: Bool, clipboardMatches: Bool, targetExists: Bool,
                       intentMatches: Bool, isFrontmost: Bool, windowMatches: Bool,
                       timedOut: Bool) -> Decision {
        guard generationMatches, clipboardMatches, targetExists, intentMatches, !timedOut else { return .cancel }
        guard isFrontmost else { return .wait }
        return windowMatches ? .deliver : .cancel
    }
}

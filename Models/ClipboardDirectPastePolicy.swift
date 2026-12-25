import Foundation

/// Pure final-delivery decision; caller must sample current focus and pasteboard
/// immediately before posting. A timeout or unknown window is not a success.
struct ClipboardDirectPastePolicy {
    enum Decision: Equatable { case wait, deliver, cancel }
    static func decide(generationMatches: Bool, clipboardMatches: Bool, targetExists: Bool,
                       intentMatches: Bool, isFrontmost: Bool, windowMatches: Bool,
                       timedOut: Bool) -> Decision {
        guard generationMatches, clipboardMatches, targetExists, intentMatches, !timedOut else { return .cancel }
        guard isFrontmost else { return .wait }
        return windowMatches ? .deliver : .cancel
    }
}

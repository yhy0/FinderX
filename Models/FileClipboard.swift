import AppKit
import Foundation

extension Notification.Name {
    static let fileClipboardDidChange = Notification.Name("QuadFinder.fileClipboardDidChange")
    static let directoryContentsDidChange = Notification.Name("QuadFinder.directoryContentsDidChange")
}

/// Manages Windows-style Cut / Copy / Paste state, synchronized with macOS system NSPasteboard.
final class FileClipboard {
    static let shared = FileClipboard(pasteboard: .general)

    enum Mode {
        case copy
        case cut
    }

    private(set) var cutURLs: Set<URL> = []
    private var cutPasteboardChangeCount: Int = -1
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    func copy(urls: [URL]) {
        guard !urls.isEmpty else { return }
        cutURLs.removeAll()
        cutPasteboardChangeCount = -1
        writeToPasteboard(urls: urls)
        NotificationCenter.default.post(name: .fileClipboardDidChange, object: nil)
    }

    func cut(urls: [URL]) {
        guard !urls.isEmpty else { return }
        writeToPasteboard(urls: urls)
        cutURLs = Set(urls.map { $0.standardizedFileURL })
        cutPasteboardChangeCount = pasteboard.changeCount
        NotificationCenter.default.post(name: .fileClipboardDidChange, object: nil)
    }

    func retainCutItems(_ urls: [URL]) {
        guard pasteboard.changeCount == cutPasteboardChangeCount else { return }
        let remaining = Set(urls.map { $0.standardizedFileURL })
        guard remaining != cutURLs else { return }
        cutURLs = remaining
        NotificationCenter.default.post(name: .fileClipboardDidChange, object: nil)
    }

    func clearCutState() {
        guard !cutURLs.isEmpty else { return }
        cutURLs.removeAll()
        cutPasteboardChangeCount = -1
        NotificationCenter.default.post(name: .fileClipboardDidChange, object: nil)
    }

    func isCut(_ url: URL) -> Bool {
        guard !cutURLs.isEmpty else { return false }
        if pasteboard.changeCount != cutPasteboardChangeCount {
            cutURLs.removeAll()
            cutPasteboardChangeCount = -1
            return false
        }
        return cutURLs.contains(url.standardizedFileURL)
    }

    /// Reads file URLs from system NSPasteboard and indicates whether they are Cut or Copy.
    func pasteboardPayload() -> (urls: [URL], mode: Mode)? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else {
            return nil
        }

        guard !cutURLs.isEmpty, pasteboard.changeCount == cutPasteboardChangeCount else {
            return (urls, .copy)
        }
        let pending = urls.filter { cutURLs.contains($0.standardizedFileURL) }
        return pending.isEmpty ? nil : (pending, .cut)
    }

    private func writeToPasteboard(urls: [URL]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
    }
}

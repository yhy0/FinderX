import AppKit
import Foundation

extension Notification.Name {
    static let fileClipboardDidChange = Notification.Name("QuadFinder.fileClipboardDidChange")
    static let directoryContentsDidChange = Notification.Name("QuadFinder.directoryContentsDidChange")
}

/// Manages Windows-style Cut / Copy / Paste state, synchronized with macOS system NSPasteboard.
final class FileClipboard {
    static let shared = FileClipboard()

    enum Mode {
        case copy
        case cut
    }

    private(set) var cutURLs: Set<URL> = []
    private var cutPasteboardChangeCount: Int = -1

    private init() {}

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
        cutPasteboardChangeCount = NSPasteboard.general.changeCount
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
        if NSPasteboard.general.changeCount != cutPasteboardChangeCount {
            cutURLs.removeAll()
            cutPasteboardChangeCount = -1
            return false
        }
        return cutURLs.contains(url.standardizedFileURL)
    }

    /// Reads file URLs from system NSPasteboard and indicates whether they are Cut or Copy.
    func pasteboardPayload() -> (urls: [URL], mode: Mode)? {
        let pb = NSPasteboard.general
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else {
            return nil
        }

        let isCutMode = !cutURLs.isEmpty && pb.changeCount == cutPasteboardChangeCount
        return (urls, isCutMode ? .cut : .copy)
    }

    private func writeToPasteboard(urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
    }
}

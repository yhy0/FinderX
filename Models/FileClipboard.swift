import AppKit
import Foundation

extension Notification.Name {
    static let fileClipboardDidChange = Notification.Name("QuadFinder.fileClipboardDidChange")
    static let directoryContentsDidChange = Notification.Name("QuadFinder.directoryContentsDidChange")
}

/// Manages Windows-style Cut / Copy / Paste state, synchronized with macOS system NSPasteboard.
@MainActor
final class FileClipboard {
    static let shared = FileClipboard(pasteboard: .general)

    enum Mode {
        case copy
        case cut
    }

    private(set) var cutURLs: Set<URL> = []
    private var cutPasteboardChangeCount: Int = -1
    private var transferringCuts: Set<Int> = []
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

    func beginCutTransfer(changeCount: Int) -> Bool {
        guard changeCount == cutPasteboardChangeCount, changeCount == pasteboard.changeCount,
              !cutURLs.isEmpty else { return false }
        return transferringCuts.insert(changeCount).inserted
    }

    func finishCutTransfer(changeCount: Int, keeping urls: [URL]) {
        guard transferringCuts.remove(changeCount) != nil,
              changeCount == cutPasteboardChangeCount, changeCount == pasteboard.changeCount else { return }
        if urls.isEmpty {
            clearCutState()
            return
        }
        let remaining = Set(urls.map { $0.standardizedFileURL })
        guard remaining != cutURLs else { return }
        cutURLs = remaining
        NotificationCenter.default.post(name: .fileClipboardDidChange, object: nil)
    }

    private func clearCutState() {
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
    func pasteboardPayload() -> (urls: [URL], mode: Mode, changeCount: Int)? {
        let changeCount = pasteboard.changeCount
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty, pasteboard.changeCount == changeCount else {
            return nil
        }

        guard !cutURLs.isEmpty, changeCount == cutPasteboardChangeCount else {
            return (urls, .copy, changeCount)
        }
        let pending = urls.filter { cutURLs.contains($0.standardizedFileURL) }
        return pending.isEmpty ? nil : (pending, .cut, changeCount)
    }

    /// Fast check for whether the pasteboard contains image data (PNG/TIFF) when no file URLs are present.
    func hasPasteableImage() -> Bool {
        guard let types = pasteboard.types else { return false }
        return types.contains(.png)
            || types.contains(.tiff)
            || types.contains(NSPasteboard.PasteboardType("public.jpeg"))
            || types.contains(NSPasteboard.PasteboardType("public.heic"))
    }

    /// Reads raw image data from system NSPasteboard as PNG bytes (supports Screenshot, Preview, Browser, and Clipboard Drawer).
    func pasteboardImageData() -> Data? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return png
        }
        if let tiff = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        return nil
    }

    private func writeToPasteboard(urls: [URL]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
    }
}

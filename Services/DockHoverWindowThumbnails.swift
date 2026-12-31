import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Pure policy for Dock hover window previews. Kept free of AppKit state so
/// regression tests can exercise permission fallback deterministically.
enum DockHoverThumbnailPolicy {
    /// Longest thumbnail edge in pixels (2x a ~168 pt card, capped for large windows). Crisp
    /// on Retina without holding full-resolution window bitmaps.
    static let maxPixelEdge: CGFloat = 360
    /// Cached bitmaps are reused briefly while the pointer moves between icons.
    static let cacheLifetime: TimeInterval = 4
    static let maxCachedWindows = 48

    /// Never prompt: only an already granted Screen Recording permission allows
    /// capture. Minimized windows have no live on-screen bitmap.
    static func shouldCapture(permissionGranted: Bool, minimized: Bool, windowID: CGWindowID?) -> Bool {
        permissionGranted && !minimized && (windowID ?? 0) != 0
    }

    static func thumbnailPixelSize(for windowSize: CGSize, maxEdge: CGFloat = maxPixelEdge) -> CGSize {
        let width = max(1, windowSize.width), height = max(1, windowSize.height)
        let scale = min(2, maxEdge / max(width, height))
        return CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
    }

    /// A fully transparent capture (protected or vanished window) is not a preview.
    static func isUsable(_ image: CGImage) -> Bool {
        image.width > 2 && image.height > 2
    }
}

/// File-drag targeting for the Dock hover window cards.
enum DockHoverFileDropPolicy {
    /// Hovering a card this long during a file drag raises that window so the
    /// user can continue onto the real window if they prefer.
    static let springLoadDelay: TimeInterval = 0.45
    static let revealDwell: TimeInterval = 0.22

    static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self],
                                           options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        return urls.filter(\.isFileURL)
    }

    static func accepts(fileURLs: [URL]) -> Bool { !fileURLs.isEmpty }

    /// Index of the card containing `point`, in the same coordinate space.
    static func targetIndex(at point: CGPoint, frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }
}

/// Lightweight, cached window thumbnails via ScreenCaptureKit (macOS 14+).
/// `CGWindowListCreateImage` is obsolete, so it is deliberately not used.
@MainActor
final class DockHoverWindowThumbnailProvider {
    static let shared = DockHoverWindowThumbnailProvider()

    /// Injectable for tests; production only preflights and never requests.
    var permissionCheck: () -> Bool = { CGPreflightScreenCaptureAccess() }
    private var cache: [CGWindowID: (image: NSImage, stored: TimeInterval)] = [:]
    private(set) var captureRequests = 0

    var permissionGranted: Bool { permissionCheck() }

    func cached(_ id: CGWindowID, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NSImage? {
        guard let entry = cache[id], now - entry.stored <= DockHoverThumbnailPolicy.cacheLifetime else { return nil }
        return entry.image
    }

    func store(_ image: NSImage, for id: CGWindowID, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if cache.count >= DockHoverThumbnailPolicy.maxCachedWindows,
           let oldest = cache.min(by: { $0.value.stored < $1.value.stored })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[id] = (image, now)
    }

    func removeAll() { cache.removeAll() }

    /// Captures the requested windows. Returns immediately with cached images;
    /// uncached windows are delivered through `completion` on the main actor.
    func thumbnails(for requests: [(id: CGWindowID, size: CGSize)],
                    completion: @escaping @MainActor (CGWindowID, NSImage) -> Void) -> [CGWindowID: NSImage] {
        guard permissionGranted else { return [:] }
        var hits: [CGWindowID: NSImage] = [:]
        var misses: [(id: CGWindowID, size: CGSize)] = []
        for request in requests {
            if let image = cached(request.id) { hits[request.id] = image } else { misses.append(request) }
        }
        guard !misses.isEmpty else { return hits }
        guard #available(macOS 14.0, *) else { return hits }
        captureRequests += 1
        let pending = misses
        Task { @MainActor [weak self] in
            guard let self, self.permissionGranted,
                  let content = try? await SCShareableContent.current else { return }
            let windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
                for request in pending {
                    guard self.permissionGranted, let window = windows[request.id], window.isOnScreen else { continue }
                    let filter = SCContentFilter(desktopIndependentWindow: window)
                    let configuration = SCStreamConfiguration()
                    let source = window.frame.size == .zero ? request.size : window.frame.size
                    let pixels = DockHoverThumbnailPolicy.thumbnailPixelSize(for: source)
                    configuration.width = Int(pixels.width)
                    configuration.height = Int(pixels.height)
                    configuration.showsCursor = false
                    configuration.ignoreShadowsSingleWindow = true
                    configuration.scalesToFit = true
                    let cgImage: CGImage? = await withCheckedContinuation { continuation in
                        SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, _ in
                            continuation.resume(returning: image)
                        }
                    }
                    guard let cgImage, DockHoverThumbnailPolicy.isUsable(cgImage) else { continue }
                    let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                    self.store(image, for: request.id)
                    completion(request.id, image)
                }
        }
        return hits
    }
}

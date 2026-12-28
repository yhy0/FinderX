import AppKit
import UniformTypeIdentifiers
import Foundation

/// Shared, bounded, rasterized file/app icon cache.
/// Avoids retaining raw multi-representation 1024×1024 NSImages from `NSWorkspace.shared.icon(forFile:)`
/// (~4 MB each) across hot table reloads and eliminates `NSImage(drawingHandler:)` closure retention leaks,
/// reducing per-icon footprint to ~4–16 KB and keeping table scrolling off-main-thread.
final class FileIconCache: @unchecked Sendable {
    static let shared = FileIconCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 360
        c.totalCostLimit = 8 * 1024 * 1024
        return c
    }()

    private let lock = NSLock()
    private var inFlightKeys = Set<String>()

    private init() {}

    /// Non-loading lookup used by callers that schedule their own bounded
    /// main-actor rendering work. A miss must not invoke NSWorkspace.
    func cachedIcon(forKey key: String, pointSize: CGFloat = 16) -> NSImage? {
        let bucket = Int(round(pointSize))
        return cache.object(forKey: "\(bucket)|\(key)" as NSString)
    }

    /// Synchronous cache-first rasterized icon lookup by file path.
    func icon(forPath path: String, pointSize: CGFloat = 16) -> NSImage {
        guard !path.isEmpty else { return Self.placeholder(pointSize: pointSize) }
        return icon(forKey: path, pointSize: pointSize) {
            NSWorkspace.shared.icon(forFile: path)
        }
    }

    /// Synchronous cache-first rasterized icon lookup by Uniform Type Identifier.
    func icon(for contentType: UTType, pointSize: CGFloat = 16) -> NSImage {
        icon(forKey: "uttype:\(contentType.identifier)", pointSize: pointSize) {
            NSWorkspace.shared.icon(for: contentType)
        }
    }

    /// Synchronous cache-first rasterized icon lookup under a custom cache key (e.g. extension-shared icons).
    func icon(forKey key: String, pointSize: CGFloat = 16, load: () -> NSImage) -> NSImage {
        guard !key.isEmpty else { return Self.placeholder(pointSize: pointSize) }
        let bucket = Int(round(pointSize))
        let cacheKey = "\(bucket)|\(key)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        let img = Self.rasterize(load: load, pointSize: CGFloat(bucket))
        cache.setObject(img, forKey: cacheKey, cost: Self.estimatedCost(pointSize: bucket))
        return img
    }

    /// Non-blocking cache lookup for high-frequency table cells: returns cached icon immediately or
    /// schedules off-main-thread rasterization and invokes `onLoaded` once on the main actor.
    @MainActor
    func asyncIcon(
        forPath path: String,
        pointSize: CGFloat = 16,
        onLoaded: @escaping @MainActor () -> Void
    ) -> NSImage {
        guard !path.isEmpty else { return Self.placeholder(pointSize: pointSize) }
        let bucket = Int(round(pointSize))
        let keyStr = "\(bucket)|\(path)"
        let key = keyStr as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let shouldFetch: Bool = lock.withLock {
            inFlightKeys.insert(keyStr).inserted
        }
        if shouldFetch {
            // NSWorkspace.shared.icon(forFile:) and NSImage.cgImage(forProposedRect:) are not thread-safe on macOS;
            // defer lookup & rasterization onto the main actor so table scrolling remains non-blocking and crash-free.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.cache.object(forKey: keyStr as NSString) == nil {
                    let img = Self.rasterize(load: { NSWorkspace.shared.icon(forFile: path) }, pointSize: CGFloat(bucket))
                    self.cache.setObject(img, forKey: keyStr as NSString, cost: Self.estimatedCost(pointSize: bucket))
                }
                self.lock.withLock { _ = self.inFlightKeys.remove(keyStr) }
                onLoaded()
            }
        }
        return Self.placeholder(pointSize: CGFloat(bucket))
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    private static func rasterize(load: () -> NSImage, pointSize: CGFloat) -> NSImage {
        autoreleasepool {
            let raw = load()
            let px = max(16, Int(round(pointSize * 2.0)))
            var proposed = NSRect(x: 0, y: 0, width: px, height: px)
            if let cg = raw.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
                return NSImage(cgImage: cg, size: NSSize(width: pointSize, height: pointSize))
            }
            raw.size = NSSize(width: pointSize, height: pointSize)
            return raw
        }
    }

    private static func estimatedCost(pointSize: Int) -> Int {
        let px = max(16, pointSize * 2)
        return px * px * 4
    }

    private static func placeholder(pointSize: CGFloat) -> NSImage {
        let img = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: pointSize, height: pointSize))
        img.size = NSSize(width: pointSize, height: pointSize)
        return img
    }
}

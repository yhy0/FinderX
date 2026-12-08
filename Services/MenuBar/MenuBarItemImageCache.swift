//
//  MenuBarItemImageCache.swift
//  FinderX
//
//  Caches images of menu bar items by capturing individual status item
//  windows via ScreenCaptureKit. Supports per-display backing scale factors,
//  concurrent captures, accurate monochrome/template icon detection, and
//  immediate manual retry.
//

import Cocoa
import Combine
import OSLog
import ScreenCaptureKit

@MainActor
final class MenuBarItemImageCache {
    static let shared = MenuBarItemImageCache()

    /// Cached item images keyed by window ID.
    private(set) var images: [CGWindowID: CGImage] = [:]

    /// The backing scale factor of the display each image was captured on.
    private(set) var imageScales: [CGWindowID: CGFloat] = [:]

    /// The screen the latest cache pass targeted.
    private(set) var screen: NSScreen?

    /// Captured menu bar height in points.
    private(set) var menuBarHeight: CGFloat?

    /// Whether the last cache attempt failed.
    private(set) var cacheFailed = false

    private var lastAttemptIDs: Set<CGWindowID> = []
    private var lastAttemptDate = Date.distantPast

    private var isUpdating = false
    private var needsAnotherUpdate = false

    private var lastScreenCaptureKitAttempt = Date.distantPast
    private var screenCaptureKitYieldedNothing = false
    private static let screenCaptureKitRetryInterval: TimeInterval = 30

    private init() {}

    /// Whether another capture pass is worth running for `items`.
    func needsAssetRefresh(for items: [MenuBarItem]) -> Bool {
        guard !isUpdating else { return false }
        let ids = Set(items.map(\.windowID))
        guard !ids.isEmpty else { return false }
        if ids != lastAttemptIDs { return true }
        guard images.isEmpty else { return false }
        return Date().timeIntervalSince(lastAttemptDate) > 10
    }

    /// Updates the cache for the canonical layout snapshot.
    /// Pass `force: true` on explicit user Refresh to bypass cooldown.
    func updateCache(
        items: [MenuBarItem]? = nil,
        on requestedScreen: NSScreen? = nil,
        force: Bool = false
    ) async {
        if isUpdating {
            needsAnotherUpdate = true
            return
        }
        isUpdating = true
        defer {
            isUpdating = false
            if needsAnotherUpdate {
                needsAnotherUpdate = false
                Task { await self.updateCache(on: requestedScreen, force: false) }
            }
        }

        guard let screen = requestedScreen ?? NSScreen.screenWithMouse ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        self.screen = screen
        menuBarHeight = screen.menuBarHeight

        let items = items ?? MenuBarController.shared.layoutModel.allItems
        lastAttemptIDs = Set(items.map(\.windowID))
        lastAttemptDate = Date()
        guard !items.isEmpty else {
            images = [:]
            imageScales = [:]
            cacheFailed = false
            return
        }

        let candidates = items.filter(\.isCompactStatusItem)
        let candidateIDs = Set(candidates.map(\.windowID))
        images = images.filter { candidateIDs.contains($0.key) }
        imageScales = imageScales.filter { candidateIDs.contains($0.key) }

        if force {
            screenCaptureKitYieldedNothing = false
        }

        let shouldAttempt = force
            || !screenCaptureKitYieldedNothing
            || Date().timeIntervalSince(lastScreenCaptureKitAttempt) >= Self.screenCaptureKitRetryInterval

        if !candidates.isEmpty, shouldAttempt {
            lastScreenCaptureKitAttempt = Date()
            var capturedAny = false
            if #available(macOS 14.0, *) {
                let results = await captureWithScreenCaptureKit(candidates, defaultScale: screen.backingScaleFactor)
                for (windowID, cgImage, scale) in results {
                    self.images[windowID] = cgImage
                    self.imageScales[windowID] = scale
                    self.cacheFailed = false
                    capturedAny = true
                }
            }
            screenCaptureKitYieldedNothing = !capturedAny && images.isEmpty
            if capturedAny {
                NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
            }
        }

        if images.isEmpty {
            cacheFailed = true
            MenuBarLogger.imageCache.info(
                "No menu bar item image could be captured (\(items.count, privacy: .public) items)"
            )
        }
    }

    /// 采样判断整张图是否完全透明，或整张不透明纯色空方块。
    /// 注意：单色模板图标（如白色/黑色 Wi-Fi、蓝牙、代理图标）在透明背景上
    /// 不透明像素的亮度差为 0，但拥有明显的 alpha 轮廓，因此不能误判为空白！
    nonisolated private static func isBlank(_ image: CGImage) -> Bool {
        let sampleSize = 16
        let totalPixels = sampleSize * sampleSize
        var pixels = [UInt8](repeating: 0, count: totalPixels * 4)
        let didDraw = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: sampleSize,
                height: sampleSize,
                bitsPerComponent: 8,
                bytesPerRow: sampleSize * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(
                image,
                in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize)
            )
            return true
        }
        guard didDraw else { return false }

        var minLuma = 255
        var maxLuma = 0
        var opaqueCount = 0
        var transparentCount = 0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[i + 3])
            if alpha < 16 {
                transparentCount += 1
                continue
            }
            opaqueCount += 1
            let luma = (Int(pixels[i]) * 30 + Int(pixels[i + 1]) * 59 + Int(pixels[i + 2]) * 11) / 100
            minLuma = min(minLuma, luma)
            maxLuma = max(maxLuma, luma)
        }

        // 完全透明
        if opaqueCount == 0 { return true }
        // 既有透明背景又有不透明前景像素：这是正常的单色/模板图标，绝非空白
        if transparentCount > 4 && opaqueCount >= 2 { return false }
        // 整张几乎完全不透明且无亮度对比度：大概率是无权限或纯色占位方块
        return (maxLuma - minLuma) < 10
    }

    /// 并发用 ScreenCaptureKit 抓菜单栏图标，并按每个窗口所在显示器的真实缩放率出图。
    @available(macOS 14.0, *)
    private func captureWithScreenCaptureKit(
        _ items: [MenuBarItem],
        defaultScale: CGFloat
    ) async -> [(CGWindowID, CGImage, CGFloat)] {
        guard !items.isEmpty else { return [] }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: false
            )
        } catch {
            MenuBarLogger.imageCache.info(
                "ScreenCaptureKit unavailable: \(error.localizedDescription, privacy: .public)"
            )
            return []
        }

        let windowsByID = Dictionary(
            content.windows.map { ($0.windowID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Precompute (window, scale) on MainActor before concurrent capture
        var targets: [(CGWindowID, SCWindow, CGFloat)] = []
        targets.reserveCapacity(items.count)
        for item in items {
            guard let window = windowsByID[item.windowID] else { continue }
            let winScale = MenuBarGeometry.screen(containing: window.frame)?.backingScaleFactor
                ?? MenuBarGeometry.screen(containing: item.frame)?.backingScaleFactor
                ?? defaultScale
            targets.append((item.windowID, window, max(1.0, winScale)))
        }

        return await withTaskGroup(of: (CGWindowID, CGImage, CGFloat)?.self) { group in
            for (windowID, window, scale) in targets {
                group.addTask {
                    guard let image = await Self.capture(window, scale: scale) else { return nil }
                    return (windowID, image, scale)
                }
            }
            var collected: [(CGWindowID, CGImage, CGFloat)] = []
            for await result in group {
                if let result { collected.append(result) }
            }
            return collected
        }
    }

    @available(macOS 14.0, *)
    nonisolated private static func capture(_ window: SCWindow, scale: CGFloat) async -> CGImage? {
        let pixelWidth = Int((window.frame.width * scale).rounded())
        let pixelHeight = Int((window.frame.height * scale).rounded())
        guard pixelWidth > 1, pixelHeight > 1 else { return nil }

        let configuration = SCStreamConfiguration()
        configuration.width = pixelWidth
        configuration.height = pixelHeight
        configuration.showsCursor = false
        configuration.captureResolution = .best

        let filter = SCContentFilter(desktopIndependentWindow: window)
        guard
            let image = try? await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )
        else {
            return nil
        }
        guard image.width <= 2048, image.height <= 512 else { return nil }
        guard !Self.isBlank(image) else { return nil }
        return image
    }

    /// Returns the cached CGImage for the given item, if available.
    func image(for item: MenuBarItem) -> CGImage? {
        images[item.windowID]
    }

    /// Returns the backing scale factor recorded when `item` was captured.
    func scale(for item: MenuBarItem) -> CGFloat {
        imageScales[item.windowID]
            ?? MenuBarGeometry.screen(containing: item.frame)?.backingScaleFactor
            ?? screen?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 2.0
    }

    /// Returns an accurately point-sized NSImage for `item` (using its own display's scale factor).
    func nsImage(for item: MenuBarItem) -> NSImage? {
        guard let cg = images[item.windowID] else { return nil }
        let s = max(1.0, scale(for: item))
        let ptSize = NSSize(width: CGFloat(cg.width) / s, height: CGFloat(cg.height) / s)
        return NSImage(cgImage: cg, size: ptSize)
    }

    /// Clears the cache.
    func clear() {
        images.removeAll(keepingCapacity: false)
        imageScales.removeAll(keepingCapacity: false)
        cacheFailed = false
        screen = nil
        menuBarHeight = nil
        needsAnotherUpdate = false
        lastAttemptIDs = []
        lastAttemptDate = .distantPast
        lastScreenCaptureKitAttempt = .distantPast
        screenCaptureKitYieldedNothing = false
    }

    /// Checks whether the app has screen recording permission.
    static var hasScreenRecordingPermission: Bool {
        for item in MenuBarItem.getMenuBarItems(onScreenOnly: false, activeSpaceOnly: true) {
            if item.owningApplication != .current {
                return item.title != nil
            }
        }
        return CGPreflightScreenCaptureAccess()
    }
}

//
//  MenuBarItemImageCache.swift
//  FinderX
//
//  菜单栏图标高清图像缓存。
//  同时支持：
//  1. macOS 26+ 整条菜单栏窄带一次截图 + 按图标真实坐标精确裁剪（解决无独立 SCWindow 问题）；
//  2. 旧版 macOS 独立状态栏窗口并发截图回退；
//  3. 按 identityKey 持久保留已捕获图像，使图标进入隐藏折叠态后仍显示真实原生菜单栏图标。
//

import AppKit
import ScreenCaptureKit

@MainActor
final class MenuBarItemImageCache {
    static let shared = MenuBarItemImageCache()

    /// 按窗口号索引的缓存（兼容外部直接读取）。
    private(set) var images: [CGWindowID: CGImage] = [:]

    /// 按稳定身份键索引的缓存（跨展开/隐藏折叠态持久保留真实截图）。
    private var imagesByIdentity: [String: (image: CGImage, scale: CGFloat)] = [:]

    private(set) var imageScales: [CGWindowID: CGFloat] = [:]

    private(set) var screen: NSScreen?

    private(set) var menuBarHeight: CGFloat?

    /// 仅在未授予屏幕录制权限时为 true，避免已授权时误报警告横幅。
    private(set) var cacheFailed = false

    private var lastAttemptKeys: Set<String> = []
    private var lastAttemptDate = Date.distantPast

    private var isUpdating = false
    private var needsAnotherUpdate = false

    private init() {}

    func needsAssetRefresh(for items: [MenuBarItem]) -> Bool {
        guard !isUpdating else { return false }
        let visibleKeys = Set(items.filter { !$0.isOccluded }.map(\.identityKey))
        guard !visibleKeys.isEmpty else { return false }
        if !visibleKeys.isSubset(of: Set(imagesByIdentity.keys)) && visibleKeys != lastAttemptKeys {
            return true
        }
        if imagesByIdentity.isEmpty {
            return Date().timeIntervalSince(lastAttemptDate) > 10
        }
        return false
    }

    /// 在展开隐藏分区或拖拽排序期间快速抓取所有当前在屏图标的真实外观。
    func captureVisibleStripIfPermitted(items: [MenuBarItem]) async {
        guard PermissionManager.isGranted(.screenRecording) else { return }
        let onScreenCandidates = items.filter { !$0.isOccluded && $0.isCompactStatusItem }
        guard !onScreenCandidates.isEmpty else { return }
        if #available(macOS 14.0, *) {
            let captured = await captureFromDisplayMenuBarStrips(onScreenCandidates)
            var updated = false
            for (item, cgImg, scale) in captured {
                images[item.windowID] = cgImg
                imageScales[item.windowID] = scale
                imagesByIdentity[item.identityKey] = (cgImg, scale)
                updated = true
            }
            if updated {
                NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
            }
        }
    }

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
        lastAttemptKeys = Set(items.filter { !$0.isOccluded }.map(\.identityKey))
        lastAttemptDate = Date()

        guard !items.isEmpty else {
            cacheFailed = false
            return
        }

        let activeIdentityKeys = Set(items.map(\.identityKey))
        imagesByIdentity = imagesByIdentity.filter { activeIdentityKeys.contains($0.key) }

        let hasPermission = PermissionManager.isGranted(.screenRecording)
        cacheFailed = !hasPermission
        guard hasPermission else { return }

        let visibleCandidates = items.filter { !$0.isOccluded && $0.isCompactStatusItem }
        guard !visibleCandidates.isEmpty else {
            // 将已有按 identityKey 缓存的图像同步回当前 windowID 映射
            for item in items {
                if let cached = imagesByIdentity[item.identityKey] {
                    images[item.windowID] = cached.image
                    imageScales[item.windowID] = cached.scale
                }
            }
            return
        }

        var capturedAny = false
        if #available(macOS 14.0, *) {
            // 1. 优先通过显示器顶部菜单栏窄条一次性截图并裁剪（完美支持 macOS 26+ MenuBarAgent）
            let stripResults = await captureFromDisplayMenuBarStrips(visibleCandidates)
            var capturedKeys = Set<String>()
            for (item, cgImage, scale) in stripResults {
                images[item.windowID] = cgImage
                imageScales[item.windowID] = scale
                imagesByIdentity[item.identityKey] = (cgImage, scale)
                capturedKeys.insert(item.identityKey)
                capturedAny = true
            }

            // 2. 对未命中的独立窗口项回退单窗口截图（兼容旧版 macOS）
            let remaining = visibleCandidates.filter {
                !capturedKeys.contains($0.identityKey) && (force || imagesByIdentity[$0.identityKey] == nil)
            }
            if !remaining.isEmpty {
                let winResults = await captureWithScreenCaptureKit(remaining, defaultScale: screen.backingScaleFactor)
                for (item, cgImage, scale) in winResults {
                    images[item.windowID] = cgImage
                    imageScales[item.windowID] = scale
                    imagesByIdentity[item.identityKey] = (cgImage, scale)
                    capturedAny = true
                }
            }
        }

        for item in items {
            if let cached = imagesByIdentity[item.identityKey] {
                images[item.windowID] = cached.image
                imageScales[item.windowID] = cached.scale
            }
        }

        if capturedAny {
            NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
        }
    }

    @available(macOS 14.0, *)
    private func captureFromDisplayMenuBarStrips(
        _ items: [MenuBarItem]
    ) async -> [(MenuBarItem, CGImage, CGFloat)] {
        guard !items.isEmpty else { return [] }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            return []
        }

        // 将可见菜单栏项按所属显示器分组，每块显示器最多只截一次顶部 44pt 窄条
        var itemsByDisplay: [CGDirectDisplayID: [MenuBarItem]] = [:]
        for item in items where !item.isOccluded {
            guard let dispID = MenuBarGeometry.displayID(containing: item.frame) else { continue }
            let dispBounds = CGDisplayBounds(dispID)
            guard dispBounds.contains(CGPoint(x: item.frame.midX, y: item.frame.midY)) else { continue }
            itemsByDisplay[dispID, default: []].append(item)
        }

        var output: [(MenuBarItem, CGImage, CGFloat)] = []

        for (dispID, dispItems) in itemsByDisplay {
            guard let scDisplay = content.displays.first(where: { $0.displayID == dispID }) else { continue }
            let dispBounds = CGDisplayBounds(dispID)
            let nsScreen = NSScreen.screens.first(where: { $0.displayID == dispID })
            let scale = max(1.0, nsScreen?.backingScaleFactor ?? 2.0)

            let maxLocalY = dispItems.map { $0.frame.maxY - dispBounds.minY }.max() ?? 36
            let stripPtHeight = min(max(ceil(maxLocalY + 4), 34), 56)
            let stripPtWidth = dispBounds.width
            guard stripPtWidth > 10 else { continue }

            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: stripPtWidth, height: stripPtHeight)
            config.width = Int((stripPtWidth * scale).rounded())
            config.height = Int((stripPtHeight * scale).rounded())
            config.showsCursor = false
            config.captureResolution = .best

            // 排除本应用自身的玻璃悬浮栏窗口，避免截入覆盖层
            let excluded = content.windows.filter {
                $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
                    && $0.frame.height > 34
            }
            let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)
            guard let stripCG = try? await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            ) else {
                continue
            }

            let actualScaleX = CGFloat(stripCG.width) / stripPtWidth
            let actualScaleY = CGFloat(stripCG.height) / stripPtHeight

            for item in dispItems {
                // 跳过轻微裁剪内边距以避开相邻高亮框边缘
                let localRect = CGRect(
                    x: max(0, (item.frame.minX - dispBounds.minX) * actualScaleX),
                    y: max(0, (item.frame.minY - dispBounds.minY) * actualScaleY),
                    width: item.frame.width * actualScaleX,
                    height: item.frame.height * actualScaleY
                ).integral

                guard localRect.width > 2,
                      localRect.height > 2,
                      localRect.maxX <= CGFloat(stripCG.width),
                      localRect.maxY <= CGFloat(stripCG.height),
                      let cropped = stripCG.cropping(to: localRect),
                      !Self.isBlank(cropped)
                else {
                    continue
                }
                output.append((item, cropped, actualScaleX))
            }
        }

        return output
    }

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

        if opaqueCount == 0 { return true }
        if transparentCount > 4 && opaqueCount >= 2 { return false }
        return (maxLuma - minLuma) < 8
    }

    @available(macOS 14.0, *)
    private func captureWithScreenCaptureKit(
        _ items: [MenuBarItem],
        defaultScale: CGFloat
    ) async -> [(MenuBarItem, CGImage, CGFloat)] {
        guard !items.isEmpty else { return [] }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: false
            )
        } catch {
            return []
        }

        let windowsByID = Dictionary(
            content.windows.map { ($0.windowID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var targets: [(MenuBarItem, SCWindow, CGFloat)] = []
        targets.reserveCapacity(items.count)
        for item in items {
            guard let window = windowsByID[item.windowID], window.frame.width <= 480 else { continue }
            let winScale = MenuBarGeometry.screen(containing: window.frame)?.backingScaleFactor
                ?? MenuBarGeometry.screen(containing: item.frame)?.backingScaleFactor
                ?? defaultScale
            targets.append((item, window, max(1.0, winScale)))
        }

        return await withTaskGroup(of: (MenuBarItem, CGImage, CGFloat)?.self) { group in
            for (item, window, scale) in targets {
                group.addTask {
                    guard let image = await Self.capture(window, scale: scale) else { return nil }
                    return (item, image, scale)
                }
            }
            var collected: [(MenuBarItem, CGImage, CGFloat)] = []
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

    func image(for item: MenuBarItem) -> CGImage? {
        imagesByIdentity[item.identityKey]?.image ?? images[item.windowID]
    }

    func scale(for item: MenuBarItem) -> CGFloat {
        imagesByIdentity[item.identityKey]?.scale
            ?? imageScales[item.windowID]
            ?? MenuBarGeometry.screen(containing: item.frame)?.backingScaleFactor
            ?? screen?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 2.0
    }

    func nsImage(for item: MenuBarItem) -> NSImage? {
        guard let cg = image(for: item) else { return nil }
        let s = max(1.0, scale(for: item))
        let ptSize = NSSize(width: CGFloat(cg.width) / s, height: CGFloat(cg.height) / s)
        return NSImage(cgImage: cg, size: ptSize)
    }

    func clear() {
        images.removeAll(keepingCapacity: false)
        imagesByIdentity.removeAll(keepingCapacity: false)
        imageScales.removeAll(keepingCapacity: false)
        cacheFailed = false
        screen = nil
        menuBarHeight = nil
        needsAnotherUpdate = false
        lastAttemptKeys = []
        lastAttemptDate = .distantPast
    }

    static var hasScreenRecordingPermission: Bool {
        PermissionManager.isGranted(.screenRecording)
    }
}

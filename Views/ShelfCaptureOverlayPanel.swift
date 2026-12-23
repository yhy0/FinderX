import AppKit
import Foundation
import ImageIO
import QuartzCore

// MARK: - Direct Liquid Droplet Fly-In & Absorption into File Shelf

/// 截图或复制文件捕获后的直接液态水滴融入动画控制器：
/// 不再在左下角滞留交互卡片，而是立即唤起文件暂存架，
/// 将文件缩略图化作一枚液态玻璃水滴沿平滑弧线飞入暂存架并缩放融入，落地触发暂存架水滴吸收波纹与弹性脉冲。
@MainActor
final class ShelfCaptureOverlayController: NSObject {
    static let shared = ShelfCaptureOverlayController()

    private var flightPanels: [UInt32: NSPanel] = [:]
    private var activeFlightCounts: [UInt32: Int] = [:]

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "gif", "tiff", "tif", "bmp"
    ]

    private override init() {
        super.init()
    }

    func present(urls: [URL], kind: ShelfCaptureKind) {
        guard !urls.isEmpty else { return }

        // 1. 立即写入暂存架并展开暂存架面板，使目标落点可见且随时可操作
        FileShelfService.shared.add(urls: urls)
        FileShelfController.shared.show()

        if FinderMotion.shouldReduceMotion {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem()
            return
        }

        // 2. 确定目标屏幕、起飞点与暂存架落点
        let targetScreenPoint = FileShelfController.shared.shelfTargetScreenPoint()
        let screen = NSScreen.screens.first(where: { $0.frame.contains(targetScreenPoint) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem()
            return
        }

        let startScreenPoint = computeLaunchOrigin(
            kind: kind,
            target: targetScreenPoint,
            on: screen
        )

        launchLiquidDroplet(
            primaryURL: urls[0],
            count: urls.count,
            from: startScreenPoint,
            to: targetScreenPoint,
            on: screen
        )
    }

    /// 从指定屏幕坐标发射液态水滴飞入暂存架（供文件列表/悬浮批量操作岛统一空间连续性使用）。
    func flyToShelf(urls: [URL], from originScreenPoint: NSPoint) {
        guard !urls.isEmpty else { return }
        FileShelfService.shared.add(urls: urls)
        FileShelfController.shared.show()

        if FinderMotion.shouldReduceMotion {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem()
            return
        }

        let targetScreenPoint = FileShelfController.shared.shelfTargetScreenPoint()
        let screen = NSScreen.screens.first(where: { $0.frame.contains(targetScreenPoint) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(originScreenPoint) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem()
            return
        }

        let clampedOrigin = NSPoint(
            x: min(max(originScreenPoint.x, screen.frame.minX + 36), screen.frame.maxX - 36),
            y: min(max(originScreenPoint.y, screen.frame.minY + 36), screen.frame.maxY - 36)
        )
        launchLiquidDroplet(
            primaryURL: urls[0],
            count: urls.count,
            from: clampedOrigin,
            to: targetScreenPoint,
            on: screen
        )
    }

    private func computeLaunchOrigin(kind: ShelfCaptureKind, target: NSPoint, on screen: NSScreen) -> NSPoint {
        let visible = screen.visibleFrame
        let mouse = NSEvent.mouseLocation

        // 优先从当前操作位置（鼠标附近）起飞；若鼠标已紧贴暂存架，或截图场景鼠标在暂存架内，则从屏幕下方/对侧优雅飞入
        var origin: NSPoint
        if visible.contains(mouse) && hypot(mouse.x - target.x, mouse.y - target.y) >= 150 {
            origin = NSPoint(x: mouse.x, y: mouse.y)
        } else if kind == .screenshot {
            let x = (target.x > visible.midX) ? (visible.minX + visible.width * 0.28) : (visible.maxX - visible.width * 0.28)
            origin = NSPoint(x: x, y: visible.minY + 120)
        } else {
            let x = (target.x > visible.midX) ? (target.x - 240) : (target.x + 240)
            origin = NSPoint(x: x, y: max(visible.minY + 100, target.y - 90))
        }

        origin.x = min(max(origin.x, visible.minX + 64), visible.maxX - 64)
        origin.y = min(max(origin.y, visible.minY + 64), visible.maxY - 64)
        return origin
    }

    private func screenIdentifier(for screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func ensureFlightPanel(for screen: NSScreen) -> (UInt32, NSPanel) {
        let screenID = screenIdentifier(for: screen)
        if let existing = flightPanels[screenID] {
            if existing.frame != screen.frame {
                existing.setFrame(screen.frame, display: false)
                existing.contentView?.frame = NSRect(origin: .zero, size: screen.frame.size)
            }
            return (screenID, existing)
        }

        let p = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none

        let host = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        host.wantsLayer = true
        host.layer?.masksToBounds = false
        p.contentView = host
        flightPanels[screenID] = p
        return (screenID, p)
    }

    private func launchLiquidDroplet(
        primaryURL: URL,
        count: Int,
        from startScreen: NSPoint,
        to endScreen: NSPoint,
        on screen: NSScreen
    ) {
        let (screenID, p) = ensureFlightPanel(for: screen)
        guard let hostLayer = p.contentView?.layer else {
            FileShelfController.shared.pulseForIncomingItem(from: endScreen)
            return
        }

        p.orderFrontRegardless()
        activeFlightCounts[screenID, default: 0] += 1

        let start = CGPoint(x: startScreen.x - screen.frame.minX, y: startScreen.y - screen.frame.minY)
        let end = CGPoint(x: endScreen.x - screen.frame.minX, y: endScreen.y - screen.frame.minY)

        // 先用轻量图标立即起飞，避免大图在主线程同步解码造成掉帧
        let initialIcon = FileIconCache.shared.icon(forPath: primaryURL.path, pointSize: 64)

        // 构建液态玻璃水滴图层（在当前外观上下文中解析 CGColor，确保浅/深色切换准确）
        let dropletSize: CGFloat = 86
        let droplet = CALayer()
        droplet.bounds = CGRect(x: 0, y: 0, width: dropletSize, height: dropletSize)
        droplet.position = start
        droplet.cornerRadius = 20
        droplet.cornerCurve = .continuous
        droplet.borderWidth = 1.4
        droplet.shadowOpacity = 0.26
        droplet.shadowRadius = 16
        droplet.shadowOffset = CGSize(width: 0, height: -4)

        let imageLayer = CALayer()
        imageLayer.frame = droplet.bounds.insetBy(dx: 7, dy: 7)
        imageLayer.cornerRadius = 14
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspectFill
        if let cg = initialIcon.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            imageLayer.contents = cg
        }
        droplet.addSublayer(imageLayer)

        // 顶部高光弧面，模拟水滴折射
        let glossLayer = CAGradientLayer()
        glossLayer.frame = droplet.bounds
        glossLayer.cornerRadius = 20
        glossLayer.cornerCurve = .continuous
        glossLayer.locations = [0.0, 0.42, 1.0]
        glossLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        glossLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        droplet.addSublayer(glossLayer)

        var badgeLayer: CATextLayer?
        if count > 1 {
            let badge = CATextLayer()
            badge.string = "+\(count)"
            badge.fontSize = 11
            badge.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
            badge.alignmentMode = .center
            badge.cornerRadius = 9
            badge.contentsScale = screen.backingScaleFactor
            badge.frame = CGRect(x: dropletSize - 28, y: dropletSize - 22, width: 24, height: 18)
            droplet.addSublayer(badge)
            badgeLayer = badge
        }

        let appearance = p.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            droplet.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.78).cgColor
            droplet.borderColor = NSColor.white.withAlphaComponent(0.65).cgColor
            droplet.shadowColor = NSColor.black.cgColor
            glossLayer.colors = [
                NSColor.white.withAlphaComponent(0.42).cgColor,
                NSColor.white.withAlphaComponent(0.05).cgColor,
                NSColor.clear.cgColor
            ]
            badgeLayer?.foregroundColor = NSColor.white.cgColor
            badgeLayer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }

        hostLayer.addSublayer(droplet)

        // 图片文件在后台线程异步解码缩略图，解码完成后无缝替换内容
        let ext = primaryURL.pathExtension.lowercased()
        if Self.imageExtensions.contains(ext) {
            Task { [weak imageLayer] in
                let cg = await Task.detached(priority: .userInitiated) {
                    Self.decodeThumbnailCGImage(for: primaryURL, maxPixelSize: 180)
                }.value
                guard let cg, let imageLayer, imageLayer.superlayer != nil else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                imageLayer.contents = cg
                CATransaction.commit()
            }
        }

        // 构造自然抛物弧线路径
        let midX = (start.x + end.x) * 0.5
        let arcLift = min(130, max(54, hypot(end.x - start.x, end.y - start.y) * 0.24))
        let controlPoint = CGPoint(x: midX, y: max(start.y, end.y) + arcLift)

        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: controlPoint)

        let duration: CFTimeInterval = 0.48

        let posAnim = CAKeyframeAnimation(keyPath: "position")
        posAnim.path = path
        posAnim.duration = duration
        posAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.05, 0.26, 1.0)

        // 水滴缩放：起飞轻弹膨胀 -> 飞行收束 -> 融入瞬间缩成小液珠
        let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
        scaleAnim.values = [0.58, 1.08, 0.88, 0.42, 0.14]
        scaleAnim.keyTimes = [0.0, 0.20, 0.55, 0.84, 1.0]
        scaleAnim.duration = duration
        scaleAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.0, 0.22, 1.0)

        // 圆角由圆角卡片过渡为正圆水滴
        let radiusAnim = CABasicAnimation(keyPath: "cornerRadius")
        radiusAnim.fromValue = 20.0
        radiusAnim.toValue = dropletSize * 0.5
        radiusAnim.duration = duration * 0.85

        // 落地前最后 18% 平滑融入透明
        let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnim.values = [0.0, 1.0, 1.0, 0.0]
        opacityAnim.keyTimes = [0.0, 0.12, 0.80, 1.0]
        opacityAnim.duration = duration

        let group = CAAnimationGroup()
        group.animations = [posAnim, scaleAnim, radiusAnim, opacityAnim]
        group.duration = duration
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false

        droplet.position = end
        droplet.opacity = 0
        droplet.add(group, forKey: "finderx.droplet.flyIn")

        // 落地瞬间触发触控板微震动 + 暂存架水滴吸收波纹 + 弹性脉冲
        DispatchQueue.main.asyncAfter(deadline: .now() + duration * 0.84) {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem(from: endScreen)
        }

        // 动画结束后清理水滴图层；若该屏幕无并发飞行则隐藏其透明画布窗口
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.04) { [weak self] in
            droplet.removeAllAnimations()
            droplet.removeFromSuperlayer()
            guard let self else { return }
            let remaining = max(0, (self.activeFlightCounts[screenID] ?? 1) - 1)
            self.activeFlightCounts[screenID] = remaining
            if remaining == 0 {
                self.flightPanels[screenID]?.orderOut(nil)
            }
        }
    }

    private nonisolated static func decodeThumbnailCGImage(for url: URL, maxPixelSize: CGFloat) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

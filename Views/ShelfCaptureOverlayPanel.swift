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
    private var activeFrameTracks: [UInt32: Set<UUID>] = [:]
    private var releaseWork: [UInt32: DispatchWorkItem] = [:]
    private let idlePanelTTL: TimeInterval = 1.0

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "gif", "tiff", "tif", "bmp"
    ]

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(displayConfigurationChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// orderOut alone may retain the full-screen backing surface. Reuse for a short burst,
    /// then detach the backing view and close the entire panel. Disconnect/resize is immediate.
    private func scheduleIdlePanelRelease(_ screenID: UInt32) {
        releaseWork.removeValue(forKey: screenID)?.cancel()
        flightPanels[screenID]?.orderOut(nil)
        let work = DispatchWorkItem { [weak self] in
            guard let self, (self.activeFlightCounts[screenID] ?? 0) == 0 else { return }
            self.releasePanel(screenID)
        }
        releaseWork[screenID] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idlePanelTTL, execute: work)
    }

    private func releasePanel(_ screenID: UInt32) {
        releaseWork.removeValue(forKey: screenID)?.cancel()
        for token in activeFrameTracks.removeValue(forKey: screenID) ?? [] {
            FileObjectFrameClock.shared.stop(token)
        }
        activeFlightCounts.removeValue(forKey: screenID)
        guard let panel = flightPanels.removeValue(forKey: screenID) else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    #if DEBUG
    var performanceActiveFlights: Int { activeFlightCounts.values.reduce(0,+) }
    var performanceActivePanels: Int { flightPanels.count }
    func finishPerformanceFixture() {
        guard FileShelfService.isPerformanceFixtureActive else{return}
        for screenID in Array(flightPanels.keys) {releasePanel(screenID)}
    }
    #endif

    @objc private func displayConfigurationChanged() {
        let screens = Dictionary(NSScreen.screens.map { (screenIdentifier(for: $0), $0.frame) }, uniquingKeysWith: { first, _ in first })
        for (id, panel) in Array(flightPanels) where screens[id] != panel.frame {
            // Current flight geometry belongs to the old backing coordinate space; acceptance
            // is already complete, so only cancel its transient visual, not the file staging.
            releasePanel(id)
        }
    }

    func present(urls: [URL], kind: ShelfCaptureKind) {
        // A visual arrival can only be emitted for URLs that the shelf accepted.
        let urls = stage(urls: urls)
        guard !urls.isEmpty else { return }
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

    /// Direct native drops use a short local contact merge. Remote captures and explicit
    /// send-to-shelf actions continue using the signature airborne arc.
    @discardableResult
    func acceptDirectDrop(urls: [URL], from origin: NSPoint) -> Bool {
        let urls = stage(urls: urls)
        guard !urls.isEmpty else { return false }
        FileShelfController.shared.show()
        guard !FinderMotion.shouldReduceMotion,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(origin) }) else {
            FileShelfController.shared.pulseForIncomingItem(from: origin)
            return true
        }
        launchLiquidDroplet(primaryURL: urls[0], count: urls.count, from: origin,
                            to: FileShelfController.shared.shelfTargetScreenPoint(), on: screen, directDrop: true)
        return true
    }

    /// 从指定屏幕坐标发射液态水滴飞入暂存架（供文件列表/悬浮批量操作岛统一空间连续性使用）。
    @discardableResult
    func flyToShelf(urls: [URL], from originScreenPoint: NSPoint) -> Bool {
        let urls = stage(urls: urls)
        guard !urls.isEmpty else { return false }
        FileShelfController.shared.show()

        if FinderMotion.shouldReduceMotion {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem()
            return true
        }

        let targetScreenPoint = FileShelfController.shared.shelfTargetScreenPoint()
        let screen = NSScreen.screens.first(where: { $0.frame.contains(targetScreenPoint) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(originScreenPoint) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem()
            return true
        }

        let clampedOrigin = NSPoint(
            x: min(max(originScreenPoint.x, screen.frame.minX + 20), screen.frame.maxX - 20),
            y: min(max(originScreenPoint.y, screen.frame.minY + 20), screen.frame.maxY - 20)
        )
        launchLiquidDroplet(primaryURL: urls[0], count: urls.count, from: clampedOrigin,
                            to: targetScreenPoint, on: screen)
        return true
    }

    private func stage(urls: [URL]) -> [URL] {
        // FileShelfService validates existence and updates existing item lifecycle. A duplicate
        // valid item remains a successful staging action; a missing file is not an arrival.
        let valid = urls.map(\.standardizedFileURL).filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return [] }
        FileShelfService.shared.add(urls: valid)
        var seen = Set<String>()
        return valid.filter { FileShelfService.shared.indexForPath($0.path) != nil && seen.insert($0.path).inserted }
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
        releaseWork.removeValue(forKey: screenID)?.cancel()
        if let existing = flightPanels[screenID] {
            if existing.frame == screen.frame { return (screenID, existing) }
            releasePanel(screenID)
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
        on screen: NSScreen,
        directDrop: Bool = false
    ) {
        guard let plannedFrame = FileShelfController.shared.shelfMergeFrame(predicted: true),
              let plannedContact = ShelfLiquidMergeGeometry.contact(shelf: plannedFrame, display: screen.frame, origin: startScreen) else {
            FinderHaptics.alignment()
            FileShelfController.shared.pulseForIncomingItem(from: endScreen)
            return
        }
        let (screenID, p) = ensureFlightPanel(for: screen)
        guard let hostLayer = p.contentView?.layer else {
            if (activeFlightCounts[screenID] ?? 0) == 0 { scheduleIdlePanelRelease(screenID) }
            FileShelfController.shared.pulseForIncomingItem(from: endScreen)
            return
        }
        p.orderFrontRegardless()
        activeFlightCounts[screenID, default: 0] += 1

        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY)
        }
        // A direct drop already inside the shelf begins at the nearest usable rim; it should
        // not perform a long loop out and back from the accepted row.
        let visualOrigin = directDrop || plannedFrame.contains(startScreen)
            ? plannedContact.point(outward: plannedContact.radius * 1.72) : startScreen
        let start = local(visualOrigin)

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
            badge.cornerCurve = .continuous
            badge.contentsScale = screen.backingScaleFactor
            badge.frame = CGRect(x: dropletSize - 28, y: dropletSize - 22, width: 24, height: 18)
            droplet.addSublayer(badge)
            badgeLayer = badge
        }

        let appearance = p.effectiveAppearance
        var liquidFill = NSColor.controlBackgroundColor.withAlphaComponent(0.78).cgColor
        var liquidSeam = NSColor.controlBackgroundColor.withAlphaComponent(0.24).cgColor
        appearance.performAsCurrentDrawingAppearance {
            liquidFill = NSColor.controlBackgroundColor.withAlphaComponent(0.78).cgColor
            liquidSeam = NSColor.controlBackgroundColor.withAlphaComponent(0.24).cgColor
            droplet.backgroundColor = liquidFill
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

        // A single surface silhouette. The fill, open rim and highlight use the same changing
        // Bezier contour; the gradient fades into the real shelf material without a closing seam.
        let bridge = CALayer()
        bridge.opacity = 0
        let bridgeFill = CAGradientLayer()
        bridgeFill.colors = [liquidSeam, liquidFill, liquidFill]
        bridgeFill.locations = [0, 0.20, 1]
        let bridgeMask = CAShapeLayer()
        bridgeMask.fillColor = NSColor.white.cgColor
        bridgeFill.mask = bridgeMask
        bridge.addSublayer(bridgeFill)
        let bridgeGloss = CAGradientLayer()
        bridgeGloss.colors = [NSColor.white.withAlphaComponent(0.24).cgColor, NSColor.clear.cgColor]
        bridgeGloss.startPoint = CGPoint(x: 0.45, y: 1)
        bridgeGloss.endPoint = CGPoint(x: 0.55, y: 0)
        let glossMask = CAShapeLayer()
        glossMask.fillColor = NSColor.white.cgColor
        bridgeGloss.mask = glossMask
        bridge.addSublayer(bridgeGloss)
        let bridgeRim = CAShapeLayer()
        bridgeRim.fillColor = nil
        bridgeRim.strokeColor = NSColor.white.withAlphaComponent(0.64).cgColor
        bridgeRim.lineWidth = 1.4
        bridgeRim.lineCap = .round
        bridgeRim.lineJoin = .round
        bridge.addSublayer(bridgeRim)
        hostLayer.insertSublayer(bridge, below: droplet)

        let horizontalOrVerticalDistance = hypot(visualOrigin.x - plannedContact.anchor.x, visualOrigin.y - plannedContact.anchor.y)
        let flightDuration: CFTimeInterval = directDrop ? 0.09 : (horizontalOrVerticalDistance < 140 ? 0.18 : 0.34)
        let contactDuration: CFTimeInterval = 0.27
        let started = CACurrentMediaTime()
        var preferredEdge = plannedContact.edge
        var lastContactFrame: NSRect?
        var cachedContact: ShelfLiquidMergeGeometry.Contact?
        var lastMergeStamp: FileShelfController.MergeLayoutStamp?
        var cachedIconRect: NSRect?
        var iconLookupRetried = false
        var frameToken: UUID?
        var didContact = false
        var finished = false
        let finish: (NSPoint?) -> Void = { [weak self] impact in
            guard !finished else { return }
            finished = true
            droplet.removeAllAnimations()
            droplet.removeFromSuperlayer()
            bridge.removeFromSuperlayer()
            // Acceptance precedes every visual. If the user removed the item midflight,
            // do not celebrate an object that is no longer in the shelf.
            if let impact, FileShelfService.shared.indexForPath(primaryURL.standardizedFileURL.path) != nil {
                FinderHaptics.alignment()
                FileShelfController.shared.pulseForIncomingItem(from: impact, edgeContact: true)
            }
            guard let self else { return }
            if let frameToken { self.activeFrameTracks[screenID]?.remove(frameToken) }
            let remaining = max(0, (self.activeFlightCounts[screenID] ?? 1) - 1)
            self.activeFlightCounts[screenID] = remaining
            if remaining == 0 { self.scheduleIdlePanelRelease(screenID) }
        }
        func ease(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
        func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
        func mixPoint(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: mix(a.x, b.x, t), y: mix(a.y, b.y, t))
        }

        // Shared native display clock: follow the actual target display, not a fixed 60Hz
        // timer. The contact candidate is cached until live shelf geometry actually changes.
        let track = FileObjectFrameClock.shared.begin(screen: screen, duration: flightDuration + contactDuration) { now in
            guard !finished else { return false }
            guard let liveFrame = FileShelfController.shared.shelfMergeFrame() else {
                finish(nil); return false
            }
            if FinderMotion.shouldReduceMotion {
                finish(FileShelfController.shared.shelfTargetScreenPoint()); return false
            }
            if liveFrame != lastContactFrame {
                lastContactFrame = liveFrame
                cachedContact = ShelfLiquidMergeGeometry.contact(shelf: liveFrame, display: screen.frame,
                    origin: startScreen, preferred: preferredEdge)
            }
            var contact = cachedContact
            // During a shelf expansion a tiny transitional rect may lack a usable side.
            // The predicted edge is only a flight target; a contact contour must always
            // attach to the live rect, or skip it instead of connecting to empty space.
            let elapsed = now - started
            if contact == nil && elapsed < flightDuration { contact = plannedContact }
            guard let contact else {
                finish(FileShelfController.shared.shelfTargetScreenPoint()); return false
            }
            preferredEdge = contact.edge
            let normal = contact.edge.outward
            let radius = contact.radius
            let end = local(contact.point(outward: radius))
            let finalScale = radius / (dropletSize * 0.5)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if elapsed < flightDuration {
                let raw = CGFloat(min(1, elapsed / flightDuration))
                // Ease into contact, not a bounce away from the shelf. The final circle's
                // radius matches the opening shape's belly for a seamless handoff.
                let t = 1 - pow(1 - raw, 2.4)
                let distance = hypot(end.x - start.x, end.y - start.y)
                let lift = directDrop ? 0 : min(110, max(4, distance * 0.22))
                let control = CGPoint(x: (start.x + end.x) * 0.5, y: max(start.y, end.y) + lift)
                let u = 1 - t
                droplet.position = CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                                           y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
                let startScale: CGFloat = horizontalOrVerticalDistance < 140 ? finalScale * 0.86 : 0.60
                let rise = horizontalOrVerticalDistance < 140 ? 0.06 : 0.22
                let scale = mix(startScale, finalScale, t) + CGFloat(rise) * sin(.pi * t)
                droplet.transform = CATransform3DMakeScale(scale, scale, 1)
                droplet.cornerRadius = mix(20, dropletSize * 0.5, t)
                glossLayer.cornerRadius = droplet.cornerRadius
                droplet.opacity = Float(min(1, raw * 8))
            } else {
                let progress = CGFloat(min(1, (elapsed - flightDuration) / contactDuration))
                if !didContact {
                    didContact = true
                    // Replace only the drop material. The exact same thumbnail/icon layer
                    // continues its journey; the live file shelf remains fully interactive.
                    droplet.backgroundColor = NSColor.clear.cgColor
                    droplet.borderColor = NSColor.clear.cgColor
                    droplet.shadowOpacity = 0
                    glossLayer.opacity = 0
                }
                let extent = radius * 2 + 5
                let anchor = local(contact.anchor)
                let bridgeFrame = CGRect(x: anchor.x - extent, y: anchor.y - extent,
                                         width: extent * 2, height: extent * 2)
                if bridge.frame != bridgeFrame {
                    bridge.frame = bridgeFrame
                    bridgeFill.frame = bridge.bounds
                    bridgeMask.frame = bridgeFill.bounds
                    bridgeGloss.frame = bridge.bounds
                    glossMask.frame = bridgeGloss.bounds
                    bridgeRim.frame = bridge.bounds
                }
                bridge.opacity = Float(1 - ease(max(0, (progress - 0.82) / 0.18)))
                let localAnchor = CGPoint(x: extent, y: extent)
                let localContact = ShelfLiquidMergeGeometry.Contact(edge: contact.edge, anchor: localAnchor, radius: radius)
                let contour = ShelfLiquidMergeGeometry.contour(contact: localContact, progress: progress)
                bridgeMask.path = contour.fill
                glossMask.path = contour.fill
                let gradientStart = CGPoint(x: 0.5 - normal.dx * 0.015, y: 0.5 - normal.dy * 0.015)
                let gradientEnd = CGPoint(x: 0.5 + normal.dx * 0.48, y: 0.5 + normal.dy * 0.48)
                if bridgeFill.startPoint != gradientStart { bridgeFill.startPoint = gradientStart }
                if bridgeFill.endPoint != gradientEnd { bridgeFill.endPoint = gradientEnd }
                bridgeRim.path = contour.openOutline
                bridgeRim.lineWidth = mix(1.4, 0.65, progress)
                bridgeRim.opacity = Float(1 - progress * 0.35)

                let stamp = FileShelfController.shared.shelfMergeLayoutStamp()
                if stamp != lastMergeStamp {
                    lastMergeStamp = stamp
                    cachedIconRect = FileShelfController.shared.shelfMergeIconRect(for: primaryURL)
                    iconLookupRetried = false
                } else if cachedIconRect == nil, !iconLookupRetried, progress > 0.25 {
                    // One retry for a just-materialized cell, not an O(n) row scan every frame.
                    cachedIconRect = FileShelfController.shared.shelfMergeIconRect(for: primaryURL)
                    iconLookupRetried = true
                }
                let iconDestination = cachedIconRect
                let fallback = contact.point(outward: -min(30, (contact.edge == .left || contact.edge == .right ? liveFrame.width : liveFrame.height) * 0.30))
                let target = local(iconDestination.map { CGPoint(x: $0.midX, y: $0.midY) } ?? fallback)
                let settle = ease(progress)
                let bellyCenter = CGPoint(x: bridgeFrame.minX + contour.bellyCenter.x, y: bridgeFrame.minY + contour.bellyCenter.y)
                let iconEdge = iconDestination.map { min($0.width, $0.height) } ?? 18
                let iconScale = min(finalScale, iconEdge / (dropletSize - 14))
                droplet.position = mixPoint(bellyCenter, target, settle)
                let scale = mix(finalScale, iconScale, settle)
                droplet.transform = CATransform3DMakeScale(scale, scale, 1)
                droplet.opacity = Float(1 - ease(max(0, (progress - 0.72) / 0.28)))
                badgeLayer?.opacity = Float(1 - ease(min(1, progress * 2)))
            }
            CATransaction.commit()
            if elapsed >= flightDuration + contactDuration {
                finish(contact.anchor)
                return false
            }
            return true
        }
        frameToken = track
        activeFrameTracks[screenID, default: []].insert(track)
        // Initial model frame is visible immediately, before the first native display tick.
        droplet.transform = CATransform3DMakeScale(0.55, 0.55, 1)
        droplet.opacity = 0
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

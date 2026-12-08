//
//  MenuBarItem.swift
//  Orbit
//
//  A representation of an item in the menu bar. Each status item is a
//  window at kCGStatusWindowLevel; we enumerate them via CGS private APIs
//  and wrap each one in this struct. Used for item listing, display names,
//  and determining which items belong to which section.
//

import ApplicationServices
import AppKit

struct MenuBarItem: Equatable, Hashable {
    /// The item's underlying window.
    let window: WindowInfo

    /// The window ID.
    var windowID: CGWindowID { window.windowID }

    /// The frame in screen coordinates.
    var frame: CGRect { window.frame }

    /// The window title (e.g. "WiFi", "BentoBox" for Control Center).
    var title: String? { window.title }

    /// Whether the item is on screen.
    var isOnScreen: Bool { window.isOnScreen }

    /// The process that owns the item.
    var owningApplication: NSRunningApplication? { window.owningApplication }

    /// The owner's name.
    var ownerName: String? { window.ownerName }

    /// Ice 用 bundle + title 作为项身份。窗口号和 X 坐标在 macOS 26 上会抖。
    var identityKey: String {
        let owner = owningApplication?.bundleIdentifier
            ?? ownerName
            ?? "\(window.ownerPID)"
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty
        {
            return "\(owner)|\(title)"
        }
        return "\(owner)|\(windowID)"
    }

    /// 真正的菜单栏图标是一条很矮的细条。展开后的分隔项接近一屏宽，
    /// 误识别的普通窗口也会更大；这两类都不能当图标去截图或排进布局。
    var isCompactStatusItem: Bool {
        frame.width > 1
            && frame.height > 1
            && frame.width <= 480
            && frame.height <= 80
    }

    /// Whether the item can be hidden (some system items can't).
    var canBeHidden: Bool {
        // Items owned by the window server itself shouldn't be moved.
        if window.isWindowServerWindow { return false }

        // Known non-hideable items (matched by title).
        if let title {
            let nonHideableTitles: Set<String> = [
                "AudioVideoModule", // screen/audio recording indicator
                "FaceTime",
                "MusicRecognition", // Shazam
            ]
            if nonHideableTitles.contains(title) { return false }
        }

        return true
    }

    /// Whether the item can be moved (some system items are immovable).
    var isMovable: Bool {
        if let title {
            let immovableTitles: Set<String> = [
                "Clock",
                "Siri",
                "BentoBox", // Control Center
            ]
            if immovableTitles.contains(title) { return false }
        }
        return true
    }

    /// A user-friendly display name.
    var displayName: String {
        MenuBarItemNaming.displayName(for: self)
    }

    init(window: WindowInfo) {
        self.window = window
    }

    init?(windowID: CGWindowID) {
        // CGS 给出的菜单栏窗口在 macOS 26 上可能被控制中心托管，
        // layer 不再等于 kCGStatusWindowLevel。只要 CGWindowList 能
        // 查到这条窗口，就当作菜单栏项，否则布局会漏掉分隔项。
        if let window = WindowInfo(windowID: windowID) {
            self.window = window
            return
        }
        // 没有屏幕录制时，CGWindowList 只回本进程窗口。CGS 已经给出了
        // 窗口号和坐标，就用坐标合成，避免把其他 App 的图标直接丢掉。
        guard let frame = MenuBarBridging.getWindowFrame(for: windowID),
              frame.width > 1, frame.height > 1
        else {
            return nil
        }
        self.window = WindowInfo(
            windowID: windowID,
            frame: frame,
            title: nil,
            layer: Int(kCGStatusWindowLevel),
            alpha: 1,
            ownerPID: 0,
            ownerName: nil,
            isOnScreen: false
        )
    }

    /// 在 Window Server 列表里找不到对应项时，用 CGS 坐标合成一条记录，
    /// 让隐藏区分隔项仍能作为拖放锚点。
    static func synthetic(
        windowID: CGWindowID,
        frame: CGRect,
        title: String?,
        ownerPID: pid_t
    ) -> MenuBarItem {
        MenuBarItem(
            window: WindowInfo(
                windowID: windowID,
                frame: frame,
                title: title,
                layer: Int(kCGStatusWindowLevel),
                alpha: 1,
                ownerPID: ownerPID,
                ownerName: NSRunningApplication(processIdentifier: ownerPID)?
                    .localizedName,
                isOnScreen: false
            )
        )
    }

    // MARK: - Bulk Query

    /// Returns all menu bar items on the given display (or all displays if `nil`),
    /// optionally filtered to on-screen and/or active-space items.
    static func getMenuBarItems(
        on display: CGDirectDisplayID? = nil,
        onScreenOnly: Bool,
        activeSpaceOnly: Bool
    ) -> [MenuBarItem] {
        var option: MenuBarBridging.WindowListOption = [.menuBarItems]

        if onScreenOnly { option.insert(.onScreen) }
        if activeSpaceOnly { option.insert(.activeSpace) }

        var boundsFilter: (CGWindowID) -> Bool = { _ in true }
        if let display {
            let displayBounds = CGDisplayBounds(display)
            boundsFilter = { windowID in
                guard let frame = MenuBarBridging.getWindowFrame(for: windowID) else { return false }
                return displayBounds.intersects(frame)
            }
        }

        // 隐藏区分隔项展开后会落到屏幕外。再按 activeSpace 过滤会把它
        // 丢掉，布局就会一直停在「分隔项尚未就绪」，拖到隐藏区也没有锚点。
        var items = MenuBarBridging.getWindowList(option: option)
            .filter(boundsFilter)
            .compactMap { MenuBarItem(windowID: $0) }
        func displayScopedKey(for item: MenuBarItem) -> String {
            let disp = display ?? MenuBarGeometry.displayID(containing: item.frame) ?? 0
            return "\(disp)|\(item.identityKey)"
        }
        var seenIDs = Set(items.map(\.windowID))
        var seenKeys = Set(items.map(displayScopedKey))

        // macOS 26+：单个状态项不再是 kCGStatusWindowLevel 的细条窗口，
        // 而是控制中心 / MenuBarAgent 里的 extras。CGS 列表经常只剩本
        // App 的分隔项，布局就会空着。用每个 App 的 AX extras 把图标补回来。
        for extra in extrasMenuBarItems() {
            if let display {
                let displayBounds = CGDisplayBounds(display)
                guard displayBounds.intersects(extra.frame) else { continue }
            }
            if seenIDs.contains(extra.windowID) { continue }
            // 多屏时按 (display, identityKey) 去重，保留每块屏各自那一行，
            // 交给 MenuBarLayoutModel 精准挑选当前目标屏幕的行。
            let scopedKey = displayScopedKey(for: extra)
            if seenKeys.contains(scopedKey) { continue }
            if items.contains(where: {
                abs($0.frame.midX - extra.frame.midX) < 6
                    && abs($0.frame.minY - extra.frame.minY) < 6
            }) {
                continue
            }
            seenIDs.insert(extra.windowID)
            seenKeys.insert(scopedKey)
            items.append(extra)
        }

        return items.sorted { $0.frame.maxX < $1.frame.maxX }
    }

    /// 遍历正在跑的 App 的 `AXExtrasMenuBar`，得到真正的单图标坐标。
    /// 结果缓存约一秒，避免 3 秒心跳把辅助功能 IPC 打满。
    private static var extrasCacheDate = Date.distantPast
    private static var extrasCache: [MenuBarItem] = []

    static func invalidateExtrasCache() {
        extrasCacheDate = .distantPast
        extrasCache = []
    }

    static func extrasMenuBarItems() -> [MenuBarItem] {
        guard PermissionManager.isGranted(.accessibility) else { return [] }
        if Date().timeIntervalSince(extrasCacheDate) < 1.2 {
            return extrasCache
        }

        var items: [MenuBarItem] = []
        let alwaysInclude: Set<String> = [
            "com.apple.controlcenter",
            "com.apple.systemuiserver",
        ]
        let controlTitles: Set<String> = ["SItem", "HItem", "AHItem"]
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard !app.isTerminated, app.isFinishedLaunching else { return false }
            if let bundleID = app.bundleIdentifier, alwaysInclude.contains(bundleID) {
                return true
            }
            return app.activationPolicy == .regular || app.activationPolicy == .accessory
        }
        for app in apps {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.05)
            var extrasRef: CFTypeRef?
            let extrasError = AXUIElementCopyAttributeValue(
                axApp,
                kAXExtrasMenuBarAttribute as CFString,
                &extrasRef
            )
            guard extrasError == .success,
                  let extras = extrasRef,
                  CFGetTypeID(extras) == AXUIElementGetTypeID()
            else { continue }

            var childrenRef: CFTypeRef?
            AXUIElementCopyAttributeValue(
                extras as! AXUIElement,
                kAXChildrenAttribute as CFString,
                &childrenRef
            )
            guard let children = childrenRef as? [AXUIElement] else { continue }

            for (siblingIndex, child) in children.enumerated() {
                guard let frame = axFrame(of: child),
                      frame.width > 1, frame.height > 1
                else { continue }

                let identifier = axString(child, "AXIdentifier")
                let title = axString(child, kAXTitleAttribute)
                    ?? axString(child, kAXDescriptionAttribute)
                    ?? identifier
                let isOwnControl = app.processIdentifier == ownPID
                    && controlTitles.contains(title ?? "")
                // 展开后的 HItem 接近一屏宽，不能当普通图标丢掉，否则分隔项永远对不上。
                guard isOwnControl || (frame.width <= 480 && frame.height <= 80) else {
                    continue
                }

                var windowID: CGWindowID = 0
                _ = AXUIElementGetWindow(child, &windowID)
                if windowID == 0 {
                    // Ice 用真实窗口号当身份。坐标会抖 1pt，按 minX 合成 ID
                    // 会让布局每几秒换一轮，滚动条也被弹回末尾。
                    windowID = stableSyntheticWindowID(
                        pid: app.processIdentifier,
                        key: title,
                        siblingIndex: siblingIndex
                    )
                }

                items.append(
                    .synthetic(
                        windowID: windowID,
                        frame: frame,
                        title: title,
                        ownerPID: app.processIdentifier
                    )
                )
            }
        }

        extrasCacheDate = Date()
        extrasCache = items
        return items
    }

    private static func axString(_ element: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &ref)
        guard error == .success else { return nil }
        let value = (ref as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }

    /// 进程内稳定、不随坐标抖动。Ice 的 `MenuBarItemInfo` 也是 bundle + title，
    /// 而不是窗口号或 X 坐标。
    private static func stableSyntheticWindowID(
        pid: pid_t,
        key: String?,
        siblingIndex: Int
    ) -> CGWindowID {
        var hash: UInt64 = 5381
        hash = hash &* 33 &+ UInt64(UInt32(bitPattern: pid))
        let material = (key?.isEmpty == false) ? key! : "#\(siblingIndex)"
        for byte in material.utf8 {
            hash = hash &* 33 &+ UInt64(byte)
        }
        let id = UInt32(truncatingIfNeeded: hash)
        return id == 0 ? 1 : id
    }

    private static func axFrame(of element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef)
        guard let positionRef, let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionRef as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        guard size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }
}

// MARK: - 可读名称

enum MenuBarItemNaming {
    private static let genericTitlePattern = "^Item-\\d+$"

    /// 控制中心窗口标题 → 中文名。Item-0 这种占位不在表里，交给辅助功能。
    private static let controlCenterTitles: [String: String] = [
        "WiFi": "无线局域网",
        "Bluetooth": "蓝牙",
        "AirDrop": "隔空投送",
        "Spotlight": "聚焦",
        "WWAN": "蜂窝网络",
        "Battery": "电池",
        "NowPlaying": "正在播放",
        "BentoBox": "控制中心",
        "Clock": "时钟",
        "Focus": "专注模式",
        "FocusModes": "专注模式",
        "Sound": "声音",
        "Display": "显示器",
        "ScreenMirroring": "屏幕镜像",
        "AirPlayMirroring": "隔空播放",
        "UserSwitcher": "用户切换",
        "KeyboardBrightness": "键盘亮度",
        "Hearing": "听觉",
        "MusicRecognition": "识别音乐",
        "AudioVideoModule": "录制指示",
        "FaceTime": "FaceTime",
        "Siri": "Siri",
        "VPN": "VPN",
        "com.apple.menuextra.TimeMachine": "时间机器",
        "TimeMachine": "时间机器",
    ]

    private static var extrasByMidX: [(midX: CGFloat, title: String)] = []

    static func refreshAccessibilityTitles() {
        extrasByMidX = extrasMenuBarTitles()
    }

    static func displayName(for item: MenuBarItem) -> String {
        let appName = item.owningApplication?.localizedName
            ?? item.ownerName
            ?? "未知"
        let rawTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = usefulTitle(rawTitle) ?? accessibilityTitle(near: item.frame)

        if let title {
            if isControlCenter(item) {
                return controlCenterTitles[title] ?? title
            }
            if title == appName { return appName }
            return "\(appName) — \(title)"
        }

        if isControlCenter(item) {
            return accessibilityTitle(near: item.frame)
                ?? controlCenterTitles[rawTitle ?? ""]
                ?? appName
        }
        return appName
    }

    /// 截图失败时的替身图标。优先返回高质量应用图标或精确的系统 SF Symbol，
    /// 控制中心托管的第三方项不会误用控制中心格子图标。
    static func fallbackIcon(for item: MenuBarItem) -> NSImage? {
        let rawTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = usefulTitle(rawTitle) ?? accessibilityTitle(near: item.frame)

        if let title, let symbol = matchedControlCenterSymbol(for: title) {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            image?.isTemplate = true
            return image
        }

        if !isControlCenter(item) {
            if item.owningApplication?.bundleIdentifier == "com.apple.TextInputMenuAgent" {
                let img = NSImage(systemSymbolName: "keyboard", accessibilityDescription: title)
                img?.isTemplate = true
                return img
            }
            if let appIcon = item.owningApplication?.icon {
                return appIcon
            }
            if let bundleURL = item.owningApplication?.bundleURL {
                return NSWorkspace.shared.icon(forFile: bundleURL.path)
            }
        }

        if let title, let app = runningApp(matching: title) {
            return app.icon
        }

        return nil
    }

    private static func matchedControlCenterSymbol(for title: String) -> String? {
        if let exact = controlCenterSymbolName[title] { return exact }
        let lower = title.lowercased()
        if lower.contains("wi-fi") || lower.contains("wifi") || title.contains("无线") { return "wifi" }
        if lower.contains("bluetooth") || title.contains("蓝牙") { return "dot.radiowaves.left.and.right" }
        if lower.contains("battery") || title.contains("电池") { return "battery.100" }
        if lower.contains("spotlight") || title.contains("聚焦") { return "magnifyingglass" }
        if lower.contains("sound") || lower.contains("volume") || title.contains("声音") { return "speaker.wave.2.fill" }
        if lower.contains("clock") || title.contains("时钟") { return "clock" }
        if lower.contains("focus") || title.contains("专注") { return "moon.fill" }
        if lower.contains("airdrop") || title.contains("隔空投送") { return "airdrop" }
        if lower.contains("vpn") { return "network.badge.shield.half.filled" }
        if lower.contains("input") || title.contains("输入法") { return "keyboard" }
        return nil
    }

    private static let controlCenterSymbolName: [String: String] = [
        "WiFi": "wifi",
        "Bluetooth": "dot.radiowaves.left.and.right",
        "AirDrop": "airdrop",
        "Spotlight": "magnifyingglass",
        "WWAN": "antenna.radiowaves.left.and.right",
        "Battery": "battery.100",
        "NowPlaying": "music.note",
        "BentoBox": "switch.2",
        "Clock": "clock",
        "Focus": "moon.fill",
        "FocusModes": "moon.fill",
        "Sound": "speaker.wave.2.fill",
        "Display": "sun.max",
        "ScreenMirroring": "airplayvideo",
        "AirPlayMirroring": "airplayvideo",
        "UserSwitcher": "person.crop.circle",
        "KeyboardBrightness": "keyboard",
        "Hearing": "ear",
        "MusicRecognition": "shazam.logo",
        "AudioVideoModule": "record.circle",
        "FaceTime": "video.fill",
        "Siri": "mic.fill",
        "VPN": "network.badge.shield.half.filled",
        "TimeMachine": "clock.arrow.circlepath",
        "com.apple.menuextra.TimeMachine": "clock.arrow.circlepath",
        "无线局域网": "wifi",
        "蓝牙": "dot.radiowaves.left.and.right",
        "隔空投送": "airdrop",
        "聚焦": "magnifyingglass",
        "蜂窝网络": "antenna.radiowaves.left.and.right",
        "电池": "battery.100",
        "正在播放": "music.note",
        "控制中心": "switch.2",
        "时钟": "clock",
        "专注模式": "moon.fill",
        "声音": "speaker.wave.2.fill",
        "显示器": "sun.max",
        "屏幕镜像": "airplayvideo",
        "隔空播放": "airplayvideo",
    ]

    private static func runningApp(matching title: String) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications
        if let exact = apps.first(where: { $0.localizedName == title }) {
            return exact
        }
        return apps.first { app in
            guard let name = app.localizedName else { return false }
            return title.localizedCaseInsensitiveContains(name)
                || name.localizedCaseInsensitiveContains(title)
        }
    }

    private static func usefulTitle(_ title: String?) -> String? {
        guard let title, !title.isEmpty else { return nil }
        if title.range(of: genericTitlePattern, options: .regularExpression) != nil { return nil }
        return title
    }

    private static func isControlCenter(_ item: MenuBarItem) -> Bool {
        item.owningApplication?.bundleIdentifier == "com.apple.controlcenter"
            || item.ownerName == "Control Center"
            || item.ownerName == "控制中心"
    }

    private static func accessibilityTitle(near frame: CGRect) -> String? {
        extrasByMidX
            .min(by: { abs($0.midX - frame.midX) < abs($1.midX - frame.midX) })
            .flatMap { extra in
                abs(extra.midX - frame.midX) <= max(frame.width, 24) ? extra.title : nil
            }
    }

    private static func extrasMenuBarTitles() -> [(midX: CGFloat, title: String)] {
        guard PermissionManager.isGranted(.accessibility) else { return [] }

        let bundleIDs = [
            "com.apple.controlcenter",
            "com.apple.systemuiserver",
        ]
        var result: [(midX: CGFloat, title: String)] = []

        for bundleID in bundleIDs {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            for app in apps {
                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                var extrasRef: CFTypeRef?
                let extrasError = AXUIElementCopyAttributeValue(
                    axApp,
                    kAXExtrasMenuBarAttribute as CFString,
                    &extrasRef
                )
                guard extrasError == .success,
                      let extras = extrasRef,
                      CFGetTypeID(extras) == AXUIElementGetTypeID()
                else { continue }

                var childrenRef: CFTypeRef?
                AXUIElementCopyAttributeValue(
                    extras as! AXUIElement,
                    kAXChildrenAttribute as CFString,
                    &childrenRef
                )
                guard let children = childrenRef as? [AXUIElement] else { continue }

                for child in children {
                    var titleRef: CFTypeRef?
                    AXUIElementCopyAttributeValue(
                        child,
                        kAXTitleAttribute as CFString,
                        &titleRef
                    )
                    var descriptionRef: CFTypeRef?
                    AXUIElementCopyAttributeValue(
                        child,
                        kAXDescriptionAttribute as CFString,
                        &descriptionRef
                    )
                    let title = (titleRef as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let description = (descriptionRef as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let name = usefulTitle(title) ?? usefulTitle(description)
                    guard let name, !name.isEmpty else { continue }

                    var positionRef: CFTypeRef?
                    var sizeRef: CFTypeRef?
                    AXUIElementCopyAttributeValue(
                        child,
                        kAXPositionAttribute as CFString,
                        &positionRef
                    )
                    AXUIElementCopyAttributeValue(
                        child,
                        kAXSizeAttribute as CFString,
                        &sizeRef
                    )
                    guard let positionRef,
                          let sizeRef,
                          CFGetTypeID(positionRef) == AXValueGetTypeID(),
                          CFGetTypeID(sizeRef) == AXValueGetTypeID()
                    else { continue }

                    var point = CGPoint.zero
                    var size = CGSize.zero
                    AXValueGetValue(positionRef as! AXValue, .cgPoint, &point)
                    AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
                    result.append((midX: point.x + size.width / 2, title: name))
                }
            }
        }
        return result
    }
}


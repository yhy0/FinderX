//
//  MenuBarItem.swift
//  FinderX
//
//  菜单栏项统一数据模型。兼容旧版 macOS (CGS 状态栏独立窗口) 与
//  macOS 26+ (MenuBarAgent 托管 + AXExtrasMenuBar 枚举及溢出折叠态 isOccluded)。
//

import ApplicationServices
import AppKit

struct MenuBarItem: Equatable, Hashable {
    /// 底层窗口信息（或 AX 合成信息）。
    let window: WindowInfo

    /// 在 macOS 26+ 下，当图标被展开的分隔项挤入溢出隐藏区时，其仍在 AXExtrasMenuBar 中，
    /// 但屏幕尺寸可能变为 0；标记为 `isOccluded = true` 以便准确归入隐藏分区并在悬浮栏展示。
    let isOccluded: Bool

    var windowID: CGWindowID { window.windowID }

    var frame: CGRect { window.frame }

    var title: String? { window.title }

    var isOnScreen: Bool { !isOccluded && window.isOnScreen }

    var owningApplication: NSRunningApplication? { window.owningApplication }

    var ownerName: String? { window.ownerName }

    /// 跨刷新周期稳定的菜单栏项身份键。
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

    /// 是否为常规紧凑型状态栏图标（排除展开后的超宽分隔项与整屏菜单栏背景窗口）。
    var isCompactStatusItem: Bool {
        if isOccluded {
            let controlDividers: Set<String> = [
                ControlItem.Identifier.hidden.rawValue,
                ControlItem.Identifier.alwaysHidden.rawValue,
            ]
            return !controlDividers.contains(title ?? "")
        }
        return frame.width > 1
            && frame.height > 1
            && frame.width <= 480
            && frame.height <= 80
    }

    /// 是否允许被隐藏。
    var canBeHidden: Bool {
        if window.isWindowServerWindow { return false }
        if owningApplication?.bundleIdentifier == "com.apple.MenuBarAgent" { return false }

        if let title {
            let nonHideableTitles: Set<String> = [
                "AudioVideoModule",
                "FaceTime",
                "MusicRecognition",
                "menu-bar-overflow-indicator",
                "menu-bar-overflow-indicator-expanded",
                "Show Hidden Menu Bar Items",
                "Hide Menu Bar Items",
            ]
            if nonHideableTitles.contains(title) { return false }
        }

        return true
    }

    /// 是否允许拖拽移动（时钟、Siri、控制中心固定在最右侧不可移动）。
    var isMovable: Bool {
        if let title {
            let immovableTitles: Set<String> = [
                "Clock",
                "Siri",
                "BentoBox",
                "BentoBox-0",
            ]
            if immovableTitles.contains(title) { return false }
        }
        return true
    }

    var displayName: String {
        MenuBarItemNaming.displayName(for: self)
    }

    init(window: WindowInfo, isOccluded: Bool = false) {
        self.window = window
        self.isOccluded = isOccluded
    }

    init?(windowID: CGWindowID) {
        if let window = WindowInfo(windowID: windowID) {
            // 过滤 macOS 26+ 下 layer == 0 的整屏离屏宿主窗口及 WindowServer 整条菜单栏背景
            if window.isWindowServerWindow { return nil }
            if window.layer != Int(kCGStatusWindowLevel) && window.frame.width > 480 {
                return nil
            }
            self.window = window
            self.isOccluded = false
            return
        }
        guard let frame = MenuBarBridging.getWindowFrame(for: windowID),
              frame.width > 1, frame.height > 1, frame.width <= 480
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
        self.isOccluded = false
    }

    static func synthetic(
        windowID: CGWindowID,
        frame: CGRect,
        title: String?,
        ownerPID: pid_t,
        isOnScreen: Bool = true,
        isOccluded: Bool = false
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
                isOnScreen: !isOccluded && isOnScreen
            ),
            isOccluded: isOccluded
        )
    }

    // MARK: - 批量枚举菜单栏项

    @MainActor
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

        var items = MenuBarBridging.getWindowList(option: option)
            .filter(boundsFilter)
            .compactMap { MenuBarItem(windowID: $0) }

        func displayScopedKey(for item: MenuBarItem) -> String {
            if item.isOccluded {
                return "occluded|\(item.identityKey)"
            }
            let disp = display ?? MenuBarGeometry.displayID(containing: item.frame) ?? 0
            return "\(disp)|\(item.identityKey)"
        }

        var seenIDs = Set(items.map(\.windowID))
        var seenKeys = Set(items.map(displayScopedKey))

        for extra in extrasMenuBarItems() {
            if onScreenOnly && extra.isOccluded {
                continue
            }
            if let display {
                if extra.isOccluded { continue }
                let displayBounds = CGDisplayBounds(display)
                guard displayBounds.intersects(extra.frame) else { continue }
            }
            if seenIDs.contains(extra.windowID) { continue }
            let scopedKey = displayScopedKey(for: extra)
            if seenKeys.contains(scopedKey) { continue }
            if !extra.isOccluded, items.contains(where: {
                !$0.isOccluded
                    && abs($0.frame.midX - extra.frame.midX) < 6
                    && abs($0.frame.minY - extra.frame.minY) < 6
            }) {
                continue
            }
            seenIDs.insert(extra.windowID)
            seenKeys.insert(scopedKey)
            items.append(extra)
        }

        return items.sorted { a, b in
            if a.isOccluded != b.isOccluded {
                return a.isOccluded && !b.isOccluded
            }
            return a.frame.minX < b.frame.minX
        }
    }

    // MARK: - AXExtrasMenuBar 枚举与缓存

    private static var extrasCacheDate = Date.distantPast
    private static var extrasCache: [MenuBarItem] = []

    static func invalidateExtrasCache() {
        extrasCacheDate = .distantPast
        extrasCache = []
    }

    @MainActor
    static func extrasMenuBarItems() -> [MenuBarItem] {
        guard PermissionManager.isGranted(.accessibility) else { return [] }
        if Date().timeIntervalSince(extrasCacheDate) < 1.0 {
            return extrasCache
        }

        var items: [MenuBarItem] = []
        let alwaysInclude: Set<String> = [
            "com.apple.controlcenter",
            "com.apple.systemuiserver",
        ]
        let systemOverflowIdentifiers: Set<String> = [
            "menu-bar-overflow-indicator",
            "menu-bar-overflow-indicator-expanded",
        ]
        let controlTitles: Set<String> = [
            ControlItem.Identifier.iceIcon.rawValue,
            ControlItem.Identifier.hidden.rawValue,
            ControlItem.Identifier.alwaysHidden.rawValue,
        ]
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let controller = MenuBarController.shared

        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard !app.isTerminated, app.isFinishedLaunching else { return false }
            if let bundleID = app.bundleIdentifier, alwaysInclude.contains(bundleID) {
                return true
            }
            return app.activationPolicy == .regular || app.activationPolicy == .accessory
        }

        var occludedCounter = 0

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

            var seenTitlesInApp = Set<String>()

            for (siblingIndex, child) in children.enumerated() {
                let axIdent = axString(child, "AXIdentifier")
                let axTitle = axString(child, kAXTitleAttribute)
                let axDesc = axString(child, kAXDescriptionAttribute)

                if let axIdent, systemOverflowIdentifiers.contains(axIdent) {
                    continue
                }

                // 1. 优先识别 Finder X 自身的分区控制项（SItem / HItem / AHItem）
                if app.processIdentifier == ownPID,
                   let controlName = [axIdent, axTitle, axDesc]
                       .compactMap({ $0 })
                       .first(where: { controlTitles.contains($0) }),
                   let cid = ControlItem.Identifier(rawValue: controlName)
                {
                    if let sec = controller.section(for: cid), !sec.controlItem.isAddedToMenuBar {
                        continue
                    }

                    if let frame = axFrame(of: child), frame.width > 1, frame.height > 1 {
                        let probePt = cid == .iceIcon
                            ? CGPoint(x: frame.midX, y: frame.midY)
                            : CGPoint(x: frame.minX + min(8, frame.width / 2), y: frame.midY)
                        let onScreen = NSScreen.screens.contains {
                            CGDisplayBounds($0.displayID).insetBy(dx: -4, dy: -8).contains(probePt)
                        }
                        items.append(
                            .synthetic(
                                windowID: cid.stableWindowID,
                                frame: frame,
                                title: controlName,
                                ownerPID: ownPID,
                                isOnScreen: onScreen,
                                isOccluded: cid == .iceIcon ? !onScreen : false
                            )
                        )
                    } else {
                        items.append(
                            .synthetic(
                                windowID: cid.stableWindowID,
                                frame: CGRect(
                                    x: -10_000,
                                    y: 0,
                                    width: ControlItem.Lengths.expanded,
                                    height: 24
                                ),
                                title: controlName,
                                ownerPID: ownPID,
                                isOnScreen: false,
                                isOccluded: true
                            )
                        )
                    }
                    continue
                }

                // 2. 普通菜单栏图标（不限制 AXRole，兼容 ControlCenter 的 AXCheckBox / AXButton 等状态项）
                let rawTitle = axTitle ?? axDesc ?? axIdent
                let uniqueTitle: String? = {
                    guard let rawTitle, !rawTitle.isEmpty else { return nil }
                    if seenTitlesInApp.insert(rawTitle).inserted {
                        return rawTitle
                    }
                    return "\(rawTitle)#\(siblingIndex)"
                }()

                if let frame = axFrame(of: child), frame.width > 1, frame.height > 1 {
                    guard frame.width <= 480 && frame.height <= 80 else { continue }

                    var realWinID: CGWindowID = 0
                    _ = AXUIElementGetWindow(child, &realWinID)
                    let validWinID: CGWindowID
                    if realWinID != 0,
                       let info = WindowInfo(windowID: realWinID),
                       info.layer == Int(kCGStatusWindowLevel),
                       info.frame.width <= 480
                    {
                        validWinID = realWinID
                    } else {
                        validWinID = stableSyntheticWindowID(
                            pid: app.processIdentifier,
                            key: uniqueTitle,
                            siblingIndex: siblingIndex
                        )
                    }

                    // 还要检查该项坐标是否落在任意真实屏幕内：若被推到所有屏幕之外则标记为遮挡隐藏态
                    let center = CGPoint(x: frame.midX, y: frame.midY)
                    let onAnyRealScreen = NSScreen.screens.contains {
                        CGDisplayBounds($0.displayID).insetBy(dx: -2, dy: -8).contains(center)
                    }

                    items.append(
                        .synthetic(
                            windowID: validWinID,
                            frame: frame,
                            title: uniqueTitle,
                            ownerPID: app.processIdentifier,
                            isOnScreen: onAnyRealScreen,
                            isOccluded: !onAnyRealScreen
                        )
                    )
                } else {
                    // 尺寸 <= 1 或无可见框：被分隔项挤入 `<<` 溢出折叠区的隐藏图标
                    let bundleID = app.bundleIdentifier ?? ""
                    // 仅跳过控制中心内部未启用在菜单栏的匿名 Item-N 槽位，保留全部第三方无标题纯图标应用
                    if alwaysInclude.contains(bundleID),
                       (rawTitle == nil || rawTitle?.range(of: "^Item-\\d+$", options: .regularExpression) != nil)
                    {
                        continue
                    }

                    let synthID = stableSyntheticWindowID(
                        pid: app.processIdentifier,
                        key: uniqueTitle,
                        siblingIndex: siblingIndex
                    )
                    let occludedItem = MenuBarItem.synthetic(
                        windowID: synthID,
                        frame: CGRect(
                            x: -4_000 + CGFloat(occludedCounter) * 32,
                            y: 0,
                            width: 28,
                            height: 24
                        ),
                        title: uniqueTitle,
                        ownerPID: app.processIdentifier,
                        isOnScreen: false,
                        isOccluded: true
                    )
                    occludedCounter += 1
                    items.append(occludedItem)
                }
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

    private static func axBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var ref: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &ref)
        guard error == .success else { return nil }
        return ref as? Bool
    }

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
        return (id == 0 || (id >= 0x4F524201 && id <= 0x4F524203)) ? 1 : id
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

// MARK: - 可读名称与后备图标

enum MenuBarItemNaming {
    private static let genericTitlePattern = "^Item-\\d+(#\\d+)?$"

    private static let controlCenterTitles: [String: String] = [
        "WiFi": "无线局域网",
        "Bluetooth": "蓝牙",
        "AirDrop": "隔空投送",
        "Spotlight": "聚焦",
        "WWAN": "蜂窝网络",
        "Battery": "电池",
        "NowPlaying": "正在播放",
        "BentoBox": "控制中心",
        "BentoBox-0": "控制中心",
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
        "StageManager": "台前调度",
        "com.apple.menuextra.TimeMachine": "时间机器",
        "TimeMachine": "时间机器",
    ]

    private static var extrasByMidX: [(midX: CGFloat, title: String)] = []

    static func refreshAccessibilityTitles() {
        extrasByMidX = extrasMenuBarTitles()
    }

    static func displayName(for item: MenuBarItem) -> String {
        let rawTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawTitle == ControlItem.Identifier.iceIcon.rawValue {
            return L("Finder X 主控图标", "Finder X Control Icon")
        }
        if rawTitle == "FinderXMainStatusItem" {
            return "Finder X"
        }

        let appName = item.owningApplication?.localizedName
            ?? item.ownerName
            ?? "未知"
        let cleanedRaw = rawTitle?.replacingOccurrences(of: "#\\d+$", with: "", options: .regularExpression)
        let title = usefulTitle(cleanedRaw) ?? (item.isOccluded ? nil : accessibilityTitle(near: item.frame))

        if let title {
            if isControlCenter(item) {
                return controlCenterTitles[title] ?? title
            }
            if title == appName { return appName }
            return "\(appName) — \(title)"
        }

        if isControlCenter(item) {
            return (item.isOccluded ? nil : accessibilityTitle(near: item.frame))
                ?? controlCenterTitles[cleanedRaw ?? ""]
                ?? appName
        }
        return appName
    }

    static func fallbackIcon(for item: MenuBarItem) -> NSImage? {
        let rawTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawTitle == ControlItem.Identifier.iceIcon.rawValue {
            let img = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "Finder X")
            img?.isTemplate = true
            return img
        }
        if rawTitle == "FinderXMainStatusItem" {
            let img = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Finder X")
            img?.isTemplate = true
            return img
        }

        let cleanedRaw = rawTitle?.replacingOccurrences(of: "#\\d+$", with: "", options: .regularExpression)
        let title = usefulTitle(cleanedRaw) ?? (item.isOccluded ? nil : accessibilityTitle(near: item.frame))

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
        if lower.contains("bluetooth") || lower.contains("蓝牙") { return "dot.radiowaves.left.and.right" }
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
        "BentoBox-0": "switch.2",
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
        "StageManager": "squares.leading.rectangle",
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
                    guard size.width > 0 else { continue }
                    result.append((midX: point.x + size.width / 2, title: name))
                }
            }
        }
        return result
    }
}

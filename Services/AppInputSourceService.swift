import AppKit
import Carbon
import Foundation

// MARK: - Models

enum InputSourceIndicatorPosition: String, CaseIterable, Codable, Sendable {
    case topCenter
    case topRight
    case bottomRight

    var title: String {
        switch self {
        case .topCenter: return L("屏幕顶部居中", "Top Center")
        case .topRight: return L("屏幕右上角", "Top Right")
        case .bottomRight: return L("屏幕右下角", "Bottom Right")
        }
    }
}

struct AppInputSourceRule: Codable, Hashable, Identifiable, Sendable {
    let bundleIdentifier: String
    let appName: String
    let appPath: String?
    var inputSourceID: String
    var inputSourceName: String

    var id: String { bundleIdentifier.lowercased() }
}

struct SystemInputSource: Identifiable, Hashable, Sendable {
    let id: String
    let localizedName: String
    let isASCII: Bool

    var shortBadge: String {
        let lower = id.lowercased()
        let nameLower = localizedName.lowercased()
        if lower.contains("pinyin") || lower.contains("shuangpin") || lower.contains("wubi") || lower.contains("scim") || nameLower.contains("拼音") || nameLower.contains("简体") {
            return "拼"
        }
        if lower.contains("tcim") || lower.contains("zhuyin") || lower.contains("cangjie") || nameLower.contains("注音") || nameLower.contains("繁體") {
            return "繁"
        }
        if lower.contains("kotoeri") || lower.contains("japanese") || nameLower.contains("日本語") || nameLower.contains("hiragana") {
            return "あ"
        }
        if lower.contains("korean") || lower.contains("hangul") || nameLower.contains("한국어") {
            return "한"
        }
        if lower.contains(".abc") || lower.contains(".us") || nameLower == "abc" || nameLower.contains("u.s.") || isASCII {
            return "EN"
        }
        return String(localizedName.prefix(2))
    }
}

// MARK: - Lightweight Floating HUD Pill

@MainActor
private final class InputSourceHUDController {
    private var panel: NSPanel?
    private let badgeLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let appLabel = NSTextField(labelWithString: "")
    private var hideWorkItem: DispatchWorkItem?

    func show(inputSource: SystemInputSource, appName: String?, position: InputSourceIndicatorPosition) {
        let panel = ensurePanel()
        badgeLabel.stringValue = inputSource.shortBadge
        nameLabel.stringValue = inputSource.localizedName
        if let appName, !appName.isEmpty {
            appLabel.stringValue = "· \(appName)"
            appLabel.isHidden = false
        } else {
            appLabel.isHidden = true
        }

        panel.contentView?.layoutSubtreeIfNeeded()
        let fitting = panel.contentView?.fittingSize ?? NSSize(width: 180, height: 36)
        let width = max(124, min(360, ceil(fitting.width)))
        let height: CGFloat = 36

        let screen = targetScreen()
        let visible = screen.visibleFrame
        let margin: CGFloat = 18
        let origin: NSPoint
        switch position {
        case .topCenter:
            origin = NSPoint(
                x: round(visible.midX - width / 2),
                y: round(visible.maxY - height - 12)
            )
        case .topRight:
            origin = NSPoint(
                x: round(visible.maxX - width - margin),
                y: round(visible.maxY - height - 14)
            )
        case .bottomRight:
            origin = NSPoint(
                x: round(visible.maxX - width - margin),
                y: round(visible.minY + margin)
            )
        }

        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)

        hideWorkItem?.cancel()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        FinderMotion.fadeWindow(panel, to: 1, duration: FinderMotion.Duration.fast, timing: FinderMotion.Timing.easeOut)

        let work = DispatchWorkItem { [weak self] in
            self?.fadeOut()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }

    func dismissImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel?.orderOut(nil)
    }

    private func fadeOut() {
        guard let panel else { return }
        FinderMotion.fadeWindow(panel, to: 0, duration: FinderMotion.Duration.exit, timing: FinderMotion.Timing.easeIn) { [weak panel] in
            DispatchQueue.main.async {
                if let panel, panel.alphaValue <= 0.02 {
                    panel.orderOut(nil)
                }
            }
        }
    }

    private func targetScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first!
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 180, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 36))
        root.wantsLayer = true
        panel.contentView = root

        let pill = FloatingGlassPillView(cornerRadius: 18)
        pill.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(pill)
        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            pill.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pill.topAnchor.constraint(equalTo: root.topAnchor),
            pill.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        let badgeContainer = NSView()
        badgeContainer.wantsLayer = true
        badgeContainer.layer?.cornerRadius = 10
        badgeContainer.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        badgeContainer.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.font = .systemFont(ofSize: 11.5, weight: .bold)
        badgeLabel.textColor = .controlAccentColor
        badgeLabel.alignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeLabel)
        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 7),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -7),
            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2)
        ])

        nameLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail

        appLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        appLabel.textColor = .secondaryLabelColor
        appLabel.lineBreakMode = .byTruncatingTail

        let row = NSStackView(views: [badgeContainer, nameLabel, appLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 7
        row.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 14)
        row.translatesAutoresizingMaskIntoConstraints = false

        pill.contentContainer.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: pill.contentContainer.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: pill.contentContainer.trailingAnchor),
            row.topAnchor.constraint(equalTo: pill.contentContainer.topAnchor),
            row.bottomAnchor.constraint(equalTo: pill.contentContainer.bottomAnchor)
        ])

        panel.keepActiveGlassAppearance()
        self.panel = panel
        return panel
    }
}

// MARK: - Minimal Per-App Input Source Switcher Service

@MainActor
final class AppInputSourceService {
    static let shared = AppInputSourceService()

    private var activationObserver: NSObjectProtocol?
    private let hud = InputSourceHUDController()

    private(set) var isRunning = false

    private init() {}

    // MARK: - Built-in Default Presets

    enum DefaultInputSourcePreference: Sendable {
        case ascii
        case chinese
    }

    struct BuiltInPresetApp: Sendable {
        let bundleIdentifier: String
        let fallbackName: String
        let preference: DefaultInputSourcePreference
    }

    nonisolated static let builtInPresetApps: [BuiltInPresetApp] = [
        // Dev & Terminal apps -> English / ASCII
        BuiltInPresetApp(bundleIdentifier: "com.apple.Terminal", fallbackName: "Terminal", preference: .ascii),
        BuiltInPresetApp(bundleIdentifier: "com.googlecode.iterm2", fallbackName: "iTerm2", preference: .ascii),
        BuiltInPresetApp(bundleIdentifier: "com.mitchellh.ghostty", fallbackName: "Ghostty", preference: .ascii),
        BuiltInPresetApp(bundleIdentifier: "dev.warp.Warp-Stable", fallbackName: "Warp", preference: .ascii),
        BuiltInPresetApp(bundleIdentifier: "com.microsoft.VSCode", fallbackName: "Visual Studio Code", preference: .ascii),
        BuiltInPresetApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", fallbackName: "Cursor", preference: .ascii),
        BuiltInPresetApp(bundleIdentifier: "com.apple.dt.Xcode", fallbackName: "Xcode", preference: .ascii),
        // Chat & Notes apps -> Chinese / Non-ASCII
        BuiltInPresetApp(bundleIdentifier: "com.tencent.xinWeChat", fallbackName: "WeChat", preference: .chinese),
        BuiltInPresetApp(bundleIdentifier: "com.tencent.qq", fallbackName: "QQ", preference: .chinese),
        BuiltInPresetApp(bundleIdentifier: "com.electron.lark", fallbackName: "Feishu", preference: .chinese),
        BuiltInPresetApp(bundleIdentifier: "com.bytedance.lark", fallbackName: "Lark", preference: .chinese),
        BuiltInPresetApp(bundleIdentifier: "com.alibaba.DingTalkMac", fallbackName: "DingTalk", preference: .chinese),
        BuiltInPresetApp(bundleIdentifier: "com.apple.MobileSMS", fallbackName: "Messages", preference: .chinese),
        BuiltInPresetApp(bundleIdentifier: "com.apple.Notes", fallbackName: "Notes", preference: .chinese)
    ]

    nonisolated static func buildDefaultRules(
        availableSources: [SystemInputSource],
        installedApps: [String: (name: String, path: String?)]
    ) -> [AppInputSourceRule] {
        let preferredASCII: SystemInputSource? =
            availableSources.first(where: { $0.id.caseInsensitiveCompare("com.apple.keylayout.ABC") == .orderedSame })
            ?? availableSources.first(where: { $0.id.caseInsensitiveCompare("com.apple.keylayout.US") == .orderedSame })
            ?? availableSources.first(where: { $0.isASCII })

        let preferredChinese: SystemInputSource? =
            availableSources.first(where: { src in
                guard !src.isASCII else { return false }
                if src.shortBadge == "拼" { return true }
                let lowerID = src.id.lowercased()
                let lowerName = src.localizedName.lowercased()
                return lowerID.contains("scim")
                    || lowerID.contains("pinyin")
                    || lowerID.contains("sogou")
                    || lowerID.contains("wetype")
                    || lowerID.contains("rime")
                    || lowerName.contains("拼音")
                    || lowerName.contains("搜狗")
                    || lowerName.contains("微信输入法")
            })
            ?? availableSources.first(where: { !$0.isASCII })

        var rules: [AppInputSourceRule] = []
        var seen = Set<String>()
        for preset in builtInPresetApps {
            let key = preset.bundleIdentifier.lowercased()
            guard let installed = installedApps[key], seen.insert(key).inserted else { continue }
            let targetSource: SystemInputSource?
            switch preset.preference {
            case .ascii:
                targetSource = preferredASCII
            case .chinese:
                targetSource = preferredChinese
            }
            guard let source = targetSource else { continue }
            let displayName = installed.name.isEmpty ? preset.fallbackName : installed.name
            rules.append(AppInputSourceRule(
                bundleIdentifier: preset.bundleIdentifier,
                appName: displayName,
                appPath: installed.path,
                inputSourceID: source.id,
                inputSourceName: source.localizedName
            ))
        }
        return rules
    }

    func builtInDefaultRules() -> [AppInputSourceRule] {
        var installed: [String: (name: String, path: String?)] = [:]
        for preset in Self.builtInPresetApps {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: preset.bundleIdentifier) else {
                continue
            }
            let bundle = Bundle(url: url)
            let name = (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                ?? (bundle?.localizedInfoDictionary?["CFBundleName"] as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? FileManager.default.displayName(atPath: url.path)
            installed[preset.bundleIdentifier.lowercased()] = (name: name, path: url.path)
        }
        return Self.buildDefaultRules(availableSources: availableInputSources(), installedApps: installed)
    }

    func seedDefaultRulesIfNeeded() {
        guard !AppSettings.shared.hasSeededDefaultInputSourceRules else { return }
        AppSettings.shared.hasSeededDefaultInputSourceRules = true
        guard AppSettings.shared.appInputSourceRules.isEmpty else { return }
        let defaults = builtInDefaultRules()
        if !defaults.isEmpty {
            AppSettings.shared.appInputSourceRules = defaults
            DebugLog.info("InputSource", "Seeded \(defaults.count) built-in default input source rules")
        }
    }

    func restoreDefaultRules() {
        AppSettings.shared.hasSeededDefaultInputSourceRules = true
        let defaults = builtInDefaultRules()
        AppSettings.shared.appInputSourceRules = defaults
    }

    func syncRunningState() {
        seedDefaultRulesIfNeeded()
        let enabled = AppSettings.shared.appInputSourceAutoSwitchEnabled
        guard enabled else {
            stop()
            return
        }
        startIfNeeded()
    }

    func stop() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        hud.dismissImmediately()
        isRunning = false
    }

    func previewIndicator() {
        let current = currentInputSource() ?? SystemInputSource(id: "com.apple.keylayout.ABC", localizedName: "ABC", isASCII: true)
        presentIndicator(inputSource: current, appName: "Finder X")
    }

    /// Lists all enabled, selectable keyboard input sources configured in macOS.
    func availableInputSources() -> [SystemInputSource] {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable: kCFBooleanTrue as Any,
            kTISPropertyInputSourceIsEnabled: kCFBooleanTrue as Any
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }

        var result: [SystemInputSource] = []
        var seen = Set<String>()
        for source in list {
            guard let info = makeInputSourceInfo(from: source), seen.insert(info.id).inserted else {
                continue
            }
            result.append(info)
        }
        return result.sorted { $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending }
    }

    func currentInputSource() -> SystemInputSource? {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return nil
        }
        return makeInputSourceInfo(from: current)
    }

    private func startIfNeeded() {
        guard activationObserver == nil else {
            isRunning = true
            return
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.handleApplicationActivated(app)
            }
        }
        isRunning = true
        DebugLog.info("InputSource", "Per-app input source switcher started")
    }

    private func handleApplicationActivated(_ app: NSRunningApplication?) {
        guard AppSettings.shared.appInputSourceAutoSwitchEnabled,
              let app,
              let bundleID = app.bundleIdentifier?.lowercased(),
              !bundleID.isEmpty else {
            return
        }

        guard let rule = AppSettings.shared.appInputSourceRules.first(where: { $0.id == bundleID }) else {
            return
        }

        let currentID = currentInputSource()?.id
        guard currentID != rule.inputSourceID else { return }

        guard let switched = selectInputSource(id: rule.inputSourceID) else { return }

        if AppSettings.shared.appInputSourceShowIndicator {
            presentIndicator(inputSource: switched, appName: app.localizedName ?? rule.appName)
        }
    }

    /// 优先收编至顶部灵动岛瞬态层展示，严禁与独立 InputSourceHUDController 浮窗同时弹出重叠。
    private func presentIndicator(inputSource: SystemInputSource, appName: String?) {
        let settings = AppSettings.shared
        if settings.dynamicIslandHUDEnabled && settings.islandInputSourceHUDEnabled {
            hud.dismissImmediately()
            DynamicIslandHUD.shared.showInputSource(
                badge: inputSource.shortBadge,
                name: inputSource.localizedName,
                appName: appName
            )
            return
        }
        hud.show(
            inputSource: inputSource,
            appName: appName,
            position: settings.appInputSourceIndicatorPosition
        )
    }

    @discardableResult
    private func selectInputSource(id targetID: String) -> SystemInputSource? {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceID: targetID as CFString,
            kTISPropertyInputSourceIsSelectCapable: kCFBooleanTrue as Any
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource],
              let target = list.first else {
            return nil
        }
        let status = TISSelectInputSource(target)
        guard status == noErr else { return nil }
        return makeInputSourceInfo(from: target)
    }

    private func makeInputSourceInfo(from source: TISInputSource) -> SystemInputSource? {
        guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        guard !id.isEmpty else { return nil }

        let name: String = {
            if let namePtr = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) {
                return Unmanaged<CFString>.fromOpaque(namePtr).takeUnretainedValue() as String
            }
            return id
        }()

        let isASCII: Bool = {
            if let asciiPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) {
                return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(asciiPtr).takeUnretainedValue())
            }
            return false
        }()

        return SystemInputSource(id: id, localizedName: name, isASCII: isASCII)
    }
}

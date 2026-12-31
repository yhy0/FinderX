import AppKit
import Foundation
import ImageIO
import QuartzCore
import QuickLookUI
import UniformTypeIdentifiers

struct SearchScopeOption {
    let title: String
    let subtitle: String
    let scopeURL: URL? // nil = global Spotlight search
}

// MARK: - Palette Mode & Result Model

private enum CommandPaletteMode: Int, CaseIterable {
    case all = 0
    case apps
    case files
    case processAndPorts
    case windows

    var title: String {
        switch self {
        case .all: return L("聚焦搜索", "Spotlight Search")
        case .apps: return L("应用程序", "Applications")
        case .files: return L("文件", "Files")
        case .processAndPorts: return L("进程与端口", "Ports & Processes")
        case .windows: return L("窗口管理", "Window Management")
        }
    }

    var shortTitle: String {
        switch self {
        case .all: return L("全部", "All")
        case .apps: return L("应用", "Apps")
        case .files: return L("文件", "Files")
        case .processAndPorts: return L("端口与进程", "Ports & Kill")
        case .windows: return L("窗口", "Windows")
        }
    }

    var symbol: String {
        switch self {
        case .all: return "magnifyingglass"
        case .apps: return "square.grid.2x2"
        case .files: return "folder"
        case .processAndPorts: return "network"
        case .windows: return "macwindow.on.rectangle"
        }
    }

    var placeholder: String {
        switch self {
        case .all:
            return L("聚焦搜索 · 文件、应用、目录路径、网址、算式…", "Spotlight Search · files, apps, paths, URLs, math…")
        case .apps:
            return L("搜索应用程序…", "Search applications…")
        case .files:
            return L("搜索文件名或内容…", "Search file names or contents…")
        case .processAndPorts:
            return L("筛选端口号、进程名或 PID（回车结束进程）…", "Filter port, process name, or PID (Enter to kill)…")
        case .windows:
            return L("筛选窗口分屏操作（左半屏、四分屏、并排…）…", "Filter window snapping actions…")
        }
    }
}

private enum CommandResultItem: Equatable {
    case directDirectory(SpotlightDirectDirectory)
    case directURL(SpotlightDirectURL)
    case calculator(InlineCalculator.CalcResult)
    case app(InstalledAppEntry)
    case port(ListeningPortEntry)
    case process(QuickProcessEntry)
    case windowAction(WindowSnapAction)
    case webSearch(SpotlightWebQuickSearch)
    case clipboard(ClipboardItem)
    case maintenance(SpotlightMaintenanceEntry)
    case file(FileItem)

    /// 是否为置顶直达动作（本地目录或网址链接），用于防止异步搜索结果回写抢占默认第 1 条选中态。
    var isDirectAction: Bool {
        switch self {
        case .directDirectory, .directURL: return true
        default: return false
        }
    }

    var stableID: String {
        switch self {
        case .directDirectory(let dir): return "directDir:\(dir.url.standardizedFileURL.path)"
        case .directURL(let target): return "directURL:\(target.url.absoluteString)"
        case .calculator(let calc): return "calc:\(calc.expression):\(calc.copyValue)"
        case .app(let app): return "app:\(app.url.standardizedFileURL.path)"
        case .port(let port):
            let identity = port.startIdentity.map { "\($0.seconds):\($0.microseconds):\($0.uid)" } ?? "unknown"
            return "port:\(port.id):\(identity)"
        case .process(let proc):
            let identity = proc.startIdentity.map { "\($0.seconds):\($0.microseconds):\($0.uid)" } ?? "unknown"
            return "process:\(proc.pid):\(identity)"
        case .windowAction(let action): return "window:\(action.rawValue)"
        case .webSearch(let target): return "web:\(target.url.absoluteString)"
        case .clipboard(let item): return "clipboard:\(item.eventID)"
        case .maintenance(let entry): return entry.id
        case .file(let item): return "file:\(item.url.standardizedFileURL.path)"
        }
    }

    var rowHeight: CGFloat {
        if case .calculator = self { return 62 }
        return 50
    }

    var fileItem: FileItem? {
        if case .file(let item) = self { return item }
        return nil
    }

    var categoryTitle: String {
        switch self {
        case .directDirectory: return L("直达目录", "Go to Folder")
        case .directURL: return L("直达网页", "Open URL")
        case .calculator: return L("计算与换算", "Calculator & Converter")
        case .port, .process: return L("进程与监听端口", "Processes & Listening Ports")
        case .windowAction: return L("窗口管理", "Window Management")
        case .app: return L("应用程序", "Applications")
        case .webSearch: return L("快捷网页搜索", "Web Search")
        case .clipboard: return L("剪贴板历史", "Clipboard History")
        case .maintenance: return L("空间与清理", "Space & Cleanup")
        case .file: return L("文件", "Files")
        }
    }
}

// MARK: - Concentric Geometry & Alignment Spine

private enum SpotlightGeometry {
    static let expandedPanel = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.primaryPanel,
        inset: LiquidGlassTokens.Spacing.control,
        contentInset: 10
    )
    static var outerRadius: CGFloat { expandedPanel.outerRadius }
    static var rowInset: CGFloat { expandedPanel.inset }
    static var innerRadius: CGFloat { expandedPanel.innerRadius }
    static var contentSpine: CGFloat { expandedPanel.contentSpine }
}

// MARK: - Circular Liquid Glass Action Bubble (Collapsed Bar Trailing Buttons)

private final class SpotlightActionBubbleView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    private let glass = GlassSurfaceView(role: .floatingPanel, cornerRadius: 26, enablesRimGlint: true, allowsNonKeyGlint: true)
    private let iconView = NSImageView()
    private let onClick: () -> Void
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false

    init(symbol: String, tooltip: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: NSRect(x: 0, y: 0, width: 52, height: 52))
        self.toolTip = tooltip
        wantsLayer = true

        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        let cfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = .labelColor
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 52),
            heightAnchor.constraint(equalToConstant: 52),

            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),

            iconView.centerXAnchor.constraint(equalTo: glass.contentContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: glass.contentContainer.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func applySettings() {
        glass.applyCurrentSettings()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        FinderMotion.animateHoverLift(self, hovering: true, offsetY: 2.0)
        iconView.contentTintColor = .controlAccentColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        FinderMotion.animateHoverLift(self, hovering: false, offsetY: 0)
        iconView.contentTintColor = .labelColor
    }

    override func mouseDown(with event: NSEvent) {
        FinderMotion.animatePressDown(self, scale: 0.92)
    }

    override func mouseUp(with event: NSEvent) {
        FinderMotion.animatePressUp(self)
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick()
        }
    }
}

// MARK: - Capsule Filter Pill Button

private final class SpotlightFilterPillButton: NSButton {
    var isPillSelected: Bool = false {
        didSet { updateAppearance() }
    }

    init(title: String, tag: Int, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.title = title
        self.tag = tag
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        font = .systemFont(ofSize: 12, weight: .medium)
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        contentTintColor = .labelColor
        setContentHuggingPriority(.required, for: .horizontal)
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 20, height: 24)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            if isPillSelected {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.85 : 0.90).cgColor
                layer?.borderWidth = 0
                attributedTitle = NSAttributedString(
                    string: title,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                        .foregroundColor: NSColor.white
                    ]
                )
            } else {
                layer?.backgroundColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.08)
                    : NSColor.black.withAlphaComponent(0.055)).cgColor
                layer?.borderWidth = 0.5
                layer?.borderColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.10)
                    : NSColor.black.withAlphaComponent(0.08)).cgColor
                attributedTitle = NSAttributedString(
                    string: title,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                        .foregroundColor: NSColor.labelColor.withAlphaComponent(0.88)
                    ]
                )
            }
        }
    }
}

// MARK: - Bounded icon hydration for virtualized Spotlight views

/// NSWorkspace icon lookup and AppKit rasterization must stay on the main
/// actor, but never run synchronously while rebinding a viewport. Keep at
/// most one pending request per image view; detached/recycled views cannot
/// deliver a previous item's icon. A cache hit is still immediate.
@MainActor
private final class SpotlightIconHydrator {
    static let shared = SpotlightIconHydrator()
    private struct Request {
        weak var view: NSImageView?
        let key: String
        let path: String
        let size: CGFloat
    }
    private var requests: [ObjectIdentifier: Request] = [:]
    private var order: [ObjectIdentifier] = []
    private var scheduled = false

    func cancel(_ view: NSImageView) {
        let id = ObjectIdentifier(view)
        requests.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    func show(path: String, key: String? = nil, size: CGFloat, folder: Bool = false, in view: NSImageView) {
        cancel(view)
        let cacheKey = key ?? path
        if let hit = FileIconCache.shared.cachedIcon(forKey: cacheKey, pointSize: size) {
            view.image = hit
            return
        }
        view.image = NSImage(systemSymbolName: folder ? "folder.fill" : "doc", accessibilityDescription: nil)
        let id = ObjectIdentifier(view)
        requests[id] = Request(view: view, key: cacheKey, path: path, size: size)
        order.append(id)
        schedule()
    }

    private func schedule() {
        guard !scheduled, !order.isEmpty else { return }
        scheduled = true
        // A single cold icon per slice, not an unbounded sequence of main
        // queue callbacks. The latest viewport wins during continuous scroll.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(8)) { [weak self] in
            self?.hydrateNext()
        }
    }

    private func hydrateNext() {
        scheduled = false
        while let id = order.popLast() {
            guard let request = requests.removeValue(forKey: id), let view = request.view,
                  view.window?.isVisible == true else { continue }
            let icon = FileIconCache.shared.icon(forKey: request.key, pointSize: request.size) {
                NSWorkspace.shared.icon(forFile: request.path)
            }
            view.image = icon
            break
        }
        schedule()
    }
}

// MARK: - Rich Glass List Row View (Zero NSTableView)

private final class SpotlightResultRowView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    private(set) var index: Int
    private var representedItem: CommandResultItem
    private let bgLayer = CALayer()
    private let iconContainer = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badgeContainer = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let trailingLabel = NSTextField(labelWithString: "")

    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    var isSelected: Bool = false {
        didSet {
            if oldValue != isSelected { updateSelectionVisual() }
        }
    }
    var accentTint: NSColor?
    var onSelect: ((Int) -> Void)?
    var onActivate: ((Int, Bool) -> Void)?
    var onContextMenu: ((Int, NSEvent, NSView) -> Void)?

    init(index: Int, item: CommandResultItem) {
        self.index = index
        self.representedItem = item
        let isHero = {
            if case .calculator = item { return true }
            return false
        }()
        super.init(frame: NSRect(x: 0, y: 0, width: 640, height: isHero ? 62 : 50))
        wantsLayer = true
        setupSubviews(isHero: isHero)
        configure(with: item)
    }

    required init?(coder: NSCoder) { nil }

    private func setupSubviews(isHero: Bool) {
        bgLayer.cornerRadius = SpotlightGeometry.innerRadius
        bgLayer.cornerCurve = .continuous
        layer?.addSublayer(bgLayer)

        iconContainer.wantsLayer = true
        iconContainer.layer?.cornerRadius = 8
        iconContainer.layer?.cornerCurve = .continuous
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconContainer)

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(iconView)

        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        subtitleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)

        badgeContainer.wantsLayer = true
        badgeContainer.layer?.cornerRadius = 6
        badgeContainer.layer?.cornerCurve = .continuous
        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badgeContainer)

        badgeLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        badgeLabel.textColor = .secondaryLabelColor
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeLabel)

        trailingLabel.font = .systemFont(ofSize: 11, weight: .medium)
        trailingLabel.textColor = LiquidGlassTokens.readableSecondaryText
        trailingLabel.alignment = .right
        trailingLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingLabel)

        let iconSize: CGFloat = isHero ? 36 : 32
        NSLayoutConstraint.activate([
            iconContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SpotlightGeometry.contentSpine),
            iconContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: iconSize),
            iconContainer.heightAnchor.constraint(equalToConstant: iconSize),

            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconSize),
            iconView.heightAnchor.constraint(equalToConstant: iconSize),

            titleLabel.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: 12),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: isHero ? 10 : 7),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeContainer.leadingAnchor, constant: -10),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeContainer.leadingAnchor, constant: -10),

            trailingLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SpotlightGeometry.contentSpine),
            trailingLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            badgeContainer.trailingAnchor.constraint(equalTo: trailingLabel.leadingAnchor, constant: -8),
            badgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            badgeContainer.heightAnchor.constraint(equalToConstant: 22),

            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 7),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -7),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor)
        ])

        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        trailingLabel.setContentHuggingPriority(.required, for: .horizontal)
    }

    func update(index: Int, item: CommandResultItem) {
        self.index = index
        guard representedItem != item else { return }
        if isHovered, representedItem.stableID != item.stableID { isHovered = false }
        representedItem = item
        configure(with: item)
    }

    // Calculator rows use a different set of sizes and constraints.
    var rowHeight: CGFloat { representedItem.rowHeight }

    #if DEBUG
    var representedFileURL: URL? { representedItem.fileItem?.url }
    #endif

    private func configure(with item: CommandResultItem) {
        SpotlightIconHydrator.shared.cancel(iconView)
        accentTint = nil
        subtitleLabel.toolTip = nil
        iconView.contentTintColor = nil
        iconContainer.layer?.backgroundColor = nil
        badgeContainer.isHidden = false
        trailingLabel.stringValue = ""

        switch item {
        case .calculator(let calc):
            accentTint = .controlAccentColor
            let cfg = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            iconView.image = NSImage(systemSymbolName: calc.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .white
            iconContainer.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
            titleLabel.font = .monospacedSystemFont(ofSize: 18, weight: .semibold)
            titleLabel.stringValue = "= \(calc.answer)"
            subtitleLabel.stringValue = calc.detail
            badgeLabel.stringValue = L("计算器", "Calc")
            trailingLabel.stringValue = L("↩ 复制", "↩ Copy")

        case .app(let app):
            SpotlightIconHydrator.shared.show(path: app.url.path, size: 32, in: iconView)
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = app.displayName
            let dir = app.url.deletingLastPathComponent().path
            subtitleLabel.stringValue = app.rawName != app.displayName ? "\(app.rawName) · \(dir)" : dir
            badgeLabel.stringValue = L("应用程序", "App")
            trailingLabel.stringValue = L("↩ 启动", "↩ Open")

        case .port(let port):
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            iconView.image = NSImage(systemSymbolName: "network", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .systemTeal
            iconContainer.layer?.backgroundColor = NSColor.systemTeal.withAlphaComponent(0.15).cgColor
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = ":\(port.port)  \(port.processName)"
            subtitleLabel.stringValue = "\(port.endpointDisplay) · \(port.userName)"
            badgeLabel.stringValue = "PID \(port.pid)"
            trailingLabel.stringValue = L("↩ 结束", "↩ Kill")

        case .process(let proc):
            if let bundleURL = proc.bundleURL {
                SpotlightIconHydrator.shared.show(path: bundleURL.path, size: 32, in: iconView)
            } else {
                let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
                iconView.image = NSImage(systemSymbolName: "cpu", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                iconView.contentTintColor = .systemOrange
                iconContainer.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.15).cgColor
            }
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = proc.name
            subtitleLabel.stringValue = String(format: "PID %d · CPU %.1f%%", proc.pid, proc.cpuPercent)
            badgeLabel.stringValue = FileItem.formattedSize(Int64(proc.memoryBytes))
            trailingLabel.stringValue = L("↩ 结束", "↩ Kill")

        case .windowAction(let action):
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            iconView.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .systemIndigo
            iconContainer.layer?.backgroundColor = NSColor.systemIndigo.withAlphaComponent(0.15).cgColor
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = action.title
            subtitleLabel.stringValue = action.subtitle
            badgeLabel.stringValue = AppSettings.shared.windowManagementShortcut(for: action).displayString
            trailingLabel.stringValue = L("↩ 执行", "↩ Snap")

        case .directDirectory(let dir):
            if dir.url.path == "/" || dir.url.deletingLastPathComponent().path == "/Volumes" {
                SpotlightIconHydrator.shared.show(path: dir.url.path, size: 32, folder: true, in: iconView)
            } else {
                SpotlightIconHydrator.shared.show(path: dir.url.path, key: "__folder__", size: 32, folder: true, in: iconView)
            }
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = L("打开目录：\(dir.displayName)", "Open Folder: \(dir.displayName)")
            subtitleLabel.stringValue = dir.displayPath
            subtitleLabel.toolTip = dir.url.path
            badgeLabel.stringValue = L("直达目录", "Folder")
            trailingLabel.stringValue = L("↩ 进入", "↩ Open")

        case .directURL(let target):
            let cfg = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
            iconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .controlAccentColor
            iconContainer.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.13).cgColor
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = L("打开链接：\(target.hostDisplay)", "Open URL: \(target.hostDisplay)")
            subtitleLabel.stringValue = target.displayURL
            subtitleLabel.toolTip = target.url.absoluteString
            badgeLabel.stringValue = L("网页链接", "URL")
            trailingLabel.stringValue = L("↩ 打开", "↩ Open")

        case .webSearch(let target):
            let cfg=NSImage.SymbolConfiguration(pointSize:18,weight:.medium)
            iconView.image=NSImage(systemSymbolName:target.provider.symbol,accessibilityDescription:nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .controlAccentColor
            iconContainer.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.13).cgColor
            titleLabel.font = .systemFont(ofSize:13.5,weight:.medium)
            titleLabel.stringValue = L("在 \(target.provider.name) 中搜索", "Search \(target.provider.name)")
            subtitleLabel.stringValue=target.query
            subtitleLabel.toolTip=target.query
            badgeLabel.stringValue=target.provider.name
            trailingLabel.stringValue=L("↩ 打开","↩ Open")

        case .clipboard(let item):
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            iconView.image = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = item.kind.accentColor
            iconContainer.layer?.backgroundColor = item.kind.accentColor.withAlphaComponent(0.15).cgColor
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = SpotlightClipboardPresentation.title(for: item)
            subtitleLabel.stringValue = SpotlightClipboardPresentation.subtitle(for: item)
            subtitleLabel.toolTip = item.previewText
            badgeLabel.stringValue = item.kind.title
            trailingLabel.stringValue = AppSettings.shared.clipboardDirectPaste ? L("↩ 粘贴", "↩ Paste") : L("↩ 复制", "↩ Copy")

        case .maintenance(let entry):
            if let appPath = entry.appPath {
                SpotlightIconHydrator.shared.show(path: appPath, size: 32, in: iconView)
            } else {
                let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
                iconView.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                iconView.contentTintColor = .systemTeal
                iconContainer.layer?.backgroundColor = NSColor.systemTeal.withAlphaComponent(0.15).cgColor
            }
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = entry.title
            subtitleLabel.stringValue = entry.subtitle
            subtitleLabel.toolTip = entry.subtitle
            badgeLabel.stringValue = {
                switch entry.target {
                case .junkCleanup, .junkCategory: return L("垃圾清理", "Junk Cleanup")
                case .appUninstaller, .uninstallApp: return L("应用卸载", "Uninstaller")
                }
            }()
            trailingLabel.stringValue = L("↩ 打开", "↩ Open")

        case .file(let file):
            accentTint = FinderTagStore.primaryColor(for: file.tagNames)
            if file.isNavigableFolder, let primaryTagColor = accentTint {
                iconView.image = FinderTagStore.tintedFolderIcon(color: primaryTagColor, size: 32)
            } else {
                if file.isPackage || file.url.path == "/" || file.url.deletingLastPathComponent().path == "/Volumes" {
                    SpotlightIconHydrator.shared.show(path: file.url.path, size: 32, folder: file.isNavigableFolder, in: iconView)
                } else {
                    let ext = file.url.pathExtension.lowercased()
                    let key = file.isNavigableFolder ? "__folder__" : (ext.isEmpty ? "__file_no_ext__" : "ext:\(ext)")
                    SpotlightIconHydrator.shared.show(path: file.url.path, key: key, size: 32,
                                                      folder: file.isNavigableFolder, in: iconView)
                }
            }
            titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.stringValue = file.name

            let homePath = FileManager.default.homeDirectoryForCurrentUser.path
            let parentName = file.url.deletingLastPathComponent().lastPathComponent
            let dirPath = file.url.deletingLastPathComponent().path
            let shortDir = dirPath.hasPrefix(homePath) ? "~" + dirPath.dropFirst(homePath.count) : dirPath
            var meta: [String] = []
            if !file.isNavigableFolder {
                meta.append(FileItem.formattedSize(file.fileSize))
            }
            meta.append(FileItem.formattedDate(file.modificationDate))
            meta.append("📁 \(parentName.isEmpty ? shortDir : parentName)")
            subtitleLabel.stringValue = meta.joined(separator: " · ")
            subtitleLabel.toolTip = file.url.path

            badgeContainer.isHidden = true
            trailingLabel.stringValue = ""
        }

        updateSelectionVisual()
    }

    override func layout() {
        super.layout()
        let frame = bounds.insetBy(dx: SpotlightGeometry.rowInset, dy: 2)
        if bgLayer.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bgLayer.frame = frame
            CATransaction.commit()
        }
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil { SpotlightIconHydrator.shared.cancel(iconView) }
        super.viewWillMove(toSuperview: newSuperview)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSelectionVisual()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreaRef == nil else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateSelectionVisual()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateSelectionVisual()
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(index)
        if event.clickCount >= 2 {
            onActivate?(index, event.modifierFlags.contains(.option))
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onSelect?(index)
        onContextMenu?(index, event, self)
    }

    private func updateSelectionVisual() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if isSelected {
                bgLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.34 : 0.20).cgColor
                bgLayer.borderWidth = 0.75
                bgLayer.borderColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.55 : 0.40).cgColor
            } else if isHovered {
                bgLayer.backgroundColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.09)
                    : NSColor.black.withAlphaComponent(0.055)).cgColor
                bgLayer.borderWidth = 0
                bgLayer.borderColor = nil
            } else if let accentTint {
                bgLayer.backgroundColor = accentTint.withAlphaComponent(isDark ? 0.11 : 0.08).cgColor
                bgLayer.borderWidth = 0
                bgLayer.borderColor = nil
            } else {
                bgLayer.backgroundColor = NSColor.clear.cgColor
                bgLayer.borderWidth = 0
                bgLayer.borderColor = nil
            }
            badgeContainer.layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.09)
                : NSColor.black.withAlphaComponent(0.06)).cgColor
            CATransaction.commit()
        }
    }
}

// MARK: - App Icon Grid Tile View (Native macOS 26 Spotlight Apps Grid)

private final class SpotlightAppTileView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    private(set) var index: Int
    private var representedApp: InstalledAppEntry
    private let bgLayer = CALayer()
    private let flowBorderView = BorderFlowLightView(cornerRadius: SpotlightGeometry.innerRadius, restingLineWidth: 1.25)
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    var isSelected: Bool = false {
        didSet {
            if oldValue != isSelected {
                updateVisual()
                flowBorderView.setActive(isSelected, animated: window != nil)
            }
        }
    }
    var onSelect: ((Int) -> Void)?
    var onActivate: ((Int) -> Void)?
    var onContextMenu: ((Int, NSEvent, NSView) -> Void)?

    init(index: Int, app: InstalledAppEntry) {
        self.index = index
        self.representedApp = app
        super.init(frame: NSRect(x: 0, y: 0, width: 102, height: 96))
        wantsLayer = true
        toolTip = "\(app.displayName)\n\(app.url.path)"
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)

        bgLayer.cornerRadius = SpotlightGeometry.innerRadius
        bgLayer.cornerCurve = .continuous
        layer?.addSublayer(bgLayer)

        SpotlightIconHydrator.shared.show(path: app.url.path, size: 52, in: iconView)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        nameLabel.stringValue = app.displayName
        nameLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 2
        nameLabel.usesSingleLineMode = false
        nameLabel.cell?.wraps = true
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.preferredMaxLayoutWidth = 94
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        flowBorderView.translatesAutoresizingMaskIntoConstraints = false
        flowBorderView.setAccessibilityElement(false)
        addSubview(flowBorderView)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 52),
            iconView.heightAnchor.constraint(equalToConstant: 52),

            nameLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            nameLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),

            flowBorderView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            flowBorderView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            flowBorderView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            flowBorderView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        ])

        updateVisual()
    }

    required init?(coder: NSCoder) { nil }

    #if DEBUG
    func matchesIconForTesting(_ image: NSImage) -> Bool { iconView.image === image }
    #endif

    func update(index: Int, app: InstalledAppEntry) {
        self.index = index
        guard representedApp != app else { return }
        let wasHovered = isHovered
        isHovered = false
        representedApp = app
        toolTip = "\(app.displayName)\n\(app.url.path)"
        SpotlightIconHydrator.shared.show(path: app.url.path, size: 52, in: iconView)
        nameLabel.stringValue = app.displayName
        if wasHovered { updateVisual() }
    }

    override func layout() {
        super.layout()
        let availableLabelWidth = max(40, bounds.width - 8)
        if abs(nameLabel.preferredMaxLayoutWidth - availableLabelWidth) > 0.5 {
            nameLabel.preferredMaxLayoutWidth = availableLabelWidth
        }
        let frame = bounds.insetBy(dx: 2, dy: 2)
        if bgLayer.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bgLayer.frame = frame
            CATransaction.commit()
        }
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil { SpotlightIconHydrator.shared.cancel(iconView) }
        super.viewWillMove(toSuperview: newSuperview)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisual()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreaRef == nil else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateVisual()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateVisual()
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(index)
        FinderMotion.animatePressDown(self, scale: 0.94)
    }

    override func mouseUp(with event: NSEvent) {
        FinderMotion.animatePressUp(self)
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onActivate?(index)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onSelect?(index)
        onContextMenu?(index, event, self)
    }

    private func updateVisual() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if isSelected {
                bgLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.34 : 0.22).cgColor
                bgLayer.borderWidth = 0
                bgLayer.borderColor = nil
            } else if isHovered {
                bgLayer.backgroundColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.10)
                    : NSColor.black.withAlphaComponent(0.06)).cgColor
                bgLayer.borderWidth = 0
                bgLayer.borderColor = nil
            } else {
                bgLayer.backgroundColor = NSColor.clear.cgColor
                bgLayer.borderWidth = 0
                bgLayer.borderColor = nil
            }
            CATransaction.commit()
        }
    }
}

// MARK: - Section Header View (For .all Grouped Results)

private final class SpotlightSectionHeaderView: NSView {
    init(title: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 640, height: 26))
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SpotlightGeometry.contentSpine),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])
    }

    required init?(coder: NSCoder) { nil }
}

// MARK: - Right-Side Liquid Glass Live Preview Pane

@MainActor
private final class SpotlightPreviewPaneView: NSView {
    static let expandedWidth: CGFloat = 236
    var onOpenPrimary: (() -> Void)?
    var onReveal: (() -> Void)?
    var onCopyPath: (() -> Void)?

    private let thumbCard = NSView()
    private let thumbImageView = NSImageView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let kindBadge = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(wrappingLabelWithString: "")
    private let pathLabel = NSTextField(wrappingLabelWithString: "")
    private let openBtn = SpacePillButton(title: L("打开", "Open"), symbol: "arrow.up.right.square", tone: .accent)
    private let revealBtn = SpacePillButton(title: L("定位", "Reveal"), symbol: "folder", tone: .subtle)
    private let copyBtn = SpacePillButton(title: L("路径", "Path"), symbol: "doc.on.doc", tone: .subtle)
    private let actionsRow = NSStackView()
    private var currentPathToken: String?
    private var thumbnailTask: Task<Void, Never>?

    // Clipboard content preview (mirrors the clipboard drawer's card body).
    private let clipboardScroll = NSScrollView()
    private let clipboardTextView = NSTextView()
    private let clipboardSwatch = NSView()
    private let clipboardSwatchLabel = NSTextField(labelWithString: "")
    private var clipboardThumbnailRequest: ClipboardThumbnailRequest?
    private var clipboardPreviewToken: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    private func setupUI() {
        thumbCard.wantsLayer = true
        thumbCard.layer?.cornerRadius = SpotlightGeometry.innerRadius
        thumbCard.layer?.cornerCurve = .continuous
        thumbCard.layer?.masksToBounds = true
        thumbCard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumbCard)

        thumbImageView.imageScaling = .scaleProportionallyUpOrDown
        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbCard.addSubview(thumbImageView)

        clipboardTextView.isEditable = false
        clipboardTextView.isSelectable = true
        clipboardTextView.drawsBackground = false
        clipboardTextView.textContainerInset = NSSize(width: 8, height: 8)
        clipboardTextView.isVerticallyResizable = true
        clipboardTextView.isHorizontallyResizable = false
        clipboardTextView.autoresizingMask = [.width]
        clipboardTextView.minSize = NSSize(width: 0, height: 0)
        clipboardTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        clipboardTextView.textContainer?.widthTracksTextView = true
        clipboardTextView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        clipboardScroll.documentView = clipboardTextView
        clipboardScroll.drawsBackground = false
        clipboardScroll.hasVerticalScroller = true
        clipboardScroll.autohidesScrollers = true
        clipboardScroll.scrollerStyle = .overlay
        clipboardScroll.borderType = .noBorder
        clipboardScroll.translatesAutoresizingMaskIntoConstraints = false
        clipboardScroll.isHidden = true
        thumbCard.addSubview(clipboardScroll)

        clipboardSwatch.wantsLayer = true
        clipboardSwatch.layer?.cornerRadius = 10
        clipboardSwatch.layer?.cornerCurve = .continuous
        clipboardSwatch.layer?.borderWidth = 0.75
        clipboardSwatch.translatesAutoresizingMaskIntoConstraints = false
        clipboardSwatch.isHidden = true
        thumbCard.addSubview(clipboardSwatch)

        clipboardSwatchLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .medium)
        clipboardSwatchLabel.textColor = .labelColor
        clipboardSwatchLabel.alignment = .center
        clipboardSwatchLabel.lineBreakMode = .byTruncatingMiddle
        clipboardSwatchLabel.translatesAutoresizingMaskIntoConstraints = false
        clipboardSwatchLabel.isHidden = true
        thumbCard.addSubview(clipboardSwatchLabel)

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        kindBadge.font = .systemFont(ofSize: 10.5, weight: .semibold)
        kindBadge.textColor = .secondaryLabelColor
        kindBadge.alignment = .center
        kindBadge.wantsLayer = true
        kindBadge.layer?.cornerRadius = 5
        kindBadge.layer?.cornerCurve = .continuous
        kindBadge.translatesAutoresizingMaskIntoConstraints = false

        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.alignment = .center
        metaLabel.maximumNumberOfLines = 3
        metaLabel.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        pathLabel.textColor = LiquidGlassTokens.readableSecondaryText
        pathLabel.alignment = .center
        pathLabel.maximumNumberOfLines = 3
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        openBtn.target = self
        openBtn.action = #selector(openClicked)
        revealBtn.target = self
        revealBtn.action = #selector(revealClicked)
        copyBtn.target = self
        copyBtn.action = #selector(copyClicked)

        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 6
        actionsRow.detachesHiddenViews = true
        actionsRow.translatesAutoresizingMaskIntoConstraints = false
        for b in [openBtn, revealBtn, copyBtn] {
            actionsRow.addArrangedSubview(b)
        }

        let stack = NSStackView(views: [thumbCard, titleLabel, kindBadge, metaLabel, pathLabel, NSView(), actionsRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            // The hidden pane collapses to zero width, but its contents keep
            // their final layout instead of demanding a negative stack width.
            stack.widthAnchor.constraint(equalToConstant: Self.expandedWidth - 24),

            thumbCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            thumbCard.heightAnchor.constraint(equalToConstant: 144),

            thumbImageView.centerXAnchor.constraint(equalTo: thumbCard.centerXAnchor),
            thumbImageView.centerYAnchor.constraint(equalTo: thumbCard.centerYAnchor),
            thumbImageView.widthAnchor.constraint(lessThanOrEqualTo: thumbCard.widthAnchor, constant: -12),
            thumbImageView.heightAnchor.constraint(lessThanOrEqualTo: thumbCard.heightAnchor, constant: -12),

            clipboardScroll.leadingAnchor.constraint(equalTo: thumbCard.leadingAnchor),
            clipboardScroll.trailingAnchor.constraint(equalTo: thumbCard.trailingAnchor),
            clipboardScroll.topAnchor.constraint(equalTo: thumbCard.topAnchor),
            clipboardScroll.bottomAnchor.constraint(equalTo: thumbCard.bottomAnchor),

            clipboardSwatch.centerXAnchor.constraint(equalTo: thumbCard.centerXAnchor),
            clipboardSwatch.centerYAnchor.constraint(equalTo: thumbCard.centerYAnchor, constant: -12),
            clipboardSwatch.widthAnchor.constraint(equalToConstant: 76),
            clipboardSwatch.heightAnchor.constraint(equalToConstant: 76),
            clipboardSwatchLabel.topAnchor.constraint(equalTo: clipboardSwatch.bottomAnchor, constant: 8),
            clipboardSwatchLabel.leadingAnchor.constraint(equalTo: thumbCard.leadingAnchor, constant: 8),
            clipboardSwatchLabel.trailingAnchor.constraint(equalTo: thumbCard.trailingAnchor, constant: -8),

            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            metaLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            pathLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor)
        ])
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            thumbCard.layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.055)
                : NSColor.black.withAlphaComponent(0.035)).cgColor
            thumbCard.layer?.borderWidth = 0.75
            thumbCard.layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.10)
                : NSColor.black.withAlphaComponent(0.07)).cgColor
            kindBadge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.11 : 0.06).cgColor
            clipboardSwatch.layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.22)
                : NSColor.black.withAlphaComponent(0.14)).cgColor
        }
    }

    /// Hides every clipboard-only preview subview so no stale text, image or
    /// swatch leaks into another result type.
    private func resetClipboardPreview() {
        clipboardThumbnailRequest?.cancel()
        clipboardThumbnailRequest = nil
        clipboardPreviewToken = nil
        clipboardScroll.isHidden = true
        clipboardTextView.string = ""
        clipboardSwatch.isHidden = true
        clipboardSwatchLabel.isHidden = true
        clipboardSwatchLabel.stringValue = ""
        thumbImageView.isHidden = false
    }

    private func showClipboardText(_ text: String, monospaced: Bool, color: NSColor) {
        thumbImageView.isHidden = true
        thumbImageView.image = nil
        clipboardScroll.isHidden = false
        clipboardTextView.font = monospaced
            ? .monospacedSystemFont(ofSize: 11, weight: .regular)
            : .systemFont(ofSize: 12, weight: .regular)
        clipboardTextView.textColor = color
        clipboardTextView.string = text
        clipboardTextView.scroll(.zero)
    }

    private func showClipboardSymbol(_ item: ClipboardItem) {
        thumbImageView.isHidden = false
        let cfg = NSImage.SymbolConfiguration(pointSize: 44, weight: .medium)
        thumbImageView.image = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        thumbImageView.contentTintColor = item.kind.accentColor
    }

    private func showClipboardImage(_ image: NSImage) {
        clipboardScroll.isHidden = true
        thumbImageView.isHidden = false
        SpotlightIconHydrator.shared.cancel(thumbImageView)
        thumbImageView.contentTintColor = nil
        thumbImageView.image = image
    }

    private func loadClipboardThumbnail(for item: ClipboardItem) {
        if let cached = item.cachedThumbnailImage(maxPixelSize: 320) {
            showClipboardImage(cached)
            return
        }
        let token = item.eventID
        clipboardThumbnailRequest = item.loadThumbnailImageAsync(maxPixelSize: 320) { [weak self] thumb in
            guard let self, self.clipboardPreviewToken == token, let thumb else { return }
            self.showClipboardImage(thumb)
        }
    }

    private static func clipboardTextLooksLikeCode(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) { return true }
        if trimmed.hasPrefix("<") && trimmed.hasSuffix(">") { return true }
        if trimmed.contains("\n") && trimmed.contains(";") { return true }
        if trimmed.contains("{\n") || trimmed.contains("\n}") { return true }
        let indented = text.components(separatedBy: "\n").filter { $0.hasPrefix("    ") || $0.hasPrefix("\t") }.count
        return indented >= 2
    }

    private func updateClipboardPreview(_ item: ClipboardItem) {
        clipboardPreviewToken = item.eventID
        switch item.kind {
        case .text, .richText, .link:
            var text = item.resolvedPlainText()
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = item.previewText }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                showClipboardSymbol(item)
                return
            }
            if text.count > 20000 { text = String(text.prefix(20000)) + "…" }
            let isLink = item.kind == .link
            showClipboardText(text, monospaced: !isLink && Self.clipboardTextLooksLikeCode(text),
                              color: isLink ? .linkColor : .labelColor)
        case .image:
            showClipboardSymbol(item)
            loadClipboardThumbnail(for: item)
        case .color:
            if let color = item.parsedColor() {
                thumbImageView.isHidden = true
                thumbImageView.image = nil
                clipboardSwatch.isHidden = false
                clipboardSwatchLabel.isHidden = false
                clipboardSwatch.layer?.backgroundColor = color.cgColor
                clipboardSwatchLabel.stringValue = item.previewText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            } else {
                let text = item.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { showClipboardSymbol(item) } else { showClipboardText(text, monospaced: true, color: .labelColor) }
            }
        case .file:
            let urls = item.resolvedFileURLs()
            if item.mayHaveImageThumbnail {
                showClipboardSymbol(item)
                loadClipboardThumbnail(for: item)
            } else if let first = urls.first {
                thumbImageView.contentTintColor = nil
                thumbImageView.image = FileIconCache.shared.icon(forPath: first.path, pointSize: 64)
            } else {
                showClipboardSymbol(item)
            }
            let paths = urls.isEmpty ? item.previewText : urls.map(\.path).joined(separator: "\n")
            if !paths.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pathLabel.stringValue = paths
                pathLabel.toolTip = paths
            }
        }
    }

    func update(with item: CommandResultItem?) {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        SpotlightIconHydrator.shared.cancel(thumbImageView)
        resetClipboardPreview()
        pathLabel.toolTip = nil
        guard let item else {
            currentPathToken = nil
            thumbImageView.image = nil
            titleLabel.stringValue = ""
            metaLabel.stringValue = ""
            pathLabel.stringValue = ""
            return
        }
        switch item {
        case .file(let file):
            currentPathToken = file.url.path
            titleLabel.stringValue = file.name
            let ext = file.url.pathExtension.uppercased()
            kindBadge.stringValue = file.isNavigableFolder
                ? " \(L("文件夹", "Folder")) "
                : (ext.isEmpty ? " \(L("文件", "File")) " : " \(ext) ")
            var meta: [String] = []
            if !file.isNavigableFolder {
                meta.append(FileItem.formattedSize(file.fileSize))
            }
            meta.append(FileItem.formattedDate(file.modificationDate))
            metaLabel.stringValue = meta.joined(separator: " · ")
            pathLabel.stringValue = file.url.deletingLastPathComponent().path
            openBtn.title = L("打开", "Open")
            revealBtn.isHidden = false
            copyBtn.isHidden = false
            loadPreviewThumbnail(for: file.url, isDirectory: file.isNavigableFolder)

        case .app(let app):
            currentPathToken = app.url.path
            titleLabel.stringValue = app.displayName
            kindBadge.stringValue = " \(L("应用程序", "Application")) "
            metaLabel.stringValue = app.rawName != app.displayName ? app.rawName : L("macOS 应用", "macOS App")
            pathLabel.stringValue = app.url.path
            openBtn.title = L("启动", "Launch")
            revealBtn.isHidden = false
            copyBtn.isHidden = true
            SpotlightIconHydrator.shared.show(path: app.url.path, size: 88, in: thumbImageView)
            thumbImageView.contentTintColor = nil

        case .calculator(let calc):
            currentPathToken = nil
            titleLabel.stringValue = "= \(calc.answer)"
            kindBadge.stringValue = " \(L("即时计算", "Calculator")) "
            metaLabel.stringValue = calc.detail
            pathLabel.stringValue = L("按 ↩ 复制结果", "Press ↩ to copy result")
            openBtn.title = L("复制", "Copy")
            revealBtn.isHidden = true
            copyBtn.isHidden = true
            let cfg = NSImage.SymbolConfiguration(pointSize: 44, weight: .medium)
            thumbImageView.image = NSImage(systemSymbolName: calc.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            thumbImageView.contentTintColor = .controlAccentColor

        case .port(let port):
            currentPathToken = nil
            titleLabel.stringValue = ":\(port.port) · \(port.processName)"
            kindBadge.stringValue = " PID \(port.pid) "
            metaLabel.stringValue = "\(port.endpointDisplay)\n\(port.userName)"
            pathLabel.stringValue = L("按 ↩ 结束进程 · ⌥↩ 强制终止", "↩ Kill · ⌥↩ Force Kill")
            openBtn.title = L("结束", "Kill")
            revealBtn.isHidden = true
            copyBtn.isHidden = true
            let cfg = NSImage.SymbolConfiguration(pointSize: 42, weight: .medium)
            thumbImageView.image = NSImage(systemSymbolName: "network", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            thumbImageView.contentTintColor = .systemTeal

        case .process(let proc):
            currentPathToken = nil
            titleLabel.stringValue = proc.name
            kindBadge.stringValue = " PID \(proc.pid) "
            metaLabel.stringValue = String(format: "CPU %.1f%% · %@", proc.cpuPercent, FileItem.formattedSize(Int64(proc.memoryBytes)))
            pathLabel.stringValue = proc.executablePath ?? ""
            openBtn.title = L("结束", "Kill")
            revealBtn.isHidden = true
            copyBtn.isHidden = true
            if let bundle = proc.bundleURL {
                SpotlightIconHydrator.shared.show(path: bundle.path, size: 78, in: thumbImageView)
                thumbImageView.contentTintColor = nil
            } else {
                let cfg = NSImage.SymbolConfiguration(pointSize: 42, weight: .medium)
                thumbImageView.image = NSImage(systemSymbolName: "cpu", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                thumbImageView.contentTintColor = .systemOrange
            }

        case .directDirectory(let dir):
            currentPathToken = dir.url.path
            titleLabel.stringValue = dir.displayName
            kindBadge.stringValue = " \(L("直达目录", "Folder")) "
            metaLabel.stringValue = L("在 Finder X 中直接进入该目录", "Open this folder directly in Finder X")
            pathLabel.stringValue = dir.displayPath
            openBtn.title = L("进入目录", "Open Folder")
            revealBtn.isHidden = true
            copyBtn.isHidden = false
            loadPreviewThumbnail(for: dir.url, isDirectory: true)

        case .directURL(let target):
            currentPathToken = nil
            titleLabel.stringValue = target.hostDisplay
            kindBadge.stringValue = " \(L("网页链接", "URL")) "
            metaLabel.stringValue = L("使用默认浏览器打开链接", "Open link in default browser")
            pathLabel.stringValue = target.url.absoluteString
            openBtn.title = L("打开链接", "Open URL")
            revealBtn.isHidden = true
            copyBtn.isHidden = false
            let cfg = NSImage.SymbolConfiguration(pointSize: 44, weight: .medium)
            thumbImageView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            thumbImageView.contentTintColor = .controlAccentColor

        case .webSearch(let target):
            currentPathToken=nil
            titleLabel.stringValue=target.query
            kindBadge.stringValue=" \(target.provider.name) "
            metaLabel.stringValue=L("使用默认浏览器搜索","Search using the default browser")
            pathLabel.stringValue=target.provider.host
            openBtn.title=L("搜索","Search")
            revealBtn.isHidden=true
            copyBtn.isHidden=true
            let cfg=NSImage.SymbolConfiguration(pointSize:44,weight:.medium)
            thumbImageView.image=NSImage(systemSymbolName:target.provider.symbol,accessibilityDescription:nil)?.withSymbolConfiguration(cfg)
            thumbImageView.contentTintColor = .controlAccentColor

        case .clipboard(let item):
            currentPathToken = nil
            titleLabel.stringValue = SpotlightClipboardPresentation.title(for: item)
            kindBadge.stringValue = " \(item.kind.title) "
            metaLabel.stringValue = SpotlightClipboardPresentation.subtitle(for: item)
            pathLabel.stringValue = AppSettings.shared.clipboardDirectPaste
                ? L("按 ↩ 粘贴到先前的应用", "Press ↩ to paste into the previous app")
                : L("按 ↩ 复制到剪贴板", "Press ↩ to copy to the clipboard")
            openBtn.title = AppSettings.shared.clipboardDirectPaste ? L("粘贴", "Paste") : L("复制", "Copy")
            revealBtn.isHidden = true
            copyBtn.isHidden = true
            let cfg = NSImage.SymbolConfiguration(pointSize: 44, weight: .medium)
            thumbImageView.image = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            thumbImageView.contentTintColor = item.kind.accentColor
            updateClipboardPreview(item)

        case .maintenance(let entry):
            currentPathToken = nil
            titleLabel.stringValue = entry.title
            kindBadge.stringValue = " \(L("空间与清理", "Space & Cleanup")) "
            metaLabel.stringValue = entry.subtitle
            pathLabel.stringValue = L("只打开对应页面，不会执行清理或卸载", "Only opens the page; nothing is cleaned or uninstalled")
            openBtn.title = L("打开", "Open")
            revealBtn.isHidden = true
            copyBtn.isHidden = true
            if let appPath = entry.appPath {
                SpotlightIconHydrator.shared.show(path: appPath, size: 88, in: thumbImageView)
                thumbImageView.contentTintColor = nil
            } else {
                let cfg = NSImage.SymbolConfiguration(pointSize: 44, weight: .medium)
                thumbImageView.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                thumbImageView.contentTintColor = .systemTeal
            }

        case .windowAction(let action):
            currentPathToken = nil
            titleLabel.stringValue = action.title
            kindBadge.stringValue = " \(L("窗口管理", "Window")) "
            metaLabel.stringValue = action.subtitle
            pathLabel.stringValue = AppSettings.shared.windowManagementShortcut(for: action).displayString
            openBtn.title = L("执行", "Snap")
            revealBtn.isHidden = true
            copyBtn.isHidden = true
            let cfg = NSImage.SymbolConfiguration(pointSize: 42, weight: .medium)
            thumbImageView.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            thumbImageView.contentTintColor = .systemIndigo
        }
    }

    #if DEBUG
    struct ClipboardPreviewStateForTesting {
        let text: String
        let textVisible: Bool
        let textIsMonospaced: Bool
        let imageVisible: Bool
        let imageIsSymbol: Bool
        let swatchVisible: Bool
        let swatchLabel: String
        let path: String
    }
    var clipboardPreviewStateForTesting: ClipboardPreviewStateForTesting {
        ClipboardPreviewStateForTesting(
            text: clipboardTextView.string,
            textVisible: !clipboardScroll.isHidden,
            textIsMonospaced: clipboardTextView.font?.isFixedPitch ?? false,
            imageVisible: !thumbImageView.isHidden && thumbImageView.image != nil,
            imageIsSymbol: thumbImageView.contentTintColor != nil,
            swatchVisible: !clipboardSwatch.isHidden,
            swatchLabel: clipboardSwatchLabel.stringValue,
            path: pathLabel.stringValue)
    }
    #endif

    private func loadPreviewThumbnail(for url: URL, isDirectory: Bool) {
        thumbImageView.contentTintColor = nil
        SpotlightIconHydrator.shared.show(path: url.path, size: 80, folder: isDirectory, in: thumbImageView)
        guard !isDirectory else { return }
        let ext = url.pathExtension.lowercased()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "gif", "tiff", "bmp"]
        guard imageExts.contains(ext) else { return }
        let token = url.path
        let worker = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil as CGImage? }
            let loaded = Self.makeScaledThumbnail(at: url, maxSide: 320)
            return Task.isCancelled ? nil : loaded
        }
        thumbnailTask = Task { [weak self] in
            let loaded = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, let self, self.currentPathToken == token, let loaded else { return }
            SpotlightIconHydrator.shared.cancel(self.thumbImageView)
            self.thumbImageView.image = NSImage(cgImage: loaded, size: NSSize(width: loaded.width, height: loaded.height))
        }
    }

    private nonisolated static func makeScaledThumbnail(at url: URL, maxSide: CGFloat) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return cg
    }

    @objc private func openClicked() { onOpenPrimary?() }
    @objc private func revealClicked() { onReveal?() }
    @objc private func copyClicked() { onCopyPath?() }
}

// MARK: - SpotlightSearchPanel (Native Liquid Glass Capsule + Animated Bubbles + Unified Glass Card)

@MainActor
final class SpotlightSearchPanel: NSPanel,
                                  NSTextFieldDelegate,
                                  NSMenuDelegate {

    static let shared = SpotlightSearchPanel()

    var onNavigateToURL: ((URL, Bool) -> Void)? // (url, isDirectory)
    private var webSearchOpener: (URL)->Bool = {NSWorkspace.shared.open($0)}

    private func featureSearch(for keyword: String) -> SpotlightFeatureQuickSearch? {
        guard currentMode == .all else { return nil }
        let settings = AppSettings.shared
        return SpotlightFeatureQuickSearch.parse(keyword,
            clipboardAlias: settings.spotlightClipboardSearchAlias,
            cleanAlias: settings.spotlightCleanSearchAlias,
            removeAlias: settings.spotlightRemoveSearchAlias,
            githubAlias: settings.spotlightGitHubSearchAlias,
            googleAlias: settings.spotlightGoogleSearchAlias)
    }

    private func webSearch(for keyword:String)->SpotlightWebQuickSearch? {
        guard currentMode == .all else{return nil}
        // A feature prefix (cb / clean / remove) owns the query; never offer web results for it.
        guard featureSearch(for: keyword) == nil else { return nil }
        return SpotlightWebQuickSearch.parse(keyword,
            githubAlias:AppSettings.shared.spotlightGitHubSearchAlias,
            googleAlias:AppSettings.shared.spotlightGoogleSearchAlias)
    }

    /// 统一解析聚焦搜索直达目标，严格遵循优先级：
    /// 1) 显式 `http://` / `https://` 网址优先按链接处理；
    /// 2) `/` 或 `~` 开头的输入优先按本地目录路径检测；
    /// 3) 其余无协议输入在排除快捷网页搜索别名后再按严格网址规则校验。
    private func directAction(for keyword: String) -> CommandResultItem? {
        guard currentMode == .all || currentMode == .files, !keyword.isEmpty else { return nil }
        if currentMode == .all, SpotlightDirectURL.hasExplicitHTTPProtocol(keyword),
           let target = SpotlightDirectURL.parse(keyword) {
            return .directURL(target)
        }
        if SpotlightDirectDirectory.looksLikeLocalPath(keyword) {
            if let dir = SpotlightDirectDirectory.parse(keyword) {
                return .directDirectory(dir)
            }
            return nil
        }
        guard currentMode == .all, webSearch(for: keyword) == nil, featureSearch(for: keyword) == nil else { return nil }
        if let target = SpotlightDirectURL.parse(keyword) {
            return .directURL(target)
        }
        return nil
    }

    // Layout geometry constants
    private static let collapsedCapsuleWidth: CGFloat = 468
    private static let collapsedBarHeight: CGFloat = 56
    private static let collapsedWindowWidth: CGFloat = 780 // 468 + 12 + 5*52 + 4*8 + padding
    private static let collapsedWindowHeight: CGFloat = 64
    private static let expandedWindowWidth: CGFloat = 760
    private static let expandedWindowHeight: CGFloat = 520
    private static func gridColumns(for width:CGFloat)->Int {
        // Same minimum tile/spacing used to build the displayed geometry.
        max(1,Int(floor(max(0,width-32+6)/(104+6))))
    }

    // Saved position persistence keys (stores horizontal center + top edge so collapsed/expanded align)
    private static let savedMidXKey = "FinderX.SpotlightSearch.savedMidX"
    private static let savedTopYKey = "FinderX.SpotlightSearch.savedTopY"
    private static let hasSavedPositionKey = "FinderX.SpotlightSearch.hasSavedPosition"

    // State
    private var scopes: [SearchScopeOption] = []
    private var selectedScopeIndex: Int = 0
    private var currentMode: CommandPaletteMode = .all
    private var isExpanded: Bool = false
    private var selectedKind: KindFilter = .all
    private var searchNameEnabled: Bool = true
    private var searchContentsEnabled: Bool = true
    private var selectedIndex: Int = -1
    private var selectionLost = false
    private var programmaticFrameUpdateDepth: Int = 0
    private var presentationGeneration = 0
    // Lifetime is independent from compact/expanded animation generations.
    private var presentationLifetime: UInt64 = 0
    private var windowCommandGeneration: UInt64 = 0
    private var pendingWindowCommand: Task<Void, Never>?
    private var capturedWindowCommandTarget: WindowManagementService.CapturedCommandTarget?
    /// Clipboard rows fetched for the active cb prefix query.
    private var prefixClipboardItems: [ClipboardItem] = []
    private var prefixClipboardLoading = false
    private var prefixClipboardTask: Task<Void, Never>?
    /// The application that was frontmost when this Spotlight presentation began.
    private var presentationFrontmostApp: NSRunningApplication?
    #if DEBUG
    var clipboardPrefixFetchForTesting: ((String?) async -> [ClipboardItem])?
    var clipboardPrefixActivationForTesting: ((ClipboardItem) -> Void)?
    var maintenanceOpenForTesting: ((Bool, String, URL?) -> Void)?
    var displayedResultIDsForTesting: [String] { displayItems.map(\.stableID) }
    var isNavigatingResultsForTesting: Bool { isNavigatingResults }
    var searchTextForTesting: String { searchInput.stringValue }
    var previewPaneClipboardStateForTesting: (text: String, textVisible: Bool, textIsMonospaced: Bool, imageVisible: Bool, imageIsSymbol: Bool, swatchVisible: Bool, swatchLabel: String, path: String) {
        previewPane.layoutSubtreeIfNeeded()
        let s = previewPane.clipboardPreviewStateForTesting
        return (s.text, s.textVisible, s.textIsMonospaced, s.imageVisible, s.imageIsSymbol, s.swatchVisible, s.swatchLabel, s.path)
    }
    var previewPaneIsVisibleForTesting: Bool { !previewPane.isHidden }
    func focusSearchFieldForTesting() {
        makeKey()
        makeFirstResponder(searchInput)
    }
    #endif
    private var isCapturingWindowCommandTarget = false
    private var queryGeneration = 0

    private var metadataQuery: NSMetadataQuery?
    // A bounded exact-name lane prevents content hits/date order from
    // hiding an exact folder before the normal 200-result page is copied.
    private var exactNameQuery: NSMetadataQuery?
    private var latestMetadataCandidates:[FileCandidate]=[]
    private var exactNameCandidates:[FileCandidate]=[]
    private var learnedFolderCandidates:[FileCandidate]=[]
    private var searchUsageSnapshot:DirectoryUsageSnapshot?
    private struct FileCandidate: Sendable {
        let url: URL
        let date: Date?
        var requiresLocalFolder:Bool=false
    }
    private struct CachedFileCandidate: Sendable {
        let date: Date?
        let item: FileItem
    }
    private var cachedFileCandidates: [URL: CachedFileCandidate] = [:]
    private var materializationTask: Task<Void, Never>?
    private var materializationGeneration = 0
    private var isMaterializingResults = false
    private var fileResults: [FileItem] = []
    private var displayItems: [CommandResultItem] = []
    private var cachedPorts: [ListeningPortEntry] = []
    private var cachedProcesses: [QuickProcessEntry] = []
    private var systemFetchTask: Task<Void, Never>?
    private var terminationVerificationTask: Task<Void, Never>?
    private var isConfirmingTermination = false
    private var isFetchingSystem = false
    private var isGatheringResults = false
    private var isGatheringExactNames=false
    private var isGatheringFileResults:Bool {isGatheringResults || isGatheringExactNames}
    private var debounceTimer: Timer?
    private var outsideClickMonitor: Any?
    private var globalOutsideClickMonitor: Any?
    private var diskSearch: FileOperationCancellation?
    private var diskMode = false
    private var spotlightOptions = (name: true, contents: true)
    private let pageSize = 200
    private var visibleLimit = 200
    private var totalMatches: Int?
    private var hasMoreResults = false
    private var isAutoLoadingMore = false
    private var isNavigatingResults = false
    private var appsGridColumns = 6
    private var preferredAppsGridColumn: Int?
    private var forwardingTextEditingKey = false
    private var unreadableFolders = 0
    private var transientStatusMessage: String?

    // Rendered view references for selection updates without full rebuild
    // Persist only visible glass rows/tiles (plus overscan), keyed by item ID.
    // A lightweight geometry list can represent arbitrarily many search results.
    private struct ResultLayout {
        let id: String
        let index: Int?
        let header: String?
        let rect: NSRect
    }
    private var rowViews: [String: SpotlightResultRowView] = [:]
    private var appTileViews: [String: SpotlightAppTileView] = [:]
    private var headerViews: [String: SpotlightSectionHeaderView] = [:]
    private var resultLayout: [ResultLayout] = []
    private var resultFrames: [Int: NSRect] = [:]
    private var resultLayoutWidth: CGFloat = -1
    private var renderingResults = false
    private var renderedPreviewItem: CommandResultItem?
    private var contextMenuIdentity: String?
    private var contextMenuGeneration = -1
    private var contextMenuIndex: Int {
        guard contextMenuGeneration == queryGeneration, let id = contextMenuIdentity else { return -1 }
        return displayItems.firstIndex(where: { $0.stableID == id }) ?? -1
    }

    // Root container & Glass surfaces
    private let rootContainer = NSView()
    private let mainGlass = GlassSurfaceView(role: .floatingPanel, cornerRadius: 28, enablesRimGlint: true, allowsNonKeyGlint: true)
    private var mainGlassWidthConstraint: NSLayoutConstraint!
    private var mainGlassHeightConstraint: NSLayoutConstraint!
    private var backingReleaseWork: DispatchWorkItem?
    private var dismissGeneration: UInt64 = 0
    private var isDismissingAnimated = false

    // Trailing circular action bubbles (visible in collapsed mode)
    private let bubblesStack = NSStackView()
    private var actionBubbles: [SpotlightActionBubbleView] = []

    // Top search bar inside mainGlass
    private let topBar = NSView()
    private let backButton = NSButton()
    private let leadingIconView = NSImageView()
    private let searchInput = NSTextField()
    private let clearButton = NSButton()
    private let modeBadgeLabel = NSTextField(labelWithString: "")

    // Expanded body inside mainGlass
    private let expandedContainer = NSView()
    private let subHeaderBar = NSStackView()
    private let kindCategoryBar = SpaceCategoryPillBar(titles: [], controlSize: .small, fontSize: 11.5)
    private let scopePopup = NSPopUpButton()
    private let nameCheck = NSButton(checkboxWithTitle: "名称", target: nil, action: nil)
    private let contentCheck = NSButton(checkboxWithTitle: "内容", target: nil, action: nil)
    private let refreshSystemButton = NSButton()
    private let subHeaderInfoLabel = NSTextField(labelWithString: "")
    private let topDivider = SoftSeparatorView(axis: .horizontal)
    private let scrollView = GlassScrollView()
    private let resultsDocumentView = FlippedDocumentView()
    private var resultsHeightConstraint: NSLayoutConstraint!
    private let previewDivider = SoftSeparatorView(axis: .vertical)
    private let previewPane = SpotlightPreviewPaneView()
    private var previewWidthConstraint: NSLayoutConstraint!
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footerDivider = SoftSeparatorView(axis: .horizontal)
    private let footerStack = NSStackView()
    private let scanButton = NSButton()
    private let moreButton = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")

    private enum KindFilter: Int, CaseIterable {
        case all = 0
        case folder
        case document
        case image
        case code
        case archive

        var title: String {
            switch self {
            case .all: return L("全部", "All")
            case .folder: return L("文件夹", "Folders")
            case .document: return L("文稿", "Docs")
            case .image: return L("图片", "Images")
            case .code: return L("代码", "Code")
            case .archive: return L("压缩包", "Archives")
            }
        }

        var contentTypes: [UTType] {
            switch self {
            case .all: return []
            case .folder: return [.folder]
            case .document: return [.pdf, .compositeContent, UTType("org.openxmlformats.wordprocessingml.document")].compactMap { $0 }
            case .image: return [.image]
            case .code: return [.sourceCode, .plainText]
            case .archive: return [.archive]
            }
        }

        var predicate: NSPredicate? {
            let predicates = contentTypes.map { NSPredicate(format: "kMDItemContentTypeTree == %@", $0.identifier) }
            return predicates.count > 1 ? NSCompoundPredicate(orPredicateWithSubpredicates: predicates) : predicates.first
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.collapsedWindowWidth, height: Self.collapsedWindowHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = FinderOverlayLevel.spotlight
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true

        setupUI()
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidResignActive), name: NSApplication.didResignActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleAppSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleWindowDidMove), name: NSWindow.didMoveNotification, object: self
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    #if DEBUG
    private var syntheticKeyboardApps: [InstalledAppEntry]?
    private var syntheticAppGridWidth: CGFloat?
    private var syntheticAppActivation: ((InstalledAppEntry,Bool)->Void)?

    func installSyntheticAppsForKeyboardTesting(_ apps:[InstalledAppEntry],width:CGFloat?=nil,
                                               onActivate:@escaping (InstalledAppEntry,Bool)->Void) {
        stopQuery()
        syntheticKeyboardApps=apps;syntheticAppGridWidth=width;syntheticAppActivation=onActivate
        currentMode = .apps
        searchInput.stringValue=""
        displayItems=[];selectedIndex = -1;selectionLost=false
        preferredAppsGridColumn=nil;isNavigatingResults=false
        setExpanded(true,animated:false)
        rebuildDisplayItems()
        makeFirstResponder(searchInput)
    }

    func setSyntheticAppGridWidthForKeyboardTesting(_ width:CGFloat) {
        syntheticAppGridWidth=width
        renderDisplayItems()
        scrollSelectedResultIntoView()
    }

    func replaceSyntheticAppsForKeyboardTesting(_ apps:[InstalledAppEntry]) {
        syntheticKeyboardApps=apps
        rebuildDisplayItems()
    }

    var appGridInputForKeyboardTesting: NSTextField { searchInput }
    var appGridIndexForKeyboardTesting: Int { selectedIndex }
    var appGridColumnsForKeyboardTesting: Int { appsGridColumns }
    var appGridExpandedForKeyboardTesting: Bool { isExpanded }
    var visibleSelectedAppForKeyboardTesting: URL? {
        guard displayItems.indices.contains(selectedIndex),case .app(let app)=displayItems[selectedIndex],
              let rect=resultFrames[selectedIndex],
              resultsDocumentView.visibleRect.contains(CGPoint(x:rect.midX,y:rect.midY)),
              let tile=appTileViews[displayItems[selectedIndex].stableID],tile.isSelected,tile.frame==rect else { return nil }
        return app.url
    }

    // Synthetic test fixture seam: no NSMetadataQuery, app-index scan or action.
    func installSyntheticSearchResultsForBenchmark(_ files: [FileItem]) {
        stopQuery()
        currentMode = .files
        fileResults = files
        setExpanded(true, animated: false)
        rebuildDisplayItems()
    }

    func selectSyntheticResultForBenchmark(at index: Int) {
        isNavigatingResults=true
        selectItem(at: index, scrollIntoView: true)
    }

    func installWebSearchFixtureForTesting(_ query:String, opener:@escaping(URL)->Bool) {
        stopQuery()
        currentMode = .all
        displayItems=[];fileResults=[];selectedIndex = -1
        selectionLost=false;isNavigatingResults=false
        searchInput.stringValue=query
        webSearchOpener=opener
        setExpanded(true,animated:false)
        rebuildDisplayItems()
    }
    func activateSelectedWebSearchForTesting() {activateItem(at:selectedIndex)}

    /// Types a prefix query and runs the real search pipeline (including async clipboard fetch).
    func installPrefixQueryFixtureForTesting(_ query: String) {
        stopQuery()
        currentMode = .all
        displayItems=[];fileResults=[];selectedIndex = -1
        selectionLost=false;isNavigatingResults=false
        searchInput.stringValue=query
        if !isVisible { orderFrontRegardless() }
        setExpanded(true,animated:false)
        runSearch()
    }


    // Feed the same result materializer that consumes index updates, without
    // requiring CI to index a temporary tree (real index is a separate opt-in).
    func startRankedCandidatesFixtureForTesting(keyword:String,usage:DirectoryUsageSnapshot) {
        stopQuery()
        currentMode = .files
        fileResults=[];displayItems=[];cachedFileCandidates=[:];selectedIndex = -1
        selectionLost=false;isNavigatingResults=false
        searchInput.stringValue=keyword
        searchUsageSnapshot=usage
        learnedFolderCandidates=usage.candidateURLs(matching:keyword,scope:nil).map{
            FileCandidate(url:$0,date:nil,requiresLocalFolder:true)
        }
        setExpanded(true,animated:false)
    }
    func deliverRankedCandidatesFixtureForTesting(_ urls:[URL]) {
        materializeFileResults(urls.map{FileCandidate(url:$0,date:nil)},emptyMessage:"Fixture")
    }
    func startRealGlobalMetadataSearchForTesting(keyword:String) {
        stopQuery()
        currentMode = .all
        selectedKind = .all
        scopes=[SearchScopeOption(title:"Global",subtitle:"Spotlight Index",scopeURL:nil)]
        selectedScopeIndex=0
        setDiskMode(false);searchNameEnabled=true;searchContentsEnabled=true
        searchInput.stringValue=keyword
        selectionLost=false;isNavigatingResults=false
        setExpanded(true,animated:false)
        runSearch()
    }


    // The acceptance seam enters only a disposable fixture scope. It runs
    // the same recursive search, debounce, cancellation and materialization
    // as a normal files panel; it cannot query the user's Spotlight index.
    func startScopedDiskSearchForAcceptanceTesting(root: URL, query: String) {
        let prefix = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("FinderX-SearchAcceptance-").path
        precondition(root.resolvingSymlinksInPath().path.hasPrefix(prefix))
        stopQuery()
        syntheticKeyboardApps = nil
        syntheticAppActivation = nil
        syntheticCommandAcceptance = false
        scopes = [SearchScopeOption(title: "Fixture", subtitle: root.path, scopeURL: root)]
        scopePopup.removeAllItems()
        scopePopup.addItem(withTitle: "Fixture")
        selectedScopeIndex = 0
        currentMode = .files
        setDiskMode(true)
        searchInput.stringValue = query
        clearButton.isHidden = query.isEmpty
        setExpanded(true, animated: false)
        makeFirstResponder(searchInput)
        runSearch()
    }

    func changeSearchTextForAcceptanceTesting(_ query: String) {
        searchInput.stringValue = query
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: searchInput))
    }

    private var windowCommandDeliveryFixture: ((WindowSnapAction, WindowManagementService.CapturedCommandTarget) -> Void)?
    func captureNativeWindowTargetForAcceptanceTesting(_ window: NSWindow?,
        delivery: @escaping (WindowSnapAction, WindowManagementService.CapturedCommandTarget) -> Void) {
        beginPresentationLifetime()
        windowCommandDeliveryFixture = delivery
        let lifetime = presentationLifetime
        WindowManagementService.shared.captureCommandTarget(app: nil, nativeWindow: window) { [weak self] target in
            guard let self, self.presentationLifetime == lifetime else { return }
            self.capturedWindowCommandTarget = target
        }
    }

    func submitWindowCommandForAcceptanceTesting(_ action: WindowSnapAction) {
        precondition(windowCommandDeliveryFixture != nil)
        submitWindowCommand(action)
    }

    func captureLifecycleCallbacksForAcceptanceTesting() -> (debounce: () -> Void, outside: () -> Void) {
        let generation = queryGeneration
        let lifetime = presentationLifetime
        let point = NSPoint(x: frame.maxX + 200, y: frame.maxY + 200)
        return ({ [weak self] in self?.applyDebouncedSearch(query: generation, lifetime: lifetime) },
                { [weak self] in self?.applyOutsideClick(point: point, lifetime: lifetime) })
    }

    func beginNewLifetimeForAcceptanceTesting() { beginPresentationLifetime() }

    var acceptanceSearchGeneration: Int { queryGeneration }
    var acceptanceSearchURLs: [URL] { displayItems.compactMap { $0.fileItem?.url } }
    var acceptanceResultIDs: [String] { displayItems.map(\.stableID) }
    var acceptanceSearchBusy: Bool { isGatheringFileResults || isMaterializingResults || debounceTimer?.isValid == true }
    var acceptanceStatusLabel: NSTextField { statusLabel }
    var acceptanceHintLabel: NSTextField { hintLabel }

    private var syntheticCommandAcceptance = false

    func installSyntheticProcessCommandsForAcceptanceTesting(_ entries: [QuickProcessEntry]) {
        precondition(entries.allSatisfy { $0.pid >= 9_000_000 })
        stopQuery()
        syntheticCommandAcceptance = true
        currentMode = .processAndPorts
        cachedPorts = []
        cachedProcesses = entries
        displayItems = []
        selectedIndex = -1
        selectionLost = false
        transientStatusMessage = nil
        searchInput.stringValue = ""
        setExpanded(true, animated: false)
        rebuildDisplayItems()
    }

    func installWindowCommandsForAcceptanceTesting() {
        stopQuery()
        syntheticCommandAcceptance = true
        currentMode = .windows
        displayItems = []
        selectedIndex = -1
        selectionLost = false
        transientStatusMessage = nil
        searchInput.stringValue = ""
        setExpanded(true, animated: false)
        rebuildDisplayItems()
    }

    /// Only an invalid synthetic process may enter actual activation. No
    /// signal or AX command can be issued from this test seam.
    func rejectSelectedUnknownProcessForAcceptanceTesting() {
        precondition(syntheticCommandAcceptance && displayItems.indices.contains(selectedIndex))
        guard case .process(let entry) = displayItems[selectedIndex] else { preconditionFailure("Expected synthetic process") }
        precondition(entry.pid >= 9_000_000 && entry.startIdentity == nil)
        activateItem(at: selectedIndex)
    }

    func showTerminationReceiptForAcceptanceTesting(_ result: PortManagerService.ExitResult,
                                                     pid: Int32, identity: ProcessStartIdentity, name: String) {
        precondition(syntheticCommandAcceptance && pid >= 9_000_000)
        presentTerminationReceipt(result, pid: pid, identity: identity, name: name)
    }

    var mountedSearchResultCountForBenchmark: Int { rowViews.count + appTileViews.count }
    var mountedSearchTilesForBenchmark: Set<ObjectIdentifier> { Set(appTileViews.values.map(ObjectIdentifier.init)) }
    var selectedAppIconMatchesCacheForTesting: Bool {
        guard displayItems.indices.contains(selectedIndex), case .app(let app) = displayItems[selectedIndex],
              let tile = appTileViews[displayItems[selectedIndex].stableID],
              let expected = FileIconCache.shared.cachedIcon(forKey: app.url.path, pointSize: 52) else { return false }
        return tile.matchesIconForTesting(expected)
    }
    var presentationGenerationForBenchmark: Int { presentationGeneration }
    var mountedSearchRowsForBenchmark: Set<ObjectIdentifier> { Set(rowViews.values.map(ObjectIdentifier.init)) }
    var selectedSearchResultIDForBenchmark: String? {
        displayItems.indices.contains(selectedIndex) ? displayItems[selectedIndex].stableID : nil
    }
    var visibleSelectedFileForBenchmark: URL? {
        guard displayItems.indices.contains(selectedIndex), let rect = resultFrames[selectedIndex],
              resultsDocumentView.visibleRect.contains(CGPoint(x: rect.midX, y: rect.midY)),
              let row = rowViews[displayItems[selectedIndex].stableID],
              row.index == selectedIndex, row.isSelected, row.frame == rect else { return nil }
        return row.representedFileURL
    }
    #endif

    // MARK: - Public API (Preserved for AppDelegate / MainWindowController / Tests)

    func toggleGlobal(scopes: [SearchScopeOption]? = nil) {
        if isVisible {
            orderOut(nil)
            return
        }
        var resolvedScopes = scopes ?? []
        if resolvedScopes.isEmpty {
            resolvedScopes.append(SearchScopeOption(
                title: L("全局", "Global"),
                subtitle: L("Spotlight 索引", "Spotlight Index"),
                scopeURL: nil
            ))
            if let openDirs = AppDelegate.shared?.openWorkspaceDirectoryURLs() {
                for dir in openDirs.prefix(4) {
                    resolvedScopes.append(SearchScopeOption(
                        title: dir.lastPathComponent,
                        subtitle: dir.path,
                        scopeURL: dir
                    ))
                }
            }
            let home = FileManager.default.homeDirectoryForCurrentUser
            resolvedScopes.append(SearchScopeOption(
                title: L("用户目录 (\(home.lastPathComponent))", "Home (\(home.lastPathComponent))"),
                subtitle: home.path,
                scopeURL: home
            ))
        }

        present(relativeTo: nil, scopes: resolvedScopes, defaultScopeIndex: 0, centerOnMouseScreen: true)
    }

    func present(
        relativeTo parentWindow: NSWindow?,
        scopes: [SearchScopeOption],
        defaultScopeIndex: Int = 0,
        centerOnMouseScreen: Bool = false
    ) {
        cancelBackingReleaseAndRestoreIfNeeded()
        cancelPendingDismiss()
        beginPresentationLifetime()
        #if DEBUG
        windowCommandDeliveryFixture = nil
        #endif
        let lifetime = presentationLifetime
        let front = NSWorkspace.shared.frontmostApplication
        presentationFrontmostApp = front
        // A local presentation is tied to its explicit parent. A global
        // presentation from Finder X uses only the current non-panel key
        // window, not a former external application or a later frontmost one.
        let nativeTarget = parentWindow ?? (front?.processIdentifier == getpid() ? NSApp.keyWindow : nil)
        isCapturingWindowCommandTarget = true
        WindowManagementService.shared.captureCommandTarget(app: nativeTarget == nil ? front : nil, nativeWindow: nativeTarget) { [weak self] target in
            guard let self, self.presentationLifetime == lifetime else { return }
            self.capturedWindowCommandTarget = target
            self.isCapturingWindowCommandTarget = false
        }

        setDiskMode(false)
        transientStatusMessage = nil
        self.scopes = scopes
        self.selectedScopeIndex = min(defaultScopeIndex, max(0, scopes.count - 1))

        // Always start in sleek collapsed Spotlight capsule state
        currentMode = .all
        preferredAppsGridColumn=nil
        isNavigatingResults = false
        searchInput.stringValue = ""
        fileResults = []
        cachedFileCandidates = [:]
        displayItems = []
        selectedIndex = -1
        selectionLost = false
        setExpanded(false, animated: false)

        updatePresentationStyle()
        scopePopup.removeAllItems()
        for scope in scopes {
            scopePopup.addItem(withTitle: scope.title)
        }
        if !scopes.isEmpty { scopePopup.selectItem(at: selectedScopeIndex) }

        // Pre-warm apps index in background
        InstalledAppsIndex.shared.ensureLoaded { [weak self] in
            guard let self, self.isVisible, self.isExpanded else { return }
            self.rebuildDisplayItems()
        }

        // Restore user's last dragged position if saved; otherwise center horizontally & vertically on target screen
        let targetWidth = Self.collapsedWindowWidth
        let targetHeight = Self.collapsedWindowHeight
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.hasSavedPositionKey) {
            let savedMidX = CGFloat(defaults.double(forKey: Self.savedMidXKey))
            let savedTopY = CGFloat(defaults.double(forKey: Self.savedTopYKey))
            let anchorPoint = NSPoint(x: savedMidX, y: savedTopY - targetHeight / 2)
            let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(anchorPoint) })
                ?? parentWindow?.screen
                ?? NSScreen.main
                ?? NSScreen.screens.first
            var x = round(savedMidX - targetWidth / 2)
            var y = round(savedTopY - targetHeight)
            if let v = targetScreen?.visibleFrame {
                x = min(max(x, v.minX + 12), v.maxX - targetWidth - 12)
                y = min(max(y, v.minY + 20), v.maxY - targetHeight - 12)
            }
            setFrameProgrammatically(NSRect(x: x, y: y, width: targetWidth, height: targetHeight), display: true)
        } else {
            let targetScreen: NSScreen?
            if centerOnMouseScreen {
                let mouse = NSEvent.mouseLocation
                targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
            } else if let parent = parentWindow {
                targetScreen = parent.screen ?? NSScreen.main ?? NSScreen.screens.first
            } else {
                targetScreen = NSScreen.main ?? NSScreen.screens.first
            }
            if let v = targetScreen?.visibleFrame {
                let x = round(v.midX - targetWidth / 2)
                let y = round(v.midY - targetHeight / 2)
                setFrameProgrammatically(NSRect(x: x, y: y, width: targetWidth, height: targetHeight), display: true)
            } else {
                programmaticFrameUpdateDepth += 1
                defer { programmaticFrameUpdateDepth = max(0, programmaticFrameUpdateDepth - 1) }
                center()
            }
        }

        orderFrontRegardless()
        makeKey()
        FinderMotion.presentPanelSpring(mainGlass, scaleFrom: 0.96, yOffset: 6)
        animateBubblesPopOut()
        makeFirstResponder(searchInput)
        monitorOutsideClicks()
    }

    static func textPredicate(keyword: String, searchName: Bool, searchContents: Bool) -> NSPredicate? {
        var predicates: [NSPredicate] = []
        if searchName {
            predicates.append(NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", keyword))
        }
        if searchContents {
            predicates.append(NSPredicate(format: "kMDItemTextContent CONTAINS[cd] %@", keyword))
        }
        return predicates.count > 1 ? NSCompoundPredicate(orPredicateWithSubpredicates: predicates) : predicates.first
    }

    // MARK: - Window Lifecycle & Outside Click Dismissal

    private func shouldDismissForOutsideClick(at screenPoint: NSPoint, eventWindow: NSWindow?) -> Bool {
        guard isVisible, !isConfirmingTermination else { return false }
        if let win = eventWindow {
            if win === self { return false }
            if win.parent === self || win.sheetParent === self { return false }
            if win.level == .popUpMenu || win.level == .mainMenu { return false }
            if FilePreviewController.shared.isPreviewWindow(win, openedFrom: self) { return false }
        }
        if frame.contains(screenPoint) { return false }
        for win in NSApp.windows where win.isVisible && FilePreviewController.shared.isPreviewWindow(win, openedFrom: self) {
            if win.frame.contains(screenPoint) { return false }
        }
        if QLPreviewPanel.sharedPreviewPanelExists(),
           let ql = QLPreviewPanel.shared(),
           ql.isVisible,
           ql.frame.contains(screenPoint) {
            return false
        }
        return true
    }

    private func beginPresentationLifetime() {
        presentationLifetime &+= 1
        windowCommandGeneration &+= 1
        pendingWindowCommand?.cancel()
        pendingWindowCommand = nil
        capturedWindowCommandTarget = nil
        isCapturingWindowCommandTarget = false
        stopQuery()
    }

    private func monitorOutsideClicks() {
        let lifetime = presentationLifetime
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                guard let self, self.presentationLifetime == lifetime else { return event }
                let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                if self.shouldDismissForOutsideClick(at: point, eventWindow: event.window) {
                    self.dismissAnimated()
                }
                return event
            }
        }
        if globalOutsideClickMonitor == nil {
            globalOutsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                // A global event has screen coordinates because it has no
                // associated window. Never re-read the later mouse position.
                let point = event.locationInWindow
                Task { @MainActor [weak self] in
                    self?.applyOutsideClick(point: point, lifetime: lifetime)
                }
            }
        }
    }

    private func applyOutsideClick(point: NSPoint, lifetime: UInt64) {
        guard isVisible, presentationLifetime == lifetime else { return }
        if shouldDismissForOutsideClick(at: point, eventWindow: nil) { dismissAnimated() }
    }

    /// 取消延迟显存释放并按需重挂保留的完整液态玻璃视图树，实现零重建秒开。
    private func cancelBackingReleaseAndRestoreIfNeeded() {
        backingReleaseWork?.cancel()
        backingReleaseWork = nil
        if contentView == nil {
            contentView = rootContainer
            mainGlass.applyCurrentSettings()
        }
    }

    private func releaseNativeBackingNow() {
        guard !isVisible, !isDismissingAnimated else { return }
        backingReleaseWork = nil
        contentView = nil
        super.close()
    }

    private func finishAnimatedDismiss(generation: UInt64, layer: CALayer) {
        guard isDismissingAnimated, dismissGeneration == generation else { return }
        isDismissingAnimated = false
        super.orderOut(nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        CATransaction.commit()
        alphaValue = 1
        scheduleBackingRelease()
    }

    /// 隐藏 16 秒后卸下底层 NSPanel backing store 释放 WindowServer IOSurface 显存，同时保留视图树供下次秒开。
    private func scheduleBackingRelease() {
        backingReleaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.releaseNativeBackingNow()
            }
        }
        backingReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 16.0, execute: work)
    }

    private func cancelPendingDismiss() {
        dismissGeneration &+= 1
        guard isDismissingAnimated else { return }
        isDismissingAnimated = false
        mainGlass.layer?.removeAnimation(forKey: "finderx.spotlight.exitScale")
        mainGlass.layer?.removeAnimation(forKey: "finderx.spotlight.exitOpacity")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mainGlass.layer?.transform = CATransform3DIdentity
        mainGlass.layer?.opacity = 1
        CATransaction.commit()
        alphaValue = 1
    }

    /// 110ms 可中断缩放淡出退场，途中再次按下热键可直接反向弹回，避免硬切消失。
    func dismissAnimated() {
        guard isVisible else { return }
        guard !isDismissingAnimated else { return }
        if FinderMotion.shouldReduceMotion {
            orderOut(nil)
            return
        }
        endPresentation()
        dismissGeneration &+= 1
        let generation = dismissGeneration
        isDismissingAnimated = true
        mainGlass.wantsLayer = true
        if let layer = mainGlass.layer {
            let bounds = layer.bounds
            var toT = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
            toT = CATransform3DScale(toT, 0.98, 0.98, 1)
            toT = CATransform3DTranslate(toT, -bounds.midX, -bounds.midY, 0)
            let fromT = layer.presentation()?.transform ?? layer.transform
            let fromOpacity = layer.presentation()?.opacity ?? layer.opacity

            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = NSValue(caTransform3D: fromT)
            scale.toValue = NSValue(caTransform3D: toT)
            scale.duration = 0.11
            scale.timingFunction = FinderMotion.Timing.exitAccelerate

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fromOpacity
            fade.toValue = 0.0
            fade.duration = 0.11
            fade.timingFunction = FinderMotion.Timing.exitAccelerate

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = toT
            layer.opacity = 0
            CATransaction.commit()

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                Task { @MainActor [weak self] in
                    self?.finishAnimatedDismiss(generation: generation, layer: layer)
                }
            }
            layer.add(scale, forKey: "finderx.spotlight.exitScale")
            layer.add(fade, forKey: "finderx.spotlight.exitOpacity")
            CATransaction.commit()
        } else {
            isDismissingAnimated = false
            super.orderOut(nil)
            scheduleBackingRelease()
        }
    }

    private func endPresentation() {
        presentationLifetime &+= 1
        capturedWindowCommandTarget = nil
        isCapturingWindowCommandTarget = false
        stopQuery()
        systemFetchTask?.cancel()
        systemFetchTask = nil
        isFetchingSystem = false
        fileResults = []
        cachedFileCandidates = [:]
        displayItems = []
        selectedIndex = -1
        selectionLost = false
        contextMenuIdentity = nil
        clearVirtualResultViews()
        renderedPreviewItem = nil
        previewPane.update(with: nil)
        isNavigatingResults = false
        FilePreviewController.shared.closeEntryPreviewIfOwned(by: self)
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let globalOutsideClickMonitor {
            NSEvent.removeMonitor(globalOutsideClickMonitor)
            self.globalOutsideClickMonitor = nil
        }
    }

    override func orderOut(_ sender: Any?) {
        cancelPendingDismiss()
        endPresentation()
        super.orderOut(sender)
        scheduleBackingRelease()
    }

    override func close() {
        cancelPendingDismiss()
        backingReleaseWork?.cancel()
        backingReleaseWork = nil
        endPresentation()
        super.close()
    }

    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.isDismissingAnimated, !self.isKeyWindow, !self.isConfirmingTermination,
                  !FilePreviewController.shared.isPreviewWindow(NSApp.keyWindow, openedFrom: self) else { return }
            self.dismissAnimated()
        }
    }

    @objc private func applicationDidResignActive() {
        if isVisible && !isDismissingAnimated { dismissAnimated() }
    }

    override func cancelOperation(_ sender: Any?) {
        if isExpanded {
            returnToCollapsedBar()
        } else {
            dismissAnimated()
        }
    }

    // MARK: - UI Setup

    private func setupUI() {
        rootContainer.wantsLayer = true
        contentView = rootContainer

        mainGlass.translatesAutoresizingMaskIntoConstraints = false
        rootContainer.addSubview(mainGlass)

        // Trailing circular action bubbles (spring-pop to the right of the search capsule)
        bubblesStack.orientation = .horizontal
        bubblesStack.alignment = .centerY
        bubblesStack.spacing = 8
        bubblesStack.translatesAutoresizingMaskIntoConstraints = false
        rootContainer.addSubview(bubblesStack)

        let bubbleSpecs: [(String, String, () -> Void)] = [
            ("square.grid.2x2", L("应用程序（显示全部应用）", "Applications (All Apps)"), { [weak self] in
                self?.enterMode(.apps)
            }),
            ("folder", L("文件搜索", "Search Files"), { [weak self] in
                self?.enterMode(.files)
            }),
            ("network", L("进程与监听端口", "Processes & Listening Ports"), { [weak self] in
                self?.enterMode(.processAndPorts)
            }),
            ("macwindow.on.rectangle", L("窗口管理与分屏", "Window Management"), { [weak self] in
                self?.enterMode(.windows)
            }),
            ("doc.on.clipboard", L("剪贴板历史", "Clipboard History"), { [weak self] in
                self?.openClipboardDrawerClicked()
            })
        ]
        for (symbol, tooltip, action) in bubbleSpecs {
            let bubble = SpotlightActionBubbleView(symbol: symbol, tooltip: tooltip, onClick: action)
            actionBubbles.append(bubble)
            bubblesStack.addArrangedSubview(bubble)
        }

        mainGlassWidthConstraint = mainGlass.widthAnchor.constraint(equalToConstant: Self.collapsedCapsuleWidth)
        mainGlassHeightConstraint = mainGlass.heightAnchor.constraint(equalToConstant: Self.collapsedBarHeight)

        NSLayoutConstraint.activate([
            mainGlass.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor, constant: 4),
            mainGlass.topAnchor.constraint(equalTo: rootContainer.topAnchor, constant: 4),
            mainGlassWidthConstraint,
            mainGlassHeightConstraint,

            bubblesStack.leadingAnchor.constraint(equalTo: mainGlass.trailingAnchor, constant: 10),
            bubblesStack.centerYAnchor.constraint(equalTo: mainGlass.centerYAnchor)
        ])

        setupTopSearchBar()
        setupExpandedArea()
    }

    private func setupTopSearchBar() {
        let host = mainGlass.contentContainer
        topBar.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(topBar)

        // Back button (<) shown in expanded mode
        backButton.isBordered = false
        backButton.wantsLayer = true
        backButton.layer?.cornerRadius = 14
        let backCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: L("返回", "Back"))?.withSymbolConfiguration(backCfg)
        backButton.contentTintColor = .secondaryLabelColor
        backButton.target = self
        backButton.action = #selector(backButtonClicked)
        backButton.toolTip = L("返回聚焦搜索栏 (Esc)", "Return to search bar (Esc)")
        backButton.isHidden = true
        backButton.translatesAutoresizingMaskIntoConstraints = false

        let searchCfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        leadingIconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(searchCfg)
        leadingIconView.contentTintColor = .secondaryLabelColor
        leadingIconView.imageScaling = .scaleProportionallyDown
        leadingIconView.translatesAutoresizingMaskIntoConstraints = false

        searchInput.isBordered = false
        searchInput.drawsBackground = false
        searchInput.focusRingType = .none
        searchInput.font = .systemFont(ofSize: 21, weight: .regular)
        searchInput.textColor = .labelColor
        searchInput.usesSingleLineMode = true
        searchInput.lineBreakMode = .byTruncatingHead
        searchInput.delegate = self
        searchInput.translatesAutoresizingMaskIntoConstraints = false

        clearButton.isBordered = false
        let clearCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("清除", "Clear"))?.withSymbolConfiguration(clearCfg)
        clearButton.contentTintColor = .tertiaryLabelColor
        clearButton.target = self
        clearButton.action = #selector(clearSearchClicked)
        clearButton.isHidden = true
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        modeBadgeLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        modeBadgeLabel.textColor = .secondaryLabelColor
        modeBadgeLabel.isHidden = true
        modeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false

        let topRow = NSStackView(views: [backButton, leadingIconView, searchInput, clearButton, modeBadgeLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 10
        topRow.detachesHiddenViews = true
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(topRow)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: host.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: Self.collapsedBarHeight),

            backButton.widthAnchor.constraint(equalToConstant: 28),
            backButton.heightAnchor.constraint(equalToConstant: 28),
            leadingIconView.widthAnchor.constraint(equalToConstant: 24),
            leadingIconView.heightAnchor.constraint(equalToConstant: 24),
            clearButton.widthAnchor.constraint(equalToConstant: 22),
            clearButton.heightAnchor.constraint(equalToConstant: 22),

            topRow.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: SpotlightGeometry.contentSpine),
            topRow.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -SpotlightGeometry.contentSpine),
            topRow.centerYAnchor.constraint(equalTo: topBar.centerYAnchor)
        ])

        searchInput.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchInput.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func setupExpandedArea() {
        let host = mainGlass.contentContainer
        expandedContainer.translatesAutoresizingMaskIntoConstraints = false
        expandedContainer.isHidden = true
        host.addSubview(expandedContainer)

        // Sub-header bar (kind pills / scope / refresh / info)
        subHeaderBar.orientation = .horizontal
        subHeaderBar.alignment = .centerY
        subHeaderBar.spacing = 8
        subHeaderBar.detachesHiddenViews = true
        subHeaderBar.translatesAutoresizingMaskIntoConstraints = false

        kindCategoryBar.updateTitles(KindFilter.allCases.map(\.title))
        kindCategoryBar.select(index: selectedKind.rawValue, animated: false)
        kindCategoryBar.onSelect = { [weak self] idx in
            guard let self, let kind = KindFilter(rawValue: idx) else { return }
            self.selectedKind = kind
            self.runSearch()
        }

        scopePopup.controlSize = .small
        scopePopup.target = self
        scopePopup.action = #selector(filterOptionsChanged)
        scopePopup.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        for cb in [nameCheck, contentCheck] {
            cb.controlSize = .small
            cb.state = .on
            cb.target = self
            cb.action = #selector(filterOptionsChanged)
        }

        refreshSystemButton.bezelStyle = .rounded
        refreshSystemButton.controlSize = .small
        refreshSystemButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: L("刷新", "Refresh"))
        refreshSystemButton.imagePosition = .imageLeading
        refreshSystemButton.title = L("刷新", "Refresh")
        refreshSystemButton.target = self
        refreshSystemButton.action = #selector(refreshSystemClicked)

        subHeaderInfoLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        subHeaderInfoLabel.textColor = .secondaryLabelColor
        subHeaderInfoLabel.lineBreakMode = .byTruncatingTail

        subHeaderBar.addArrangedSubview(kindCategoryBar)
        subHeaderBar.addArrangedSubview(subHeaderInfoLabel)
        subHeaderBar.addArrangedSubview(NSView())
        subHeaderBar.addArrangedSubview(nameCheck)
        subHeaderBar.addArrangedSubview(contentCheck)
        subHeaderBar.addArrangedSubview(scopePopup)
        subHeaderBar.addArrangedSubview(refreshSystemButton)

        topDivider.translatesAutoresizingMaskIntoConstraints = false

        // ScrollView with pure FlippedDocumentView (no NSTableView!)
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleResultsScrollBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        resultsDocumentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = resultsDocumentView
        resultsHeightConstraint = resultsDocumentView.heightAnchor.constraint(equalToConstant: 1)
        resultsHeightConstraint.isActive = true

        previewDivider.translatesAutoresizingMaskIntoConstraints = false
        previewDivider.isHidden = true

        previewPane.translatesAutoresizingMaskIntoConstraints = false
        previewPane.isHidden = true
        previewPane.onOpenPrimary = { [weak self] in
            guard let self, self.selectedIndex >= 0, self.selectedIndex < self.displayItems.count else { return }
            self.activateItem(at: self.selectedIndex, forceKill: false)
        }
        previewPane.onReveal = { [weak self] in
            guard let self, self.selectedIndex >= 0, self.selectedIndex < self.displayItems.count else { return }
            switch self.displayItems[self.selectedIndex] {
            case .file(let f):
                self.orderOut(nil)
                self.onNavigateToURL?(f.url, f.isNavigableFolder)
            case .app(let app):
                self.orderOut(nil)
                self.onNavigateToURL?(app.url, false)
            default:
                break
            }
        }
        previewPane.onCopyPath = { [weak self] in
            guard let self, self.selectedIndex >= 0, self.selectedIndex < self.displayItems.count else { return }
            switch self.displayItems[self.selectedIndex] {
            case .file(let file):
                if let msg = FileActions.copyPaths([file.url]) { self.flashStatus(msg) }
            case .directDirectory(let dir):
                if let msg = FileActions.copyPaths([dir.url]) { self.flashStatus(msg) }
            case .directURL(let target):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(target.url.absoluteString, forType: .string)
                self.flashStatus(L("已复制链接", "Copied URL"))
            default:
                break
            }
        }

        emptyLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        footerDivider.translatesAutoresizingMaskIntoConstraints = false

        scanButton.bezelStyle = .rounded
        scanButton.controlSize = .small
        scanButton.target = self
        scanButton.action = #selector(toggleDiskSearch)

        moreButton.bezelStyle = .rounded
        moreButton.controlSize = .small
        moreButton.target = self
        moreButton.action = #selector(loadMoreResults)
        moreButton.isHidden = true

        statusLabel.font = .systemFont(ofSize: 11.5)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle

        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = LiquidGlassTokens.readableSecondaryText
        hintLabel.alignment = .right
        hintLabel.lineBreakMode = .byTruncatingTail

        footerStack.orientation = .horizontal
        footerStack.alignment = .centerY
        footerStack.spacing = 8
        footerStack.detachesHiddenViews = true
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerStack.addArrangedSubview(scanButton)
        footerStack.addArrangedSubview(moreButton)
        footerStack.addArrangedSubview(statusLabel)
        footerStack.addArrangedSubview(NSView())
        footerStack.addArrangedSubview(hintLabel)

        for v in [subHeaderBar, topDivider, scrollView, previewDivider, previewPane, emptyLabel, footerDivider, footerStack] {
            expandedContainer.addSubview(v)
        }

        previewWidthConstraint = previewPane.widthAnchor.constraint(equalToConstant: 0)

        host.wantsLayer = true
        host.layer?.masksToBounds = true

        NSLayoutConstraint.activate([
            expandedContainer.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            expandedContainer.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            // Lay out the expanded body once at its final width. The glass host
            // clips it during the morph instead of reflowing every result on every tick.
            expandedContainer.widthAnchor.constraint(equalToConstant: Self.expandedWindowWidth - 8),
            // 固定展开体高度并由 host 裁切，避免收起动画压爆 subHeaderBar / footerStack 约束
            expandedContainer.heightAnchor.constraint(equalToConstant: Self.expandedWindowHeight - 8 - Self.collapsedBarHeight),

            subHeaderBar.topAnchor.constraint(equalTo: expandedContainer.topAnchor, constant: 2),
            subHeaderBar.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor, constant: SpotlightGeometry.contentSpine),
            subHeaderBar.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor, constant: -SpotlightGeometry.contentSpine),
            subHeaderBar.heightAnchor.constraint(equalToConstant: 32),

            topDivider.topAnchor.constraint(equalTo: subHeaderBar.bottomAnchor, constant: 6),
            topDivider.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: previewDivider.leadingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -4),

            previewDivider.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            previewDivider.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),
            previewDivider.trailingAnchor.constraint(equalTo: previewPane.leadingAnchor),
            previewDivider.widthAnchor.constraint(equalToConstant: 1),

            previewPane.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            previewPane.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),
            previewPane.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            previewWidthConstraint,

            resultsDocumentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            resultsDocumentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            resultsDocumentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            footerDivider.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerStack.topAnchor, constant: -6),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),

            footerStack.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor, constant: SpotlightGeometry.contentSpine),
            footerStack.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor, constant: -SpotlightGeometry.contentSpine),
            footerStack.bottomAnchor.constraint(equalTo: expandedContainer.bottomAnchor, constant: -8),
            footerStack.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    // MARK: - Collapsed <-> Expanded Morph Animation

    private func animateBubblesPopOut() {
        guard !actionBubbles.isEmpty else { return }
        if FinderMotion.shouldReduceMotion {
            for b in actionBubbles {
                b.layer?.opacity = 1
                b.layer?.transform = CATransform3DIdentity
            }
            return
        }
        let now = CACurrentMediaTime()
        for (i, bubble) in actionBubbles.enumerated() {
            bubble.wantsLayer = true
            guard let layer = bubble.layer else { continue }
            let delay = 0.03 * Double(i)

            var start = CATransform3DMakeTranslation(-16, 0, 0)
            let cx = bubble.bounds.midX
            let cy = bubble.bounds.midY
            start = CATransform3DTranslate(start, cx, cy, 0)
            start = CATransform3DScale(start, 0.78, 0.78, 1.0)
            start = CATransform3DTranslate(start, -cx, -cy, 0)

            let moveAnim = FinderMotion.makeSpring(
                keyPath: "transform",
                preset: .snappy,
                from: start,
                to: CATransform3DIdentity
            )
            moveAnim.beginTime = now + delay
            moveAnim.fillMode = .backwards

            let fadeAnim = CABasicAnimation(keyPath: "opacity")
            fadeAnim.fromValue = 0.0
            fadeAnim.toValue = 1.0
            fadeAnim.duration = 0.16
            fadeAnim.timingFunction = FinderMotion.Timing.easeOut
            fadeAnim.beginTime = now + delay
            fadeAnim.fillMode = .backwards

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 1.0
            layer.transform = CATransform3DIdentity
            CATransaction.commit()

            layer.add(moveAnim, forKey: "spotlight.bubblePop")
            layer.add(fadeAnim, forKey: "spotlight.bubbleFade")
        }
    }

    private func setExpanded(_ expanded: Bool, animated: Bool) {
        let wasExpanded = isExpanded
        isExpanded = expanded

        let targetWinW = expanded ? Self.expandedWindowWidth : Self.collapsedWindowWidth
        let targetWinH = expanded ? Self.expandedWindowHeight : Self.collapsedWindowHeight
        let targetGlassW = expanded ? (Self.expandedWindowWidth - 8) : Self.collapsedCapsuleWidth
        let targetGlassH = expanded ? (Self.expandedWindowHeight - 8) : Self.collapsedBarHeight
        let collapsedCorner = LiquidGlassTokens.Radius.capsule(
            CGSize(width: Self.collapsedCapsuleWidth, height: Self.collapsedBarHeight)
        )
        let targetCorner: CGFloat = expanded ? SpotlightGeometry.outerRadius : collapsedCorner

        mainGlass.setCornerRadius(targetCorner)
        bubblesStack.isHidden = expanded
        backButton.isHidden = !expanded
        updateLeadingAndPlaceholder()
        updateModeDependentControls()

        // Repeated result deliveries must not interrupt the current morph or
        // query the Space's visible frame again when the capsule already fits.
        if wasExpanded == expanded {
            if animated { return }
            if expanded, programmaticFrameUpdateDepth == 0,
               frame.width == targetWinW, frame.height == targetWinH,
               mainGlassWidthConstraint.constant == targetGlassW, mainGlassHeightConstraint.constant == targetGlassH,
               !expandedContainer.isHidden, expandedContainer.alphaValue == 1 { return }
        }
        presentationGeneration &+= 1
        let generation = presentationGeneration

        // Keep top edge and horizontal center anchored smoothly so the search capsule never jumps
        let currentFrame = frame
        let newX = round(currentFrame.midX - targetWinW / 2)
        let newY = round(currentFrame.maxY - targetWinH)
        var targetRect = NSRect(x: newX, y: newY, width: targetWinW, height: targetWinH)

        if let screen = self.screen ?? NSScreen.main {
            let v = screen.visibleFrame
            targetRect.origin.x = min(max(targetRect.origin.x, v.minX + 12), v.maxX - targetRect.width - 12)
            targetRect.origin.y = max(targetRect.origin.y, v.minY + 20)
        }

        if animated && !FinderMotion.shouldReduceMotion {
            if expanded {
                let wasHidden = expandedContainer.isHidden
                expandedContainer.isHidden = false
                if wasHidden { expandedContainer.alphaValue = 0.0 }
                expandedContainer.wantsLayer = true
                if let layer = expandedContainer.layer {
                    FinderMotion.animateSpringScalar(
                        layer: layer,
                        keyPath: "transform.translation.y",
                        fallbackFrom: 14,
                        to: 0,
                        preset: .gentle,
                        animationKey: "spotlight.dropletGrow"
                    )
                }
            }

            programmaticFrameUpdateDepth += 1
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = expanded ? 0.26 : 0.20
                ctx.allowsImplicitAnimation = true
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 1.0, 0.30, 1.0)
                self.mainGlassWidthConstraint.animator().constant = targetGlassW
                self.mainGlassHeightConstraint.animator().constant = targetGlassH
                self.animator().setFrame(targetRect, display: true)
                self.expandedContainer.animator().alphaValue = expanded ? 1.0 : 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.programmaticFrameUpdateDepth = max(0, self.programmaticFrameUpdateDepth - 1)
                    guard self.presentationGeneration == generation else { return }
                    if !self.isExpanded {
                        self.expandedContainer.isHidden = true
                        self.expandedContainer.alphaValue = 1.0
                        self.clearVirtualResultViews()
                        self.renderedPreviewItem = nil
                        self.previewPane.update(with: nil)
                    }
                }
            })

            if !expanded {
                animateBubblesPopOut()
            }
        } else {
            mainGlassWidthConstraint.constant = targetGlassW
            mainGlassHeightConstraint.constant = targetGlassH
            expandedContainer.isHidden = !expanded
            expandedContainer.alphaValue = expanded ? 1.0 : 0.0
            setFrameProgrammatically(targetRect, display: true)
            if !expanded {
                clearVirtualResultViews()
                renderedPreviewItem = nil
                previewPane.update(with: nil)
            }
        }
    }

    private func setFrameProgrammatically(_ rect: NSRect, display: Bool) {
        programmaticFrameUpdateDepth += 1
        defer { programmaticFrameUpdateDepth = max(0, programmaticFrameUpdateDepth - 1) }
        setFrame(rect, display: display)
    }

    @objc private func handleWindowDidMove() {
        guard isVisible, programmaticFrameUpdateDepth == 0 else { return }
        let defaults = UserDefaults.standard
        defaults.set(Double(frame.midX), forKey: Self.savedMidXKey)
        defaults.set(Double(frame.maxY), forKey: Self.savedTopYKey)
        defaults.set(true, forKey: Self.hasSavedPositionKey)
    }

    private func enterMode(_ mode: CommandPaletteMode) {
        currentMode = mode
        preferredAppsGridColumn=nil
        stopQuery()
        fileResults = []
        cachedFileCandidates = [:]
        displayItems = []
        selectedIndex = -1
        selectionLost = false
        clearVirtualResultViews()
        isNavigatingResults = false
        transientStatusMessage = nil
        selectedIndex = -1
        setExpanded(true, animated: true)
        makeFirstResponder(searchInput)
        runSearch()
    }

    private func returnToCollapsedBar() {
        stopQuery()
        currentMode = .all
        preferredAppsGridColumn=nil
        isNavigatingResults = false
        FilePreviewController.shared.closeEntryPreviewIfOwned(by: self)
        searchInput.stringValue = ""
        clearButton.isHidden = true
        fileResults = []
        cachedFileCandidates = [:]
        displayItems = []
        selectedIndex = -1
        selectionLost = false
        transientStatusMessage = nil
        setExpanded(false, animated: true)
        makeFirstResponder(searchInput)
    }

    // MARK: - Presentation & Style Updates

    @objc private func handleAppSettingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.spotlight, .appearance, .language, .typography) else { return }
        updatePresentationStyle()
        if isExpanded {
            clearVirtualResultViews()
            rebuildDisplayItems()
        }
    }

    private func updatePresentationStyle() {
        mainGlass.applyCurrentSettings()
        for b in actionBubbles { b.applySettings() }
        nameCheck.title = L("名称", "Name")
        contentCheck.title = L("内容", "Contents")
        moreButton.title = L("显示更多", "Show More")
        updateLeadingAndPlaceholder()
        updateSearchControls()
        updateModeDependentControls()
    }

    private func updateLeadingAndPlaceholder() {
        let symbolName = isExpanded ? currentMode.symbol : "magnifyingglass"
        let cfg = NSImage.SymbolConfiguration(pointSize: isExpanded ? 17 : 19, weight: .medium)
        leadingIconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        leadingIconView.contentTintColor = (isExpanded && currentMode != .all) ? .controlAccentColor : .secondaryLabelColor
        searchInput.placeholderString = isExpanded
            ? currentMode.placeholder
            : L("聚焦搜索", "Spotlight Search")
        modeBadgeLabel.stringValue = (isExpanded && currentMode != .all) ? currentMode.shortTitle : ""
        modeBadgeLabel.isHidden = !(isExpanded && currentMode != .all)
    }

    private func updateModeDependentControls() {
        let isFiles = (currentMode == .files)
        let isAll = (currentMode == .all)
        let isSystem = (currentMode == .processAndPorts)

        kindCategoryBar.isHidden = !isFiles
        nameCheck.isHidden = !isFiles
        contentCheck.isHidden = !isFiles
        scopePopup.isHidden = !(isFiles || isAll)
        refreshSystemButton.isHidden = !isSystem
        scanButton.isHidden = !(isFiles || isAll)

        switch currentMode {
        case .apps:
            let total = displayItems.count
            subHeaderInfoLabel.stringValue = L("共 \(total) 个应用程序", "\(total) applications")
            subHeaderInfoLabel.isHidden = false
            hintLabel.stringValue = L("点击或 ↩ 启动 · ⌘↩ 在访达中显示 · Esc 返回", "Click or ↩ Launch · ⌘↩ Reveal · Esc Back")
        case .files:
            subHeaderInfoLabel.isHidden = true
            hintLabel.stringValue = L("↩ 定位打开 · Space 预览 · Esc 返回", "↩ Reveal · Space Preview · Esc Back")
        case .processAndPorts:
            subHeaderInfoLabel.stringValue = L("监听端口与活跃进程", "Listening Ports & Active Processes")
            subHeaderInfoLabel.isHidden = false
            hintLabel.stringValue = L("↩ 结束进程 · ⌥↩ 强制终止 (SIGKILL) · Esc 返回", "↩ Kill · ⌥↩ Force Kill · Esc Back")
        case .windows:
            subHeaderInfoLabel.stringValue = L("快捷键可在「设置 → 系统」自由录制", "Customize shortcuts in Settings → System")
            subHeaderInfoLabel.isHidden = false
            hintLabel.stringValue = L("↩ 立即调整目标窗口 · Esc 返回", "↩ Snap window · Esc Back")
        case .all:
            subHeaderInfoLabel.stringValue = L("支持算式 (256GB in MB)、uuid、now、port 8080、kill、窗口与文件", "Math (256GB in MB), uuid, now, port 8080, kill, windows & files")
            subHeaderInfoLabel.isHidden = false
            hintLabel.stringValue = L("↩ 打开 / 复制 · Tab 切换模式 · Esc 返回", "↩ Open / Copy · Tab Mode · Esc Back")
        }
    }

    private func updateSearchControls() {
        scanButton.title = diskMode ? L("使用 Spotlight", "Use Spotlight") : L("递归扫描文件名", "Scan Filenames")
        scanButton.toolTip = diskMode
            ? L("返回按 Spotlight 索引搜索", "Return to Spotlight index search")
            : L("递归扫描选定文件夹的文件名", "Recursively scan filenames in selected folder")
        nameCheck.isEnabled = !diskMode
        contentCheck.isEnabled = !diskMode
    }

    private func setDiskMode(_ enabled: Bool) {
        guard diskMode != enabled else { return }
        diskMode = enabled
        if enabled {
            spotlightOptions = (searchNameEnabled, searchContentsEnabled)
            searchNameEnabled = true
            searchContentsEnabled = false
            nameCheck.state = .on
            contentCheck.state = .off
        } else {
            searchNameEnabled = spotlightOptions.name
            searchContentsEnabled = spotlightOptions.contents
            nameCheck.state = searchNameEnabled ? .on : .off
            contentCheck.state = searchContentsEnabled ? .on : .off
        }
        updateSearchControls()
    }

    // MARK: - Actions

    @objc private func backButtonClicked() {
        returnToCollapsedBar()
    }

    @objc private func clearSearchClicked() {
        searchInput.stringValue = ""
        clearButton.isHidden = true
        transientStatusMessage = nil
        if currentMode == .all {
            returnToCollapsedBar()
        } else {
            runSearch()
        }
    }

    @objc private func openClipboardDrawerClicked() {
        orderOut(nil)
        ClipboardDrawerController.shared.show()
    }


    @objc private func filterOptionsChanged() {
        selectedScopeIndex = max(0, scopePopup.indexOfSelectedItem)
        searchNameEnabled = (nameCheck.state == .on)
        searchContentsEnabled = (contentCheck.state == .on)
        if scopes.indices.contains(selectedScopeIndex), scopes[selectedScopeIndex].scopeURL == nil {
            setDiskMode(false)
        }
        runSearch()
    }

    @objc private func refreshSystemClicked() {
        refreshSystemDataIfNeeded(force: true)
    }

    @objc private func toggleDiskSearch() {
        if !diskMode, scopes.indices.contains(selectedScopeIndex), scopes[selectedScopeIndex].scopeURL == nil,
           let folderIndex = scopes.firstIndex(where: { $0.scopeURL != nil }) {
            selectedScopeIndex = folderIndex
            scopePopup.selectItem(at: folderIndex)
        }
        setDiskMode(!diskMode)
        runSearch()
    }

    @objc private func loadMoreResults() {
        guard !isMaterializingResults, !isGatheringFileResults, !isAutoLoadingMore else { return }
        isAutoLoadingMore = true
        visibleLimit += pageSize
        if diskMode {
            runSearch(resetLimit: false)
        } else if let query = metadataQuery {
            collectResults(from: query, emptyMessage: L("未找到匹配的文件", "No matching files"))
        } else {
            isAutoLoadingMore = false
        }
    }

    @objc private func handleResultsScrollBoundsChanged() {
        guard isExpanded, !renderingResults else { return }
        renderVisibleResults()
        guard currentMode == .files || currentMode == .all else { return }
        guard hasMoreResults, !isGatheringFileResults, !isMaterializingResults, !isAutoLoadingMore else { return }
        let visibleRect = scrollView.contentView.bounds
        let docHeight = resultsDocumentView.bounds.height
        guard docHeight > visibleRect.height + 40 else { return }
        if visibleRect.maxY >= docHeight - 240 {
            loadMoreResults()
        }
    }

    // MARK: - NSTextFieldDelegate & Keyboard Navigation

    func controlTextDidChange(_ obj: Notification) {
        let text = searchInput.stringValue
        isNavigatingResults = false
        clearButton.isHidden = text.isEmpty
        transientStatusMessage = nil
        // The previous query is invalid immediately, not after the debounce.
        // Never leave yesterday's file candidate selectable under a new keyword.
        stopQuery()
        fileResults = []
        cachedFileCandidates = [:]
        if currentMode != .apps {
            displayItems = []
            selectedIndex = -1
        }
        selectionLost = false
        preferredAppsGridColumn=nil
        contextMenuIdentity = nil
        scrollView.contentView.scroll(to: .zero)

        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isExpanded {
            setExpanded(true, animated: true)
        } else if text.isEmpty && currentMode == .all && isExpanded {
            returnToCollapsedBar()
            return
        }

        rebuildDisplayItems()
        if currentMode == .apps { scrollSelectedResultIntoView() }
        debounceTimer?.invalidate()
        let generation = queryGeneration
        let lifetime = presentationLifetime
        debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: false) { [weak self] _ in
            // Timer is scheduled on the main run loop. Execute synchronously
            // on that actor instead of queuing an untracked, stale Task.
            MainActor.assumeIsolated {
                self?.applyDebouncedSearch(query: generation, lifetime: lifetime)
            }
        }
    }

    private func applyDebouncedSearch(query: Int, lifetime: UInt64) {
        guard isVisible, presentationLifetime == lifetime, queryGeneration == query else { return }
        debounceTimer = nil
        runSearch()
    }

    private enum ResultDirection { case left,right,up,down }

    private var hasMarkedSearchText: Bool {
        (searchInput.currentEditor() as? NSTextView)?.hasMarkedText()==true ||
            (firstResponder as? NSTextView)?.hasMarkedText()==true
    }

    private func moveResultSelection(_ direction:ResultDirection)->Bool {
        guard isExpanded else { return false }
        let horizontal = direction == .left || direction == .right
        if horizontal {
            // A non-empty query retains normal caret editing until the person
            // explicitly enters results with Up/Down or clicks a tile.
            guard currentMode == .apps, searchInput.stringValue.isEmpty || isNavigatingResults else { return false }
        }
        guard !displayItems.isEmpty else { return !horizontal }
        isNavigatingResults=true
        guard displayItems.indices.contains(selectedIndex) else {
            selectItem(at:0,scrollIntoView:true)
            return true
        }
        let current=selectedIndex
        let last=displayItems.count-1
        if currentMode != .apps || horizontal {
            let delta=(direction == .left || direction == .up) ? -1 : 1
            selectItem(at:max(0,min(last,current+delta)),scrollIntoView:true)
            return true
        }
        let cols=max(1,appsGridColumns)
        let row=current/cols
        let nextRow=row+(direction == .up ? -1 : 1)
        guard nextRow >= 0, nextRow <= last/cols else { return true }
        // When the last row is ragged, remember the intended column so
        // Up from its last cell returns to the familiar original column.
        let preferred=preferredAppsGridColumn ?? current%cols
        preferredAppsGridColumn=preferred
        selectItem(at:min(last,nextRow*cols+preferred),scrollIntoView:true,preserveGridColumn:true)
        return true
    }

    private func resultDirection(for event:NSEvent)->ResultDirection? {
        switch event.keyCode {
        case 123:return .left
        case 124:return .right
        case 125:return .down
        case 126:return .up
        default:return nil
        }
    }

    private func keyboardModifiers(_ event:NSEvent)->NSEvent.ModifierFlags {
        event.modifierFlags.intersection([.shift,.option,.command,.control])
    }

    /// NSWindow gets physical arrow events before the single-line field
    /// editor consumes them. Do not rely only on text binding selectors.
    private func handlePhysicalResultKey(_ event:NSEvent)->Bool {
        guard isExpanded,!hasMarkedSearchText,!forwardingTextEditingKey else { return false }
        let modifiers=keyboardModifiers(event)
        if let direction=resultDirection(for:event),modifiers.isEmpty {
            return moveResultSelection(direction)
        }
        if currentMode == .apps,(event.keyCode == 36 || event.keyCode == 76),
           modifiers.isEmpty || modifiers == .command {
            guard displayItems.indices.contains(selectedIndex) else { return false }
            if !event.isARepeat {
                activateItem(at:selectedIndex,revealApp:modifiers == .command)
            }
            return true
        }
        return false
    }

    override func performKeyEquivalent(with event:NSEvent)->Bool {
        if currentMode == .apps,keyboardModifiers(event) == .command,
           event.keyCode == 36 || event.keyCode == 76,handlePhysicalResultKey(event) { return true }
        return super.performKeyEquivalent(with:event)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText(),!forwardingTextEditingKey else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if isExpanded, !displayItems.isEmpty {
                guard displayItems.indices.contains(selectedIndex) else { return true }
                let idx = selectedIndex
                let forceKill = NSEvent.modifierFlags.contains(.option)
                activateItem(at: idx, forceKill: forceKill)
            } else if !searchInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                setExpanded(true, animated: true)
                runSearch()
            }
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelOperation(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            let modes: [CommandPaletteMode] = [.all, .apps, .files, .processAndPorts, .windows]
            if let cur = modes.firstIndex(of: currentMode) {
                let next = modes[(cur + 1) % modes.count]
                enterMode(next)
            }
            return true
        }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
            let modes: [CommandPaletteMode] = [.all, .apps, .files, .processAndPorts, .windows]
            if let cur = modes.firstIndex(of: currentMode) {
                let prev = modes[(cur - 1 + modes.count) % modes.count]
                enterMode(prev)
            }
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) { return moveResultSelection(.down) }
        if commandSelector == #selector(NSResponder.moveUp(_:)) { return moveResultSelection(.up) }
        if commandSelector == #selector(NSResponder.moveRight(_:)) { return moveResultSelection(.right) }
        if commandSelector == #selector(NSResponder.moveLeft(_:)) { return moveResultSelection(.left) }
        return false
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let pt = searchInput.convert(event.locationInWindow, from: nil)
            if searchInput.bounds.contains(pt) {
                isNavigatingResults = false
            }
        }
        if event.type == .keyDown, isExpanded {
            if hasMarkedSearchText || (resultDirection(for:event) != nil && !keyboardModifiers(event).isEmpty) {
                // A forwarded key can re-enter the NSTextField delegate with
                // a text selector after editing state changed. Keep ownership
                // with the editor for the whole event dispatch.
                forwardingTextEditingKey=true
                defer { forwardingTextEditingKey=false }
                super.sendEvent(event)
                return
            }
            if handlePhysicalResultKey(event) { return }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let previewVisible = FilePreviewController.shared.hasVisibleEntryPreview(ownedBy: self)
            let isPreviewShortcut = (mods == .command && event.charactersIgnoringModifiers?.lowercased() == "y")
                || (event.keyCode == 49 && mods == .shift)
            // Plain Space is Quick Look only while the person is navigating the
            // results (or a preview is already open). While typing it must stay
            // a literal space, e.g. "cb test" or "gh foo bar".
            let isSpaceWhenNavigating = event.keyCode == 49
                && mods.isDisjoint(with: [.command, .option, .control, .shift])
                && (isNavigatingResults || previewVisible)
            if isPreviewShortcut || isSpaceWhenNavigating {
                if toggleSelectedPreview() {
                    return
                }
                if isPreviewShortcut {
                    // A dedicated preview shortcut never types into the query.
                    return
                }
                if isSpaceWhenNavigating, isNavigatingResults, !previewVisible,
                   selectedIndex >= 0, selectedIndex < displayItems.count {
                    // Navigating: Space must not leak into the search field for
                    // rows that have no preview (apps, maintenance, …).
                    return
                }
            }
        }
        super.sendEvent(event)
    }

    @discardableResult
    private func toggleSelectedPreview() -> Bool {
        guard selectedIndex >= 0, selectedIndex < displayItems.count else { return false }
        let urls: [URL]
        switch displayItems[selectedIndex] {
        case .file(let file):
            urls = [file.url]
        case .clipboard(let item):
            urls = SpotlightClipboardPreviewFiles.previewURLs(for: item)
        default:
            return false
        }
        guard !urls.isEmpty else { return false }
        FilePreviewController.shared.toggle(
            urls,
            relativeTo: self,
            onStepPreview: { [weak self] delta in
                guard let self else { return nil }
                return self.stepFilePreview(delta: delta)
            }
        )
        return true
    }

    private func stepFilePreview(delta: Int) -> [URL]? {
        guard !displayItems.isEmpty else { return nil }
        let clipboardMode = selectedIndex >= 0 && selectedIndex < displayItems.count
            && { if case .clipboard = displayItems[selectedIndex] { return true } else { return false } }()
        var idx = selectedIndex + delta
        while idx >= 0 && idx < displayItems.count {
            if clipboardMode {
                if case .clipboard(let item) = displayItems[idx] {
                    let urls = SpotlightClipboardPreviewFiles.previewURLs(for: item)
                    if !urls.isEmpty {
                        isNavigatingResults = true
                        selectItem(at: idx, scrollIntoView: true)
                        return urls
                    }
                }
            } else if let file = displayItems[idx].fileItem {
                isNavigatingResults = true
                selectItem(at: idx, scrollIntoView: true)
                return [file.url]
            }
            idx += delta
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        if hasMarkedSearchText || forwardingTextEditingKey { super.keyDown(with:event); return }
        if handlePhysicalResultKey(event) { return }
        if event.keyCode == 53 { // Esc
            cancelOperation(nil)
            return
        }
        // Reached only when no text editor consumed the key.
        if event.keyCode == 49, isExpanded,
           event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if toggleSelectedPreview() {
                return
            }
        }
        super.keyDown(with: event)
    }

    // MARK: - Search Engine

    private func stopQuery() {
        terminationVerificationTask?.cancel()
        terminationVerificationTask = nil
        queryGeneration &+= 1
        contextMenuIdentity = nil
        materializationGeneration &+= 1
        materializationTask?.cancel()
        materializationTask = nil
        isMaterializingResults = false
        systemFetchTask?.cancel()
        systemFetchTask = nil
        isFetchingSystem = false
        debounceTimer?.invalidate()
        debounceTimer = nil
        isGatheringResults = false;isGatheringExactNames=false
        diskSearch?.cancel()
        diskSearch = nil
        for q in [metadataQuery,exactNameQuery].compactMap({$0}) {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryGatheringProgress, object: q)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: q)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
            q.stop()
        }
        metadataQuery=nil;exactNameQuery=nil
        latestMetadataCandidates=[];exactNameCandidates=[];learnedFolderCandidates=[];searchUsageSnapshot=nil
    }

    private func runSearch(resetLimit: Bool = true) {
        guard isVisible else { return }
        stopQuery()
        if resetLimit {
            visibleLimit = pageSize
            fileResults = []
            cachedFileCandidates = [:]
            if currentMode != .apps {
                displayItems = []
                selectedIndex = -1
                selectionLost = false
                scrollView.contentView.scroll(to: .zero)
            }
        }
        totalMatches = nil
        hasMoreResults = false
        unreadableFolders = 0

        guard isExpanded else { return }

        let keyword = searchInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = keyword.lowercased()

        switch currentMode {
        case .apps:
            fileResults = []
            #if DEBUG
            if syntheticKeyboardApps != nil { rebuildDisplayItems();return }
            #endif
            let generation = queryGeneration
            InstalledAppsIndex.shared.ensureLoaded { [weak self] in
                guard let self, self.isVisible, self.queryGeneration == generation else { return }
                self.rebuildDisplayItems()
            }
            rebuildDisplayItems()
            return
        case .windows:
            fileResults = []
            rebuildDisplayItems()
            return
        case .processAndPorts:
            fileResults = []
            refreshSystemDataIfNeeded(force: cachedPorts.isEmpty && cachedProcesses.isEmpty)
            return
        case .all:
            if case .directURL = directAction(for: keyword) {
                fileResults = []
                rebuildDisplayItems()
                return
            }
            if webSearch(for:keyword) != nil {
                fileResults=[]
                rebuildDisplayItems()
                return
            }
            if let feature = featureSearch(for: keyword) {
                fileResults = []
                if feature.feature == .clipboard {
                    startPrefixClipboardSearch(query: feature.query)
                } else {
                    if feature.feature == .appUninstaller, !feature.query.isEmpty {
                        let generation = queryGeneration
                        InstalledAppsIndex.shared.ensureLoaded { [weak self] in
                            guard let self, self.isVisible, self.queryGeneration == generation else { return }
                            self.rebuildDisplayItems()
                        }
                    }
                    rebuildDisplayItems()
                }
                return
            }
            if isPortQuery(lower) || isKillQuery(lower) {
                fileResults = []
                refreshSystemDataIfNeeded(force: cachedPorts.isEmpty && cachedProcesses.isEmpty)
                return
            }
            // 命中本地目录直达时先同步渲染并锁定第 1 条，避免后续异步文件检索启动前出现短暂闪空。
            if case .directDirectory = directAction(for: keyword) {
                rebuildDisplayItems()
            }
        case .files:
            if case .directDirectory = directAction(for: keyword) {
                rebuildDisplayItems()
            }
            break
        }

        guard !keyword.isEmpty else {
            fileResults = []
            rebuildDisplayItems()
            return
        }

        let scope=scopes.indices.contains(selectedScopeIndex) ? scopes[selectedScopeIndex].scopeURL:nil
        if searchNameEnabled || diskMode {
            let usage=DirectoryUsageStore.shared.snapshot()
            searchUsageSnapshot=usage
            if selectedKind == .all || selectedKind == .folder {
                learnedFolderCandidates=usage.candidateURLs(matching:keyword,scope:scope,limit:32)
                    .map{FileCandidate(url:$0,date:nil,requiresLocalFolder:true)}
            }
        }
        if diskMode, scopes.indices.contains(selectedScopeIndex), let folder = scopes[selectedScopeIndex].scopeURL {
            runDiskSearch(in: folder, keyword: keyword, types: selectedKind.contentTypes, keepingResults: !resetLimit)
            return
        }

        guard let textPredicate = Self.textPredicate(
            keyword: keyword, searchName: searchNameEnabled, searchContents: searchContentsEnabled
        ) else {
            fileResults = []
            rebuildDisplayItems(emptyMessage: L("请至少勾选「名称」或「内容」", "Select Name or Contents to search"))
            return
        }

        let query = NSMetadataQuery()
        if let kindPred = selectedKind.predicate {
            query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [textPredicate, kindPred])
        } else {
            query.predicate = textPredicate
        }

        if selectedScopeIndex >= 0 && selectedScopeIndex < scopes.count,
           let scopeURL = scopes[selectedScopeIndex].scopeURL {
            query.searchScopes = [scopeURL]
        } else {
            query.searchScopes = [NSMetadataQueryLocalComputerScope]
        }

        query.sortDescriptors = [
            NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)
        ]

        NotificationCenter.default.addObserver(self, selector: #selector(queryDidGatherProgress(_:)), name: .NSMetadataQueryGatheringProgress, object: query)
        NotificationCenter.default.addObserver(self, selector: #selector(queryDidFinish(_:)), name: .NSMetadataQueryDidFinishGathering, object: query)
        NotificationCenter.default.addObserver(self, selector: #selector(queryDidFinish(_:)), name: .NSMetadataQueryDidUpdate, object: query)

        self.metadataQuery = query
        self.isGatheringResults = true
        fileResults = []
        rebuildDisplayItems(emptyMessage: L("正在搜索…", "Searching…"))
        if !learnedFolderCandidates.isEmpty {
            materializeFileResults([],emptyMessage:L("正在搜索…","Searching…"))
        }
        if searchNameEnabled, keyword.count>=2 {
            let priority=NSMetadataQuery()
            let exact=Self.exactNamePredicate(keyword:keyword)
            if let kind=selectedKind.predicate {
                priority.predicate=NSCompoundPredicate(andPredicateWithSubpredicates:[exact,kind])
            } else {priority.predicate=exact}
            priority.searchScopes=query.searchScopes
            priority.sortDescriptors=query.sortDescriptors
            for name in [Notification.Name.NSMetadataQueryGatheringProgress,.NSMetadataQueryDidFinishGathering,.NSMetadataQueryDidUpdate] {
                let selector=name == .NSMetadataQueryGatheringProgress ? #selector(queryDidGatherProgress(_:)):#selector(queryDidFinish(_:))
                NotificationCenter.default.addObserver(self,selector:selector,name:name,object:priority)
            }
            exactNameQuery=priority;isGatheringExactNames=true
            if !priority.start() {
                NotificationCenter.default.removeObserver(self,name:nil,object:priority)
                exactNameQuery=nil;isGatheringExactNames=false
            }
        }
        if !query.start() {
            // A failed full index does not invalidate the independently
            // verified exact-name lane or locally learned folder candidates.
            NotificationCenter.default.removeObserver(self,name:nil,object:query)
            metadataQuery=nil;isGatheringResults=false
            if exactNameQuery==nil && learnedFolderCandidates.isEmpty {
                rebuildDisplayItems(emptyMessage:L("无法启动聚焦搜索","Couldn’t start Spotlight Search"))
            } else {updateStatusText()}
        }
    }

    /// Loads clipboard rows for the clipboard prefix through the drawer's own database search
    /// (title, content, tags, source app and OCR). A bare alias lists the newest items.
    private func startPrefixClipboardSearch(query: String) {
        prefixClipboardTask?.cancel()
        let generation = queryGeneration
        let search: String? = query.isEmpty ? nil : query
        prefixClipboardItems = []
        prefixClipboardLoading = true
        rebuildDisplayItems()
        prefixClipboardTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let items: [ClipboardItem]
            #if DEBUG
            if let fixture = self.clipboardPrefixFetchForTesting {
                items = await fixture(search)
            } else {
                items = await ClipboardDatabase.sharedFetchItemsAsync(limit: Self.prefixClipboardLimit, offset: 0, kind: nil,
                    pinnedOnly: false, sourceAppName: nil, search: search)
            }
            #else
            items = await ClipboardDatabase.sharedFetchItemsAsync(limit: Self.prefixClipboardLimit, offset: 0, kind: nil,
                pinnedOnly: false, sourceAppName: nil, search: search)
            #endif
            guard !Task.isCancelled, self.isVisible, self.queryGeneration == generation,
                  self.featureSearch(for: self.searchInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))?.feature == .clipboard else { return }
            self.prefixClipboardItems = items
            self.prefixClipboardLoading = false
            self.rebuildDisplayItems()
        }
    }

    private static let prefixClipboardLimit = 30

    private func runDiskSearch(in folder: URL, keyword: String, types: [UTType], keepingResults: Bool) {
        let control = FileOperationCancellation()
        diskSearch = control
        isGatheringResults = true
        if keepingResults {
            updateStatusText()
        } else {
            fileResults = []
            rebuildDisplayItems(emptyMessage: L("正在扫描文件名…", "Scanning filenames…"))
        }
        if !learnedFolderCandidates.isEmpty {
            materializeFileResults([],emptyMessage:L("正在扫描文件名…","Scanning filenames…"))
        }
        DirectoryNameSearch.start(
            in: folder,
            keyword: keyword,
            types: types,
            limit: visibleLimit,
            control: control,
            onProgress: { [weak self] partial in
                guard let self, self.diskSearch === control else { return }
                self.unreadableFolders = partial.unreadable
                self.materializeFileResults(partial.matches.map { FileCandidate(url: $0, date: nil) },
                                            emptyMessage: L("正在扫描文件名…", "Scanning filenames…"))
            },
            completion: { [weak self] result in
                guard let self, self.diskSearch === control else { return }
                self.isGatheringResults = false
                self.hasMoreResults = result.hasMore
                self.unreadableFolders = result.unreadable
                let empty = result.unreadable > 0
                    ? L("已扫描目录中未找到匹配文件（部分目录无法读取）", "No matches in scanned folders (some unreadable)")
                    : L("未找到匹配的文件名", "No matching filenames")
                self.materializeFileResults(result.matches.map { FileCandidate(url: $0, date: nil) }, emptyMessage: empty)
            }
        )
    }

    static func exactNamePredicate(keyword:String)->NSPredicate {
        NSPredicate(format:"%K ==[cd] %@",NSMetadataItemFSNameKey,keyword)
    }

    @objc private func queryDidGatherProgress(_ note: Notification) {
        guard let query=note.object as? NSMetadataQuery,
              query===metadataQuery || query===exactNameQuery else{return}
        collectResults(from:query,emptyMessage:L("正在搜索…","Searching…"))
    }

    @objc private func queryDidFinish(_ note: Notification) {
        guard let query=note.object as? NSMetadataQuery,
              query===metadataQuery || query===exactNameQuery else{return}
        if query===metadataQuery {isGatheringResults=false}
        else if note.name == .NSMetadataQueryDidFinishGathering {isGatheringExactNames=false}
        collectResults(from:query,emptyMessage:isGatheringFileResults
            ? L("正在搜索…","Searching…")
            : L("Spotlight 未找到匹配项，可点击左下角「递归扫描文件名」","No Spotlight matches — try Scan Filenames below"))
    }

    private func collectResults(from query: NSMetadataQuery, emptyMessage: String) {
        query.disableUpdates()
        defer { query.enableUpdates() }

        let priority=query===exactNameQuery
        var candidates: [FileCandidate] = []
        if !priority {
            totalMatches = query.resultCount
            hasMoreResults = query.resultCount > visibleLimit
        }
        let limit=min(query.resultCount,priority ? 48:visibleLimit)
        candidates.reserveCapacity(limit)
        // NSMetadataQuery data is copied while updates are disabled; resourceValues
        // and xattr access by FileItem are performed off-main and reused by path/date.
        for i in 0..<limit {
            guard let mdItem = query.result(at: i) as? NSMetadataItem,
                  let path = mdItem.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            let date = mdItem.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
            candidates.append(FileCandidate(url: URL(fileURLWithPath: path), date: date))
        }
        if priority {exactNameCandidates=candidates}
        else {latestMetadataCandidates=candidates}
        materializeFileResults(latestMetadataCandidates,emptyMessage:emptyMessage)
    }

    private func materializeFileResults(_ candidates: [FileCandidate], emptyMessage: String) {
        materializationGeneration &+= 1
        let generation = materializationGeneration
        let query = queryGeneration
        materializationTask?.cancel()
        isMaterializingResults = true
        let previous = cachedFileCandidates
        let allCandidates=exactNameCandidates+candidates+learnedFolderCandidates
        let usage=searchUsageSnapshot
        let keyword=searchInput.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let worker = Task.detached(priority: .userInitiated) {
            var cache: [URL: CachedFileCandidate] = [:]
            var items: [FileItem] = []
            items.reserveCapacity(allCandidates.count)
            for candidate in allCandidates {
                if Task.isCancelled { break }
                let url = candidate.url.standardizedFileURL
                if cache[url] != nil { continue }
                let cached: CachedFileCandidate
                if !candidate.requiresLocalFolder,let hit=previous[url],hit.date==candidate.date {
                    cached = hit
                } else if let loaded = FileItem(url: url) {
                    cached = CachedFileCandidate(date: candidate.date, item: loaded)
                } else { continue }
                if candidate.requiresLocalFolder {
                    // Learned history is only an advisory candidate. Never
                    // revive a missing folder, a replacement file/package,
                    // or a currently mounted network directory.
                    guard cached.item.isNavigableFolder,
                          (try? url.resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal) == true else {continue}
                }
                cache[url] = cached
                items.append(cached.item)
            }
            return (usage?.rank(items,keyword:keyword) ?? items, cache)
        }
        materializationTask = Task { [weak self] in
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, let self, self.queryGeneration == query,
                  self.materializationGeneration == generation, self.isVisible, self.isExpanded else { return }
            self.isMaterializingResults = false
            self.materializationTask = nil
            if result.0.count>self.visibleLimit {self.hasMoreResults=true}
            self.fileResults = Array(result.0.prefix(self.visibleLimit))
            self.cachedFileCandidates = result.1
            self.rebuildDisplayItems(emptyMessage: emptyMessage)
        }
    }

    // MARK: - Build & Render Results (Pure Glass Views, Zero NSTableView)

    private func rebuildDisplayItems(emptyMessage: String? = nil) {
        guard isExpanded else { return }
        let keyword = searchInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = keyword.lowercased()
        var items: [CommandResultItem] = []

        switch currentMode {
        case .apps:
            // Show ALL installed applications when query is empty (limit: nil)
            #if DEBUG
            let apps = syntheticKeyboardApps.map { list in
                lower.isEmpty ? list : list.filter { $0.searchKey.lowercased().contains(lower) }
            } ?? InstalledAppsIndex.shared.search(keyword,limit:nil)
            #else
            let apps = InstalledAppsIndex.shared.search(keyword,limit:nil)
            #endif
            items = apps.map { .app($0) }

        case .windows:
            items = matchingWindowActions(for: lower).map { .windowAction($0) }

        case .processAndPorts:
            items = buildSystemItems(query: lower, includePorts: true, includeProcesses: true)

        case .files:
            let direct = directAction(for: keyword)
            var directDirPath: String?
            if case .directDirectory(let dir) = direct {
                items.append(.directDirectory(dir))
                directDirPath = dir.url.standardizedFileURL.path
            }
            items.append(contentsOf: fileResults.compactMap { file in
                if let directDirPath, file.url.standardizedFileURL.path == directDirPath { return nil }
                return .file(file)
            })

        case .all:
            let direct = directAction(for: keyword)
            if let feature = featureSearch(for: keyword) {
                switch feature.feature {
                case .clipboard:
                    items = prefixClipboardItems.map { .clipboard($0) }
                case .junkCleanup, .appUninstaller:
                    let apps = feature.feature == .appUninstaller && !feature.query.isEmpty
                        ? InstalledAppsIndex.shared.search(feature.query, limit: 8) : []
                    items = SpotlightMaintenanceEntry.entries(for: feature, apps: apps).map { .maintenance($0) }
                }
            } else if case .directURL(let target) = direct {
                items = [.directURL(target)]
            } else if let target = webSearch(for: keyword) {
                items = [.webSearch(target)]
            } else if !keyword.isEmpty {
                var directDirPath: String?
                if case .directDirectory(let dir) = direct {
                    items.append(.directDirectory(dir))
                    directDirPath = dir.url.standardizedFileURL.path
                }
                if let calc = InlineCalculator.evaluate(keyword) {
                    items.append(.calculator(calc))
                }
                if isPortQuery(lower) {
                    let sub = stripPrefix(lower, prefixes: ["port ", "port", ":"])
                    items.append(contentsOf: buildSystemItems(query: sub, includePorts: true, includeProcesses: false))
                } else if isKillQuery(lower) {
                    let sub = stripPrefix(lower, prefixes: ["kill ", "kill", "proc ", "proc"])
                    items.append(contentsOf: buildSystemItems(query: sub, includePorts: false, includeProcesses: true))
                } else {
                    let winMatches = matchingWindowActions(for: lower)
                    let appMatches = InstalledAppsIndex.shared.search(keyword, limit: 6)
                    let filteredFiles = directDirPath == nil
                        ? fileResults
                        : fileResults.filter { $0.url.standardizedFileURL.path != directDirPath }
                    // A literal folder name can precede fuzzy actions/apps.
                    // Exact app launches, calculator and command syntax keep
                    // their established priority.
                    let exactFolder = filteredFiles.first.map {
                        $0.isNavigableFolder && DirectoryUsageSnapshot.nameTier($0.name, keyword: keyword, isFolder: true) == 4
                    } == true && (searchNameEnabled || diskMode)
                    let exactApp = appMatches.contains {
                        DirectoryUsageSnapshot.nameTier($0.displayName, keyword: keyword, isFolder: true) == 4 ||
                        DirectoryUsageSnapshot.nameTier($0.rawName, keyword: keyword, isFolder: true) == 4
                    }
                    let filesFirst = items.isEmpty && exactFolder && !exactApp
                    if filesFirst { items.append(contentsOf: filteredFiles.map { .file($0) }) }
                    items.append(contentsOf: winMatches.prefix(4).map { .windowAction($0) })
                    items.append(contentsOf: appMatches.map { .app($0) })
                    if !filesFirst { items.append(contentsOf: filteredFiles.map { .file($0) }) }
                }
            }
        }

        let previousIndex=selectedIndex
        let previousID = displayItems.indices.contains(selectedIndex) ? displayItems[selectedIndex].stableID : nil
        // Duplicate metadata results or app paths cannot create duplicate mounted IDs.
        var seen = Set<String>()
        displayItems = items.filter { seen.insert($0.stableID).inserted }
        if displayItems.isEmpty {
            selectedIndex = -1
        } else if displayItems[0].isDirectAction && !isNavigatingResults {
            // 直达目录/网址置顶时始终保持默认选中第 1 条，防止异步文件索引回写抢走或清空选中态。
            selectedIndex = 0
            selectionLost = false
        } else if let previousID, currentMode == .apps || isNavigatingResults || selectionLost {
            selectedIndex = displayItems.firstIndex(where: { $0.stableID == previousID }) ?? -1
            if selectedIndex < 0 {
                if displayItems[0].isDirectAction {
                    selectedIndex = 0
                    selectionLost = false
                } else {
                    selectionLost = true
                }
            }
        } else {
            selectedIndex = selectionLost ? -1 : 0
        }

        if currentMode == .apps {
            // App-index filtering is synchronous, unlike paged file queries.
            // If that app no longer matches, select the first actual result.
            if selectedIndex < 0 && !displayItems.isEmpty { selectedIndex=0;selectionLost=false }
            if selectedIndex != previousIndex { preferredAppsGridColumn=nil }
        }
        if let emptyMessage {
            emptyLabel.stringValue = emptyMessage
        } else if items.isEmpty {
            emptyLabel.stringValue = defaultEmptyMessage(for: keyword)
        }
        emptyLabel.isHidden = !items.isEmpty

        if currentMode == .apps {
            subHeaderInfoLabel.stringValue = L("共 \(items.count) 个应用程序", "\(items.count) applications")
        }

        renderDisplayItems()
        if currentMode == .apps,previousID != nil,selectedIndex != previousIndex {
            scrollSelectedResultIntoView()
        }
        updateStatusText()
    }

    private func clearVirtualResultViews() {
        for subview in resultsDocumentView.subviews { subview.removeFromSuperview() }
        rowViews.removeAll()
        appTileViews.removeAll()
        headerViews.removeAll()
        resultLayout.removeAll()
        resultFrames.removeAll()
        resultLayoutWidth = -1
        resultsHeightConstraint?.constant = 1
    }

    private func renderDisplayItems() {
        isAutoLoadingMore = false
        updatePreviewPane(rebuildGeometry: false)
        rebuildResultGeometry()
        renderVisibleResults()
    }

    private var resultGeometryWidth: CGFloat {
        #if DEBUG
        if currentMode == .apps,let syntheticAppGridWidth { return max(1,syntheticAppGridWidth) }
        #endif
        return max(1,Self.expandedWindowWidth-8-previewWidthConstraint.constant-1)
    }

    private func rebuildResultGeometry() {
        // The body is fixed at its expanded width even during the capsule animation.
        // Reserve preview width from the layout model instead of chasing animated frames.
        let width = resultGeometryWidth
        resultLayoutWidth = width
        resultLayout = []
        resultFrames = [:]
        if currentMode == .apps {
            let cols = Self.gridColumns(for:width)
            if cols != appsGridColumns { preferredAppsGridColumn=nil;appsGridColumns=cols }
            let tileWidth = max(1, (width - 32 - CGFloat(cols - 1) * 6) / CGFloat(cols))
            for (idx, item) in displayItems.enumerated() {
                let row = idx / cols, col = idx % cols
                let rect = NSRect(x: 16 + CGFloat(col) * (tileWidth + 6), y: 10 + CGFloat(row) * 104,
                                  width: tileWidth, height: 96)
                resultLayout.append(ResultLayout(id: item.stableID, index: idx, header: nil, rect: rect))
                resultFrames[idx] = rect
            }
            let rows = (displayItems.count + cols - 1) / cols
            resultsHeightConstraint.constant = max(1, 10 + CGFloat(rows) * 104 + 6)
        } else {
            var y: CGFloat = 6
            var lastCategory: String?
            for (idx, item) in displayItems.enumerated() {
                if currentMode == .all, item.categoryTitle != lastCategory {
                    let rect = NSRect(x: 0, y: y, width: width, height: 26)
                    resultLayout.append(ResultLayout(id: "header:\(item.categoryTitle):\(item.stableID)",
                                                     index: nil, header: item.categoryTitle, rect: rect))
                    lastCategory = item.categoryTitle
                    y += 28
                }
                let rect = NSRect(x: 0, y: y, width: width, height: item.rowHeight)
                resultLayout.append(ResultLayout(id: item.stableID, index: idx, header: nil, rect: rect))
                resultFrames[idx] = rect
                y += item.rowHeight + 2
            }
            resultsHeightConstraint.constant = max(1, y + 8)
        }
    }

    private func renderVisibleResults() {
        guard !renderingResults else { return }
        renderingResults = true
        defer { renderingResults = false }
        let clip = scrollView.contentView.bounds
        let viewportHeight = max(clip.height, 340)
        let visible = NSRect(x: 0, y: max(0, clip.minY - 120),
                             width: resultLayoutWidth, height: viewportHeight + 240)
        // Sorted geometries: locate the first possibly visible row in O(log n).
        var lower = 0, upper = resultLayout.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if resultLayout[mid].rect.maxY < visible.minY { lower = mid + 1 } else { upper = mid }
        }
        var end = lower
        while end < resultLayout.count && resultLayout[end].rect.minY <= visible.maxY { end += 1 }
        let elements = resultLayout[lower..<end]
        let active = Set(elements.map(\.id))
        // A page jump can replace the entire viewport. Rebind outgoing rows in
        // place, keeping their constraints, tracking areas and layer trees alive.
        // Only this render's surplus is reused, so closing never retains a pool.
        var reusable: [SpotlightResultRowView] = []
        for id in Array(rowViews.keys) where !active.contains(id) || currentMode == .apps {
            if let row = rowViews.removeValue(forKey: id) { reusable.append(row) }
        }
        var reusableTiles: [SpotlightAppTileView] = []
        for id in Array(appTileViews.keys) where !active.contains(id) || currentMode != .apps {
            if let tile = appTileViews.removeValue(forKey: id) { reusableTiles.append(tile) }
        }
        for element in elements {
            if let header = element.header {
                let v = headerViews[element.id] ?? {
                    let created = SpotlightSectionHeaderView(title: header)
                    resultsDocumentView.addSubview(created)
                    headerViews[element.id] = created
                    return created
                }()
                if v.frame != element.rect { v.frame = element.rect }
                continue
            }
            guard let index = element.index, displayItems.indices.contains(index) else { continue }
            let item = displayItems[index]
            if currentMode == .apps, case .app(let app) = item {
                let tile = appTileViews[element.id] ?? {
                    if let recycled = reusableTiles.popLast() {
                        appTileViews[element.id] = recycled
                        return recycled
                    }
                    let created = SpotlightAppTileView(index: index, app: app)
                    created.onSelect = { [weak self] i in
                        self?.isNavigatingResults=true
                        self?.selectItem(at:i,scrollIntoView:false)
                    }
                    created.onActivate = { [weak self] i in self?.activateItem(at: i, forceKill: false) }
                    created.onContextMenu = { [weak self] i, event, view in self?.showContextMenu(forIndex: i, event: event, in: view) }
                    resultsDocumentView.addSubview(created)
                    appTileViews[element.id] = created
                    return created
                }()
                tile.update(index: index, app: app)
                if tile.frame != element.rect { tile.frame = element.rect }
                tile.isSelected = index == selectedIndex
            } else {
                let row = rowViews[element.id] ?? {
                    if let slot = reusable.lastIndex(where: { $0.rowHeight == item.rowHeight }) {
                        let recycled = reusable.remove(at: slot)
                        rowViews[element.id] = recycled
                        return recycled
                    }
                    let created = SpotlightResultRowView(index: index, item: item)
                    created.onSelect = { [weak self] i in
                        self?.isNavigatingResults = true
                        self?.selectItem(at: i, scrollIntoView: false)
                    }
                    created.onActivate = { [weak self] i, force in self?.activateItem(at: i, forceKill: force) }
                    created.onContextMenu = { [weak self] i, event, view in self?.showContextMenu(forIndex: i, event: event, in: view) }
                    resultsDocumentView.addSubview(created)
                    rowViews[element.id] = created
                    return created
                }()
                row.update(index: index, item: item)
                if row.frame != element.rect { row.frame = element.rect }
                row.isSelected = index == selectedIndex
            }
        }
        for row in reusable { row.removeFromSuperview() }
        for tile in reusableTiles { tile.removeFromSuperview() }
        for id in Array(headerViews.keys) where !active.contains(id) { headerViews.removeValue(forKey: id)?.removeFromSuperview() }
    }

    private func scrollSelectedResultIntoView() {
        guard let rect=resultFrames[selectedIndex] else { return }
        resultsDocumentView.scrollToVisible(rect.insetBy(dx:0,dy:-16))
        renderVisibleResults()
    }

    private func selectItem(at index: Int, scrollIntoView: Bool, preserveGridColumn: Bool = false) {
        guard displayItems.indices.contains(index) else { return }
        let previousID = displayItems.indices.contains(selectedIndex) ? displayItems[selectedIndex].stableID : nil
        selectedIndex=index;selectionLost=false
        if currentMode == .apps && !preserveGridColumn { preferredAppsGridColumn=index%max(1,appsGridColumns) }
        let id=displayItems[index].stableID
        if previousID != id {
            if let previousID {
                rowViews[previousID]?.isSelected=false
                appTileViews[previousID]?.isSelected=false
            }
            rowViews[id]?.isSelected=true
            appTileViews[id]?.isSelected=true
        }
        if scrollIntoView { scrollSelectedResultIntoView() }
        if previousID != id { updatePreviewPane() }
    }

    private func updatePreviewPane(rebuildGeometry: Bool = true) {
        let shouldShow = isExpanded
            && currentMode != .apps
            && selectedIndex >= 0
            && selectedIndex < displayItems.count
        previewDivider.isHidden = !shouldShow
        previewPane.isHidden = !shouldShow
        previewWidthConstraint.constant = shouldShow ? SpotlightPreviewPaneView.expandedWidth : 0
        let item = shouldShow ? displayItems[selectedIndex] : nil
        if renderedPreviewItem != item {
            renderedPreviewItem = item
            previewPane.update(with: item)
        }
        let width = resultGeometryWidth
        if rebuildGeometry, abs(width - resultLayoutWidth) > 0.5 {
            rebuildResultGeometry()
            renderVisibleResults()
        }
    }

    // MARK: - Helpers

    private func defaultEmptyMessage(for keyword: String) -> String {
        switch currentMode {
        case .apps:
            return L("未找到匹配的应用程序", "No matching applications")
        case .windows:
            return L("未找到匹配的窗口操作", "No matching window actions")
        case .processAndPorts:
            return isFetchingSystem
                ? L("正在扫描监听端口与运行进程…", "Scanning listening ports & processes…")
                : L("未找到匹配的端口或进程", "No matching ports or processes")
        case .files:
            return keyword.isEmpty
                ? L("输入关键词搜索文件名称或内容", "Type a keyword to search files")
                : L("未找到匹配的文件", "No matching files")
        case .all:
            return L("未找到匹配项", "No matches found")
        }
    }

    private func updateStatusText() {
        if let transient = transientStatusMessage {
            statusLabel.stringValue = transient
            statusLabel.toolTip = transient
            moreButton.isHidden = true
            return
        }

        var parts: [String] = []
        if isFetchingSystem {
            parts.append(L("正在获取端口与进程…", "Fetching ports & processes…"))
        } else if !displayItems.isEmpty {
            let count = displayItems.count
            if isGatheringFileResults {
                parts.append(L("正在搜索…（已找到 \(count) 项）", "Searching… (\(count) found)"))
            } else if (currentMode == .files || currentMode == .all), hasMoreResults, let totalMatches {
                parts.append(L("显示 \(count) / \(totalMatches) 项", "Showing \(count) of \(totalMatches)"))
            } else if (currentMode == .files || currentMode == .all), hasMoreResults {
                parts.append(L("显示前 \(count) 项，还有更多", "Showing first \(count), more available"))
            } else {
                parts.append(L("找到 \(count) 项", "\(count) found"))
            }
        }
        if unreadableFolders > 0 && (currentMode == .files || currentMode == .all) {
            parts.append(L("\(unreadableFolders) 个目录无法读取", "\(unreadableFolders) unreadable folders"))
        }
        statusLabel.stringValue = parts.joined(separator: " · ")
        statusLabel.toolTip = statusLabel.stringValue
        moreButton.isHidden = !((currentMode == .files || currentMode == .all) && hasMoreResults && !isGatheringFileResults && !isMaterializingResults)
    }

    private func isPortQuery(_ lower: String) -> Bool {
        lower == "port" || lower.hasPrefix("port ") || (lower.hasPrefix(":") && lower.count >= 2 && lower.dropFirst().allSatisfy(\.isNumber))
    }

    private func isKillQuery(_ lower: String) -> Bool {
        lower == "kill" || lower.hasPrefix("kill ") || lower == "proc" || lower.hasPrefix("proc ")
    }

    private func stripPrefix(_ lower: String, prefixes: [String]) -> String {
        for p in prefixes where lower.hasPrefix(p) {
            return String(lower.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        return lower
    }

    private func matchingWindowActions(for lower: String) -> [WindowSnapAction] {
        if lower.isEmpty { return WindowSnapAction.allCases }
        return WindowSnapAction.allCases.filter { action in
            action.title.lowercased().contains(lower)
                || action.subtitle.lowercased().contains(lower)
                || action.searchKeywords.lowercased().contains(lower)
        }
    }

    private func buildSystemItems(query: String, includePorts: Bool, includeProcesses: Bool) -> [CommandResultItem] {
        var items: [CommandResultItem] = []
        if includePorts {
            let ports = cachedPorts.filter { port in
                guard !query.isEmpty else { return true }
                return "\(port.port)".contains(query)
                    || port.processName.lowercased().contains(query)
                    || port.endpointDisplay.lowercased().contains(query)
                    || "\(port.pid)".contains(query)
            }
            items.append(contentsOf: ports.prefix(40).map { .port($0) })
        }
        if includeProcesses {
            let procs = cachedProcesses.filter { proc in
                guard !query.isEmpty else { return true }
                return proc.name.lowercased().contains(query)
                    || "\(proc.pid)".contains(query)
                    || (proc.executablePath?.lowercased().contains(query) ?? false)
            }
            items.append(contentsOf: procs.prefix(50).map { .process($0) })
        }
        return items
    }

    private func refreshSystemDataIfNeeded(force: Bool = false) {
        if !force && (!cachedPorts.isEmpty || !cachedProcesses.isEmpty) && !isFetchingSystem {
            rebuildDisplayItems()
            return
        }
        systemFetchTask?.cancel()
        isFetchingSystem = true
        rebuildDisplayItems()
        let generation = queryGeneration
        systemFetchTask = Task { [weak self] in
            async let portsTask = PortManagerService.fetchListeningPorts()
            async let procsTask = QuickProcessScanner.fetchProcesses()
            let (ports, procs) = await (portsTask, procsTask)
            guard !Task.isCancelled, let self, self.queryGeneration == generation, self.isVisible else { return }
            self.cachedPorts = ports
            self.cachedProcesses = procs
            self.isFetchingSystem = false
            self.rebuildDisplayItems()
        }
    }

    // MARK: - Item Activation

    private func activateItem(at index: Int, forceKill: Bool = false, revealApp: Bool? = nil) {
        guard index >= 0 && index < displayItems.count else { return }
        switch displayItems[index] {
        case .calculator(let calc):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(calc.copyValue, forType: .string)
            flashStatus(L("已复制结果：\(calc.copyValue)", "Copied: \(calc.copyValue)"))

        case .app(let app):
            let reveal = revealApp ?? NSEvent.modifierFlags.contains(.command)
            #if DEBUG
            if let syntheticAppActivation { syntheticAppActivation(app,reveal);return }
            #endif
            if reveal {
                orderOut(nil)
                onNavigateToURL?(app.url, false)
            } else {
                let generation = queryGeneration
                let presentation = presentationGeneration
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: app.url, configuration: cfg) { [weak self] _, error in
                    DispatchQueue.main.async {
                        guard let self, self.isVisible, self.queryGeneration == generation,
                              self.presentationGeneration == presentation else { return }
                        if error != nil {
                            self.flashStatus(L("无法打开应用，请确认应用仍存在。", "Could not open the app. Verify it still exists."))
                        } else { self.orderOut(nil) }
                    }
                }
            }

        case .port(let port):
            guard !port.isSystemCritical, let identity = port.startIdentity, identity.uid == getuid() else {
                flashStatus(L("无法安全确认该进程", "Cannot safely identify this process"))
                return
            }
            terminateTarget(pid: port.pid, identity: identity, name: "\(port.processName) (:\(port.port))", force: forceKill,
                            action: { PortManagerService.terminateProcess(port, force: forceKill) })

        case .process(let proc):
            let protectedNames: Set<String> = ["kernel_task", "launchd", "WindowServer", "loginwindow", "Finder", "SystemUIServer", "Dock", "ControlCenter", "mDNSResponder", "configd", "syslogd", "UserEventAgent"]
            guard let identity = proc.startIdentity, identity.uid == getuid(),
                  !protectedNames.contains(proc.name),
                  !(proc.executablePath?.hasPrefix("/System/Library/CoreServices/") ?? false) else {
                flashStatus(L("无法安全确认该进程", "Cannot safely identify this process"))
                return
            }
            terminateTarget(pid: proc.pid, identity: identity, name: proc.name, force: forceKill,
                            action: { PortManagerService.terminateProcess(pid: proc.pid, expectedIdentity: identity, force: forceKill) })

        case .windowAction(let action):
            submitWindowCommand(action)

        case .directDirectory(let dir):
            orderOut(nil)
            onNavigateToURL?(dir.url, true)

        case .directURL(let target):
            // 仅在用户主动回车或点击时调用默认浏览器打开，输入与预览阶段绝不发起网络请求。
            if webSearchOpener(target.url) { orderOut(nil) }
            else { flashStatus(L("无法打开默认浏览器", "Could not open the default browser")) }

        case .webSearch(let target):
            // The selected row is an explicit request. Typing and previewing
            // never touch the network or another application's state.
            if webSearchOpener(target.url) { orderOut(nil) }
            else { flashStatus(L("无法打开默认浏览器","Could not open the default browser")) }

        case .clipboard(let item):
            activateClipboardItem(item)

        case .maintenance(let entry):
            openMaintenanceEntry(entry)

        case .file(let item):
            orderOut(nil)
            onNavigateToURL?(item.url, item.isNavigableFolder)
        }
    }

    /// Mirrors the clipboard drawer's Enter behavior: write the item to the pasteboard,
    /// then, when direct paste is enabled and the original external app can be safely
    /// re-identified as frontmost, send command-V to that process only. Otherwise copy only.
    private func activateClipboardItem(_ item: ClipboardItem) {
        #if DEBUG
        if let hook = clipboardPrefixActivationForTesting { hook(item); return }
        #endif
        guard ClipboardMonitorService.shared.writeToPasteboard([item]) else {
            flashStatus(L("无法写入剪贴板", "Could not write to the clipboard"))
            return
        }
        let writtenCount = ClipboardMonitorService.shared.lastSelfWriteChangeCount
        let target = presentationFrontmostApp
        orderOut(nil)
        guard AppSettings.shared.clipboardDirectPaste,
              PermissionManager.isGranted(.accessibility),
              let target, !target.isTerminated,
              target.processIdentifier != getpid() else {
            DynamicIslandHUD.shared.showStatus(symbol: "doc.on.clipboard", title: L("已复制到剪贴板", "Copied to Clipboard"),
                                               detail: SpotlightClipboardPresentation.title(for: item), accentColor: .controlAccentColor)
            return
        }
        let pid = target.processIdentifier
        target.activate(options: [.activateIgnoringOtherApps])
        Task { @MainActor in
            let deadline = CACurrentMediaTime() + 0.6
            while NSWorkspace.shared.frontmostApplication?.processIdentifier != pid, CACurrentMediaTime() < deadline {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  NSPasteboard.general.changeCount == writtenCount, !target.isTerminated else {
                Self.reportClipboardPasteFallback(writtenCount: writtenCount)
                return
            }
            if !ClipboardMonitorService.postCommandV(to: pid) {
                Self.reportClipboardPasteFallback(writtenCount: writtenCount)
            }
        }
    }

    private static func reportClipboardPasteFallback(writtenCount: Int) {
        let feedback = ClipboardDirectPastePolicy.fallbackFeedback(clipboardMatches: NSPasteboard.general.changeCount == writtenCount)
        DynamicIslandHUD.shared.showStatus(symbol: feedback.symbol, title: feedback.title,
                                           detail: feedback.detail, accentColor: .systemOrange)
    }

    private func openMaintenanceEntry(_ entry: SpotlightMaintenanceEntry) {
        let uninstaller: Bool
        var appURL: URL?
        var filter = entry.filter
        switch entry.target {
        case .junkCleanup: uninstaller = false
        case .junkCategory: uninstaller = false; filter = ""
        case .appUninstaller: uninstaller = true
        case .uninstallApp(let url): uninstaller = true; appURL = url; filter = ""
        }
        orderOut(nil)
        #if DEBUG
        if let hook = maintenanceOpenForTesting { hook(uninstaller, filter, appURL); return }
        #endif
        AppDelegate.shared?.openSpotlightMaintenance(uninstaller: uninstaller, filter: filter, selectingApp: appURL)
    }

    private func submitWindowCommand(_ action: WindowSnapAction) {
        guard let target = capturedWindowCommandTarget else {
            flashStatus(isCapturingWindowCommandTarget
                ? L("正在确认当前窗口，请稍候", "Checking the current window. Please wait.")
                : L("无法安全确认本次窗口", "Cannot safely identify this window."))
            return
        }
        windowCommandGeneration &+= 1
        let generation = windowCommandGeneration
        pendingWindowCommand?.cancel()
        // Freeze the validated target before hiding. A new presentation
        // invalidates this token; no delayed activation or nil fallback.
        orderOut(nil)
        pendingWindowCommand = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.windowCommandGeneration == generation else { return }
            #if DEBUG
            if let delivery = self.windowCommandDeliveryFixture {
                delivery(action, target)
                if self.windowCommandGeneration == generation { self.pendingWindowCommand = nil }
                return
            }
            #endif
            _ = await WindowManagementService.shared.performCapturedCommand(action, target: target)
            if self.windowCommandGeneration == generation { self.pendingWindowCommand = nil }
        }
    }

    private func terminateTarget(pid: Int32, identity: ProcessStartIdentity, name: String, force: Bool, action: () -> Bool) {
        guard terminationVerificationTask == nil, !isConfirmingTermination else {
            flashStatus(L("正在确认上一项操作，请稍候。", "Checking the previous request. Please wait."))
            return
        }
        let generation = queryGeneration
        let presentation = presentationGeneration
        if force {
            // Force kill may lose unsaved data even for a background command.
            // Confirm the exact process and revalidate its identity after the modal returns.
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("强制终止 \(name) (PID \(pid))？", "Force kill \(name) (PID \(pid))?")
            alert.informativeText = L("未保存的数据可能丢失。", "Unsaved work may be lost.")
            alert.addButton(withTitle: L("取消", "Cancel"))
            let kill = alert.addButton(withTitle: L("强制终止", "Force Kill"))
            kill.hasDestructiveAction = true
            isConfirmingTermination = true
            let response = alert.runModal()
            isConfirmingTermination = false
            guard response == .alertSecondButtonReturn, isVisible,
                  generation == queryGeneration, presentation == presentationGeneration else { return }
        }
        guard identity.matches(pid: pid), action() else {
            NSSound.beep()
            flashStatus(L("无法结束 \(name) (PID \(pid))，进程可能已变化或权限不足", "Could not terminate \(name) (PID \(pid)): process changed or permission denied."))
            return
        }
        flashStatus(L("已发送结束请求，正在确认 \(name)…", "Termination requested; checking \(name)…"))
        terminationVerificationTask = Task { @MainActor [weak self] in
            let result = await PortManagerService.verifyExit(pid: pid, expected: identity)
            guard !Task.isCancelled, let self, self.isVisible,
                  self.queryGeneration == generation, self.presentationGeneration == presentation else { return }
            self.terminationVerificationTask = nil
            guard result != .cancelled else { return }
            self.presentTerminationReceipt(result, pid: pid, identity: identity, name: name)
            self.refreshSystemDataIfNeeded(force: true)
        }
    }

    private func presentTerminationReceipt(_ result: PortManagerService.ExitResult, pid: Int32,
                                            identity: ProcessStartIdentity, name: String) {
        switch result {
        case .exited:
            cachedPorts.removeAll { $0.pid == pid && $0.startIdentity == identity }
            cachedProcesses.removeAll { $0.pid == pid && $0.startIdentity == identity }
            rebuildDisplayItems()
            flashStatus(L("已确认进程退出：\(name)", "Process exit confirmed: \(name)"))
        case .stillRunning:
            flashStatus(L("\(name) 仍在运行，可能正在等待退出确认。", "\(name) is still running; it may be waiting for confirmation."))
        case .unverified:
            flashStatus(L("无法确认 \(name) 已退出，请刷新。", "Could not verify whether \(name) exited. Refresh to check."))
        case .cancelled: return
        }
    }

    private func flashStatus(_ message: String) {
        transientStatusMessage = message
        updateStatusText()
    }

    // MARK: - Context Menu

    private func showContextMenu(forIndex index: Int, event: NSEvent, in view: NSView) {
        guard index >= 0 && index < displayItems.count else { return }
        contextMenuIdentity = displayItems[index].stableID
        contextMenuGeneration = queryGeneration
        let menu = NSMenu()
        menu.delegate = self
        menuNeedsUpdate(menu)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let idx = contextMenuIndex
        guard idx >= 0 && idx < displayItems.count else { return }

        switch displayItems[idx] {
        case .calculator:
            let copy = NSMenuItem(title: L("复制计算结果", "Copy Result"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            copy.target = self
            menu.addItem(copy)

        case .app(let app):
            let launch = NSMenuItem(title: L("启动 \(app.displayName)", "Launch \(app.displayName)"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            launch.target = self
            menu.addItem(launch)
            let reveal = NSMenuItem(title: L("在 Finder X 中定位", "Reveal in Finder X"), action: #selector(ctxRevealAppInFinderX), keyEquivalent: "")
            reveal.target = self
            menu.addItem(reveal)

        case .port(let port):
            let kill = NSMenuItem(title: L("结束进程 (\(port.processName) · PID \(port.pid))", "Terminate (\(port.processName) · PID \(port.pid))"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            kill.target = self
            menu.addItem(kill)
            let forceKill = NSMenuItem(title: L("强制终止 (SIGKILL)", "Force Kill (SIGKILL)"), action: #selector(ctxForceKillSelected), keyEquivalent: "")
            forceKill.target = self
            menu.addItem(forceKill)
            let copyPort = NSMenuItem(title: L("复制地址 (\(port.endpointDisplay))", "Copy Endpoint (\(port.endpointDisplay))"), action: #selector(ctxCopyPortEndpoint), keyEquivalent: "")
            copyPort.target = self
            menu.addItem(copyPort)

        case .process(let proc):
            let kill = NSMenuItem(title: L("结束进程 (\(proc.name) · PID \(proc.pid))", "Terminate (\(proc.name) · PID \(proc.pid))"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            kill.target = self
            menu.addItem(kill)
            let forceKill = NSMenuItem(title: L("强制终止 (SIGKILL)", "Force Kill (SIGKILL)"), action: #selector(ctxForceKillSelected), keyEquivalent: "")
            forceKill.target = self
            menu.addItem(forceKill)

        case .directDirectory:
            let openDir = NSMenuItem(title: L("在 Finder X 中进入目录", "Open Folder in Finder X"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            openDir.target = self
            menu.addItem(openDir)

            let copyPath = NSMenuItem(title: L("复制路径 (Copy Path)", "Copy Path"), action: #selector(ctxCopyPath), keyEquivalent: "")
            copyPath.target = self
            menu.addItem(copyPath)

            let term = NSMenuItem(title: L("在终端中打开此目录", "Open Folder in Terminal"), action: #selector(ctxOpenTerminal), keyEquivalent: "")
            term.target = self
            menu.addItem(term)

            let finder = NSMenuItem(title: L("在访达中显示", "Reveal in Finder"), action: #selector(ctxRevealFinder), keyEquivalent: "")
            finder.target = self
            menu.addItem(finder)

        case .directURL:
            let openLink = NSMenuItem(title: L("在默认浏览器中打开", "Open in Default Browser"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            openLink.target = self
            menu.addItem(openLink)

            let copyLink = NSMenuItem(title: L("复制链接", "Copy URL"), action: #selector(ctxCopyPath), keyEquivalent: "")
            copyLink.target = self
            menu.addItem(copyLink)

        case .webSearch(let target):
            let open=NSMenuItem(title:L("在 \(target.provider.name) 中搜索","Search \(target.provider.name)"),
                action:#selector(ctxActivateSelected),keyEquivalent:"")
            open.target=self
            menu.addItem(open)

        case .clipboard:
            let paste = NSMenuItem(title: AppSettings.shared.clipboardDirectPaste ? L("粘贴剪贴板记录", "Paste Clipboard Item") : L("复制剪贴板记录", "Copy Clipboard Item"),
                                   action: #selector(ctxActivateSelected), keyEquivalent: "")
            paste.target = self
            menu.addItem(paste)

        case .maintenance(let entry):
            let open = NSMenuItem(title: L("打开：\(entry.title)", "Open: \(entry.title)"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            open.target = self
            menu.addItem(open)

        case .windowAction(let action):
            let run = NSMenuItem(title: L("执行：\(action.title)", "Run: \(action.title)"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            run.target = self
            menu.addItem(run)

        case .file:
            let locate = NSMenuItem(title: L("在当前分区定位", "Reveal in Active Workspace"), action: #selector(ctxActivateSelected), keyEquivalent: "")
            locate.target = self
            menu.addItem(locate)

            let open = NSMenuItem(title: L("打开", "Open"), action: #selector(ctxOpenFile), keyEquivalent: "")
            open.target = self
            menu.addItem(open)

            let copyPath = NSMenuItem(title: L("复制路径 (Copy Path)", "Copy Path"), action: #selector(ctxCopyPath), keyEquivalent: "")
            copyPath.target = self
            menu.addItem(copyPath)

            let term = NSMenuItem(title: L("在终端中打开所在目录", "Open Enclosing Folder in Terminal"), action: #selector(ctxOpenTerminal), keyEquivalent: "")
            term.target = self
            menu.addItem(term)

            let finder = NSMenuItem(title: L("在访达中显示", "Reveal in Finder"), action: #selector(ctxRevealFinder), keyEquivalent: "")
            finder.target = self
            menu.addItem(finder)
        }
    }

    @objc private func ctxActivateSelected() {
        activateItem(at: contextMenuIndex, forceKill: false)
    }

    @objc private func ctxForceKillSelected() {
        activateItem(at: contextMenuIndex, forceKill: true)
    }

    @objc private func ctxRevealAppInFinderX() {
        guard contextMenuIndex >= 0 && contextMenuIndex < displayItems.count,
              case .app(let app) = displayItems[contextMenuIndex] else { return }
        orderOut(nil)
        onNavigateToURL?(app.url, false)
    }

    @objc private func ctxCopyPortEndpoint() {
        guard contextMenuIndex >= 0 && contextMenuIndex < displayItems.count,
              case .port(let port) = displayItems[contextMenuIndex] else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(port.endpointDisplay, forType: .string)
        flashStatus(L("已复制：\(port.endpointDisplay)", "Copied: \(port.endpointDisplay)"))
    }

    @objc private func ctxOpenFile() {
        guard contextMenuIndex >= 0 && contextMenuIndex < displayItems.count,
              let file = displayItems[contextMenuIndex].fileItem else { return }
        FileActions.open(
            [file],
            navigate: { url in
                orderOut(nil)
                onNavigateToURL?(url, true)
            },
            previewArchive: { archive in
                ArchivePreviewPanel.shared.present(archiveURL: archive.url, relativeTo: self)
            }
        )
    }

    @objc private func ctxCopyPath() {
        guard contextMenuIndex >= 0 && contextMenuIndex < displayItems.count else { return }
        switch displayItems[contextMenuIndex] {
        case .file(let file):
            if let message = FileActions.copyPaths([file.url]) { flashStatus(message) }
        case .directDirectory(let dir):
            if let message = FileActions.copyPaths([dir.url]) { flashStatus(message) }
        case .directURL(let target):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(target.url.absoluteString, forType: .string)
            flashStatus(L("已复制链接", "Copied URL"))
        default:
            break
        }
    }

    @objc private func ctxOpenTerminal() {
        guard contextMenuIndex >= 0 && contextMenuIndex < displayItems.count else { return }
        switch displayItems[contextMenuIndex] {
        case .file(let file):
            FileActions.openTerminal(for: file, fallback: file.url.deletingLastPathComponent())
        case .directDirectory(let dir):
            FileOperations.openInTerminal(directory: dir.url)
        default:
            break
        }
    }

    @objc private func ctxRevealFinder() {
        guard contextMenuIndex >= 0 && contextMenuIndex < displayItems.count else { return }
        switch displayItems[contextMenuIndex] {
        case .file(let file):
            FileActions.revealInFinder([file.url])
        case .directDirectory(let dir):
            FileActions.revealInFinder([dir.url])
        default:
            break
        }
    }
}

/// Display text for clipboard rows in Spotlight.
enum SpotlightClipboardPresentation {
    static func title(for item: ClipboardItem) -> String {
        if item.hasCustomTitle { return item.customTitle.trimmingCharacters(in: .whitespacesAndNewlines) }
        let collapsed = item.previewText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !collapsed.isEmpty { return String(collapsed.prefix(160)) }
        if let ocr = item.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
            return String(ocr.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ").prefix(160))
        }
        return item.kind.title
    }

    static func subtitle(for item: ClipboardItem) -> String {
        var parts = [item.kind.title, item.displayAppName, FileItem.formattedDate(item.createdAt)]
        if !item.categoryTag.isEmpty { parts.append("#" + item.categoryTag) }
        if item.isPinned { parts.insert(L("已置顶", "Pinned"), at: 0) }
        return parts.joined(separator: " · ")
    }
}


/// Quick Look sources for clipboard rows in Spotlight, mirroring the clipboard
/// drawer's Space preview: files preview in place, images use their stored
/// bitmap, and text-like items are written to a temporary preview file.
enum SpotlightClipboardPreviewFiles {
    static func previewURLs(for item: ClipboardItem) -> [URL] {
        switch item.kind {
        case .file:
            let existing = item.resolvedFileURLs().filter { FileManager.default.fileExists(atPath: $0.path) }
            if !existing.isEmpty { return existing }
            return write(for: item, text: item.resolvedFileURLs().map(\.path).joined(separator: "\n"), ext: "txt")
        case .image:
            if let path = item.filePath, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                return [URL(fileURLWithPath: path)]
            }
            if let data = item.resolvedData() {
                return write(for: item, data: data, ext: "png")
            }
            return []
        case .richText:
            if item.storageKind == .file, let path = item.filePath, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                return [URL(fileURLWithPath: path)]
            }
            if item.pasteboardType == .rtf, let data = item.resolvedData() {
                return write(for: item, data: data, ext: "rtf")
            }
            return write(for: item, text: item.resolvedPlainText(), ext: "txt")
        case .text, .link, .color:
            let text = item.resolvedPlainText()
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            let ext: String
            if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
               let data = trimmed.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) != nil {
                ext = "json"
            } else if trimmed.lowercased().hasPrefix("<!doctype html") || trimmed.lowercased().hasPrefix("<html") {
                ext = "html"
            } else if trimmed.hasPrefix("# ") || trimmed.hasPrefix("## ") {
                ext = "md"
            } else {
                ext = "txt"
            }
            return write(for: item, text: text, ext: ext)
        }
    }

    private static func write(for item: ClipboardItem, text: String, ext: String) -> [URL] {
        guard let data = text.data(using: .utf8) else { return [] }
        return write(for: item, data: data, ext: ext)
    }

    private static func write(for item: ClipboardItem, data: Data, ext: String) -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXClipboardPreview", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeID = item.contentID.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let fileURL = dir.appendingPathComponent("Clipboard-\(safeID.prefix(16)).\(ext)")
        do {
            try data.write(to: fileURL, options: .atomic)
            return [fileURL]
        } catch {
            return []
        }
    }
}

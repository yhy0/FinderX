import AppKit

// The route is independent of its position in the sidebar. Menu and panel
// shortcuts therefore remain valid when categories are added or reordered.
enum SettingsMaintenanceDestination { case cleanup, performance, agents }

enum SettingsRoute: String, CaseIterable {
    case general, appearance, files, archive, finderIntegration
    case search, clipboard, shelf, shortcuts
    case dock, hud, inputSource, presence
    case cleanup, developer, performance
    case permissions, advanced, about

    var title: String {
        switch self {
        case .general: return L("通用", "General")
        case .appearance: return L("外观", "Appearance")
        case .files: return L("文件浏览", "File Browsing")
        case .archive: return L("压缩与解压", "Archives")
        case .finderIntegration: return L("访达集成", "Finder Integration")
        case .search: return L("搜索与命令", "Search & Commands")
        case .clipboard: return L("剪贴板", "Clipboard")
        case .shelf: return L("文件暂存架", "File Shelf")
        case .shortcuts: return L("快捷键与启动", "Shortcuts & Launch")
        case .dock: return L("Dock 与窗口", "Dock & Windows")
        case .hud: return L("灵动岛", "Dynamic Island")
        case .inputSource: return L("输入法", "Input Source")
        case .presence: return L("设备感知", "Device Presence")
        case .cleanup: return L("空间清理", "Storage Cleanup")
        case .developer: return L("开发者索引优化", "Developer Index Guard")
        case .performance: return L("性能与风扇", "Performance & Fans")
        case .permissions: return L("权限与隐私", "Permissions & Privacy")
        case .advanced: return L("高级调试", "Advanced & Debug")
        case .about: return L("关于 Finder X", "About Finder X")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .files: return "folder"
        case .archive: return "doc.zipper"
        case .finderIntegration: return "macwindow"
        case .search: return "magnifyingglass"
        case .clipboard: return "doc.on.clipboard"
        case .shelf: return "tray"
        case .shortcuts: return "keyboard"
        case .dock: return "rectangle.split.2x1"
        case .hud: return "capsule"
        case .inputSource: return "character.textbox"
        case .presence: return "dot.radiowaves.left.and.right"
        case .cleanup: return "internaldrive"
        case .developer: return "hammer"
        case .performance: return "gauge"
        case .permissions: return "lock.shield"
        case .advanced: return "terminal"
        case .about: return "info.circle"
        }
    }

    static var groups: [(String, [SettingsRoute])] {
        [
            (L("基础", "Basics"), [.general, .appearance]),
            (L("文件管理", "Files"), [.files, .archive, .finderIntegration]),
            (L("效率工具", "Productivity"), [.search, .clipboard, .shelf, .shortcuts]),
            (L("系统增强", "System Enhancements"), [.dock, .hud, .inputSource, .presence]),
            (L("系统维护", "Maintenance"), [.cleanup, .developer, .performance]),
            (L("其他", "Other"), [.permissions, .advanced, .about])
        ]
    }

    var group: String { Self.groups.first { $0.1.contains(self) }?.0 ?? "" }

    var aliases: String {
        switch self {
        case .general: return "通用 自启动 login startup 菜单栏 language 语言"
        case .appearance: return "外观 appearance theme dark light glass 液态玻璃 主题 字体 font"
        case .files: return "file browsing 文件 列表 缩略图 文件夹"
        case .archive: return "archive zip unzip tar 7z rar 压缩 解压 密码本"
        case .finderIntegration: return "原生访达 Finder 文件选择器 右键 默认应用"
        case .search: return "搜索 聚焦 Spotlight Search command palette 命令面板"
        case .clipboard: return "clipboard 剪贴板 粘贴 历史"
        case .shelf: return "shelf 暂存架 水滴 液滴 截图 拖拽"
        case .shortcuts: return "keyboard hotkey shortcuts 快捷键 终端 编辑器"
        case .dock: return "dock 窗口 分屏 悬停 速览 genie minimize"
        case .hud: return "hud dynamic island 灵动岛 音量 亮度 媒体"
        case .inputSource: return "输入法 input source keyboard IME"
        case .presence: return "蓝牙 Bluetooth BLE iPhone Apple Watch RSSI 临场 锁屏 唤醒"
        case .cleanup: return "cleanup storage 空间 清理 旧下载 构建"
        case .developer: return "developer index Spotlight 索引 node_modules .git .claude .codex Go pip pnpm Docker cache 缓存"
        case .performance: return "CPU memory RAM fan 风扇 性能 温度 内存"
        case .permissions: return "privacy permissions 安全 权限 辅助功能 全磁盘访问 蓝牙"
        case .advanced: return "advanced debug log 日志 调试"
        case .about: return "about 更新 版本 update version"
        }
    }
}

struct SettingsSearchText {
    let title: String
    let detail: String
    let aliases: String

    /// A single normalized query is shared by every immutable search entry.
    /// Preserve locale-sensitive folding even if the host locale changes.
    struct PreparedQuery {
        fileprivate let normalized: String
        fileprivate let terms: [String]
        fileprivate let locale: Locale
    }

    private let normalizedTitle: String
    private let normalizedDetail: String
    private let normalizedAliases: String
    private let indexedLocale: Locale

    init(title: String, detail: String, aliases: String) {
        self.title = title
        self.detail = detail
        self.aliases = aliases
        let locale = Locale.current
        indexedLocale = locale
        normalizedTitle = Self.normalize(title, locale: locale)
        normalizedDetail = Self.normalize(detail, locale: locale)
        normalizedAliases = Self.normalize(aliases, locale: locale)
    }

    private static func normalize(_ value: String, locale: Locale) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
    }

    static func prepareQuery(_ query: String, locale: Locale = .current) -> PreparedQuery {
        let normalized = normalize(query, locale: locale).trimmingCharacters(in: .whitespacesAndNewlines)
        return PreparedQuery(normalized: normalized, terms: normalized.split(whereSeparator: \.isWhitespace).map(String.init),
                             locale: locale)
    }

    func score(for query: String) -> Int? {
        score(for: Self.prepareQuery(query))
    }

    func score(for prepared: PreparedQuery) -> Int? {
        let q = prepared.normalized
        let terms = prepared.terms
        guard !terms.isEmpty else { return nil }
        let sameLocale = indexedLocale == prepared.locale
        let t = sameLocale ? normalizedTitle : Self.normalize(title, locale: prepared.locale)
        let d = sameLocale ? normalizedDetail : Self.normalize(detail, locale: prepared.locale)
        let a = sameLocale ? normalizedAliases : Self.normalize(aliases, locale: prepared.locale)
        guard terms.allSatisfy({ t.contains($0) || a.contains($0) || d.contains($0) }) else { return nil }
        if t == q { return 100 }
        if t.hasPrefix(q) { return 85 }
        if t.contains(q) { return 75 }
        if terms.allSatisfy({ t.contains($0) }) { return 65 }
        if terms.allSatisfy({ a.contains($0) }) { return 50 }
        return 30
    }
}

@MainActor
private final class SettingsSearchHighlight: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Keep the symbol outside NSTableCellView.imageView's native source-list
/// sizing machinery: AppKit may otherwise enlarge some SF Symbols to their
/// intrinsic optical box even when the table cell has fixed constraints.
@MainActor
private final class SettingsSidebarItemCell: NSTableCellView {
    let routeIcon = NSImageView()
}

/// Settings is a content-heavy workspace, not a single floating control.
/// The sidebar and sliding capsule supply the navigation glass; a single
/// composited, behind-window material gives the detail plane depth without
/// refracting text through a second large, opaque-white glass surface.
@MainActor
private final class SettingsDetailBackdrop: NSView {
    private let effect = NSVisualEffectView()
    private let veil = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)
        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor),
            effect.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        effect.wantsLayer = true
        effect.layer?.addSublayer(veil)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)),
                                               name: .appSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
                                               name: .appEffectiveAppearanceDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        syncMaterial()
    }

    required init?(coder: NSCoder) { nil }
    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        veil.frame = effect.bounds
        CATransaction.commit()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncMaterial()
    }

    @objc private func settingsChanged(_ note: Notification) {
        if note.affectsSettingsDomain(.appearance) { syncMaterial() }
    }
    @objc private func displayChanged() { syncMaterial() }

    private func syncMaterial() {
        let material = AppSettings.shared.backgroundMaterial
        let clarity = AppSettings.shared.glassTranslucency
        let opaque = material == .solid || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            // Match the native sidebar's backdrop palette for Liquid Glass,
            // with a controlled, readable content tint that tracks the user's
            // existing clarity setting. Solid and accessibility modes stay solid.
            effect.material = material == .liquidGlass ? .sidebar : .underWindowBackground
            effect.isHidden = opaque
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer?.backgroundColor = opaque ? NSColor.windowBackgroundColor.cgColor : nil
            let tint = dark ? NSColor.windowBackgroundColor : NSColor.white
            let alpha = dark ? 0.14 + (1 - clarity) * 0.24 : 0.20 + (1 - clarity) * 0.32
            veil.backgroundColor = opaque ? NSColor.clear.cgColor : tint.withAlphaComponent(alpha).cgColor
            CATransaction.commit()
        }
    }
}

@MainActor
final class SettingsNavigationController: NSSplitViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let sidebarWidth: CGFloat = 224
    static let minimumSidebarWidth: CGFloat = 204
    static let maximumSidebarWidth: CGFloat = 264
    static let pageHorizontalInset: CGFloat = 26
    static let initialSize = NSSize(width: 900, height: 680)
    static let minimumSize = NSSize(width: 780, height: 520)

    private struct Page {
        let scroll: NSScrollView
        let stack: NSStackView
    }
    private struct SidebarItem {
        let title: String
        let route: SettingsRoute?
    }
    private struct SearchEntry {
        let route: SettingsRoute
        let text: SettingsSearchText
        let target: NSView?
        let section: String?
        var disclosure: SettingsDisclosureView? = nil
    }

    private let sidebarVC = NSViewController()
    private let detailVC = NSViewController()
    private let backdrop = SettingsDetailBackdrop()
    private let sidebarTable = NSTableView()
    private var sidebarSelectionCapsule: TableSelectionCapsuleController?
    private let searchField = NSSearchField()
    private let resultsTable = NSTableView()
    private let resultsScroll = GlassScrollView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let emptySearchHost = NSView()
    private let body = NSView()
    private var pages: [SettingsRoute: Page] = [:]
    private var rows: [SidebarItem] = []
    private var entries: [SearchEntry] = []
    private var explicitEntries: [SearchEntry] = []
    private var results: [SearchEntry] = []
    private var resultEntryIndexes: [Int] = []
    private var presented: NSView?
    private var presentedConstraints: [NSLayoutConstraint] = []
    private var highlight: NSView?
    private var changingSelection = false
    private var didConfigureSplit = false
    private(set) var selectedRoute: SettingsRoute = .general
    private(set) var isSearching = false
    var onRouteVisibility: ((SettingsRoute, Bool) -> Void)?
    var onTitleChanged: ((String, String) -> Void)?
    var searchResultTitles: [String] { results.map { $0.text.title } }
    var searchResultRoutes: [SettingsRoute] { results.map(\.route) }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureSplitHierarchyIfNeeded()
    }

    private func configureSplitHierarchyIfNeeded() {
        guard !didConfigureSplit else { return }
        didConfigureSplit = true

        sidebarVC.view = NSView()
        detailVC.view = NSView()

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = Self.minimumSidebarWidth
        sidebarItem.maximumThickness = Self.maximumSidebarWidth
        sidebarItem.canCollapse = false
        sidebarItem.holdingPriority = .defaultHigh

        let detailItem = WindowChromeHelper.makeContentSplitItem(
            viewController: detailVC,
            minimumThickness: Self.minimumSize.width - Self.sidebarWidth
        )

        addSplitViewItem(sidebarItem)
        addSplitViewItem(detailItem)

        setupSidebar()
        setupDetail()
        setupResults()
    }

    func setInitialSidebarWidth() {
        splitView.setPosition(Self.sidebarWidth, ofDividerAt: 0)
    }

    private func configureTable(_ table: NSTableView, name: String, style: NSTableView.Style) {
        table.style = style
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.usesAlternatingRowBackgroundColors = false
        table.setAccessibilityLabel(name)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("content"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
    }

    private func configureScroll(_ scroll: NSScrollView) {
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setupSidebar() {
        rows = SettingsRoute.groups.flatMap { group, routes in
            [SidebarItem(title: group, route: nil)] + routes.map { SidebarItem(title: $0.title, route: $0) }
        }
        searchField.placeholderString = L("搜索设置", "Search Settings")
        searchField.setAccessibilityLabel(L("搜索所有设置", "Search all settings"))
        searchField.sendsSearchStringImmediately = true
        searchField.controlSize = .regular
        searchField.bezelStyle = .roundedBezel
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldAction)
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let scroll = GlassScrollView()
        configureScroll(scroll)
        scroll.automaticallyAdjustsContentInsets = false
        // Source-list selection on modern AppKit is drawn independently
        // of NSTableRowView.drawSelection; it covered the sliding glass
        // capsule with a bright blue rectangle and hid the blue symbol.
        // Use the same native table/navigation semantics, but own the fill.
        configureTable(sidebarTable, name: L("设置分类", "Settings categories"), style: .plain)
        sidebarTable.selectionHighlightStyle = .none
        sidebarTable.floatsGroupRows = false
        sidebarSelectionCapsule = TableSelectionCapsuleController(
            tableView: sidebarTable,
            cornerRadius: 11,
            insets: NSEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)
        )
        sidebarSelectionCapsule?.capsule.setTintColor(.controlAccentColor)
        scroll.documentView = sidebarTable

        let container = sidebarVC.view
        container.addSubview(searchField)
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 6),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 7),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -7),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }

    private func setupDetail() {
        // One continuous translucent reading plane under the unified toolbar;
        // the controls and sliding navigation capsule provide foreground depth.
        let root = detailVC.view
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(backdrop)
        root.addSubview(body)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            body.topAnchor.constraint(equalTo: root.topAnchor),
            body.leadingAnchor.constraint(equalTo: root.safeAreaLayoutGuide.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: root.safeAreaLayoutGuide.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    private func setupResults() {
        configureScroll(resultsScroll)
        resultsScroll.automaticallyAdjustsContentInsets = true
        configureTable(resultsTable, name: L("设置搜索结果", "Settings search results"), style: .inset)
        resultsTable.target = self
        resultsTable.action = #selector(openClickedResult)
        resultsScroll.documentView = resultsTable
        emptyLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        SettingsUI.configureWrappingLabel(emptyLabel)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptySearchHost.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: emptySearchHost.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: emptySearchHost.safeAreaLayoutGuide.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: emptySearchHost.leadingAnchor, constant: 28),
            emptyLabel.trailingAnchor.constraint(equalTo: emptySearchHost.trailingAnchor, constant: -28)
        ])
    }

    // All panels share one width-constrained document layout, rather than a
    // separate glass window and intrinsic size for each page.
    func addPage(_ route: SettingsRoute) -> NSStackView {
        let scroll = GlassScrollView()
        configureScroll(scroll)
        // Automatically inset top content below the unified Liquid Glass titlebar
        // while allowing scrolled content to glide smoothly underneath.
        scroll.automaticallyAdjustsContentInsets = true
        let document = FlippedDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(
            top: 14,
            left: Self.pageHorizontalInset,
            bottom: 28,
            right: Self.pageHorizontalInset
        )
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor)
        ])
        pages[route] = Page(scroll: scroll, stack: stack)
        return stack
    }

    func scroll(for route: SettingsRoute) -> NSScrollView? { pages[route]?.scroll }

    func registerSearchAnchor(_ route: SettingsRoute, title: String, detail: String = "", aliases: String = "", target: NSView) {
        explicitEntries.append(SearchEntry(route: route, text: .init(title: title, detail: detail, aliases: aliases), target: target, section: nil))
    }

    func finishSetup() {
        _ = view
        for page in pages.values {
            SettingsUI.applySectionSpacing(to: page.stack)
        }
        buildSearchIndex()
        selectPage(.general, animated: false)
    }

    private func mount(_ next: NSView, animated: Bool, direction: Int = 0) {
        guard presented !== next else { return }
        highlight?.removeFromSuperview(); highlight = nil
        presented?.layer?.removeAnimation(forKey: "finderx.settings.pageSlide")
        presented?.layer?.removeAnimation(forKey: "finderx.settings.pageFade")
        NSLayoutConstraint.deactivate(presentedConstraints)
        presented?.removeFromSuperview()
        next.wantsLayer = true
        next.alphaValue = 1
        next.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(next)
        presentedConstraints = [
            next.topAnchor.constraint(equalTo: body.topAnchor),
            next.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            next.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            next.trailingAnchor.constraint(equalTo: body.trailingAnchor)
        ]
        NSLayoutConstraint.activate(presentedConstraints)
        presented = next
        if animated, view.window?.isVisible == true,
           !FinderMotion.shouldReduceMotion,
           let layer = next.layer {
            layer.removeAnimation(forKey: "finderx.settings.pageSlide")
            layer.removeAnimation(forKey: "finderx.settings.pageFade")
            let travelY: CGFloat = direction == 0 ? -6.0 : (direction > 0 ? -10.0 : 10.0)
            let slide = FinderMotion.makeSpring(
                keyPath: "transform.translation.y",
                preset: .snappy,
                from: travelY,
                to: 0.0
            )
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.68
            fade.toValue = 1.0
            fade.duration = FinderMotion.Duration.quick
            fade.timingFunction = FinderMotion.Timing.easeOut
            layer.add(slide, forKey: "finderx.settings.pageSlide")
            layer.add(fade, forKey: "finderx.settings.pageFade")
        }
    }

    func selectPage(_ route: SettingsRoute, animated: Bool = true, target: NSView? = nil) {
        guard let page = pages[route] else { return }
        let previousIndex = rows.firstIndex(where: { $0.route == selectedRoute })
        let targetIndex = rows.firstIndex(where: { $0.route == route })
        let direction: Int
        if let prev = previousIndex, let next = targetIndex, prev != next {
            direction = next > prev ? 1 : -1
        } else {
            direction = 0
        }
        if presented !== page.scroll && !isSearching {
            cancelShortcutRecording()
            onRouteVisibility?(selectedRoute, false)
        }
        if presented !== page.scroll || isSearching { view.window?.makeFirstResponder(nil) }
        searchField.stringValue = ""
        isSearching = false
        selectedRoute = route
        onTitleChanged?(route.group, route.title)
        if let index = targetIndex {
            changingSelection = true
            sidebarTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            if let clipHeight = sidebarTable.enclosingScrollView?.contentView.bounds.height, clipHeight > 0 {
                sidebarTable.scrollRowToVisible(index <= 1 ? 0 : index)
            }
            changingSelection = false
            sidebarSelectionCapsule?.sync(toRow: index, animated: animated)
            if let previousIndex { refreshSidebarForeground(row: previousIndex) }
            refreshSidebarForeground(row: index)
        }
        let needsActivation = presented !== page.scroll
        mount(page.scroll, animated: animated, direction: direction)
        if needsActivation { onRouteVisibility?(route, true) }
        if let target { reveal(target, in: page) }
    }

    func focusSearch() { view.window?.makeFirstResponder(searchField); searchField.selectText(nil) }

    func cancelShortcutRecording() {
        func cancel(_ node: NSView) {
            if let recorder = node as? ClipboardShortcutRecorderButton { recorder.cancelRecording() }
            else { node.subviews.forEach(cancel) }
        }
        if let presented { cancel(presented) }
    }
    func deactivateCurrentPage() {
        cancelShortcutRecording()
        if !isSearching { onRouteVisibility?(selectedRoute, false) }
    }
    func activateCurrentPage() { if !isSearching { onRouteVisibility?(selectedRoute, true) } }

    private func reveal(_ target: NSView, in page: Page) {
        view.layoutSubtreeIfNeeded()
        guard let doc = page.scroll.documentView, target.isDescendant(of: doc) else { return }
        let rect = target.convert(target.bounds, to: doc)
        doc.scrollToVisible(rect.insetBy(dx: -5, dy: -24))
        highlight?.removeFromSuperview()
        let outline = SettingsSearchHighlight(frame: rect.insetBy(dx: -5, dy: -4))
        outline.wantsLayer = true
        outline.layer?.cornerRadius = LiquidGlassTokens.Radius.small + 2
        outline.layer?.cornerCurve = .continuous
        outline.layer?.borderWidth = 1.5
        outline.layer?.borderColor = NSColor.controlAccentColor.cgColor
        doc.addSubview(outline, positioned: .above, relativeTo: nil)
        highlight = outline
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self, weak outline] in
            outline?.removeFromSuperview()
            if self?.highlight === outline { self?.highlight = nil }
        }
    }

    private func buildSearchIndex() {
        resultEntryIndexes.removeAll()
        entries = explicitEntries
        for route in SettingsRoute.allCases {
            guard let page = pages[route] else { continue }
            var section: String?
            func visit(_ node: NSView, disclosure: SettingsDisclosureView? = nil) {
                if let detail = node as? SettingsDisclosureView {
                    entries.append(SearchEntry(route: route, text: .init(title: detail.heading, detail: "", aliases: ""), target: detail, section: section, disclosure: detail))
                    visit(detail.content, disclosure: detail)
                    return
                }
                if let header = node as? SettingsSectionLabel {
                    section = header.stringValue
                    entries.append(SearchEntry(route: route, text: .init(title: header.stringValue, detail: "", aliases: ""), target: header, section: nil, disclosure: disclosure))
                } else if let row = node as? SettingsPreferenceRow {
                    entries.append(SearchEntry(route: route, text: .init(title: row.searchTitle, detail: row.searchDetail, aliases: row.searchAliases), target: row, section: section, disclosure: disclosure))
                    return // no dynamic status, app names, device IDs, or paths
                } else if let about = node as? AboutSettingsView {
                    func visitAbout(_ view: NSView) {
                        if let button = view as? NSButton, !button.title.isEmpty, !button.isHidden {
                            entries.append(SearchEntry(route: route, text: .init(title: button.title, detail: "", aliases: ""), target: button, section: nil))
                        } else if !(view is NSScrollView) {
                            for child in view.subviews { visitAbout(child) }
                        }
                    }
                    visitAbout(about)
                    return
                } else if node is ArchiveOptionsView {
                    // Checkboxes/pickers in the original archive controls are
                    // not made with SettingsUI; expose their static labels.
                    for child in node.subviews {
                        if let checkbox = child as? NSButton {
                            entries.append(SearchEntry(route: route, text: .init(title: checkbox.title, detail: "", aliases: ""), target: checkbox, section: section))
                        } else {
                            for label in child.subviews.compactMap({ $0 as? NSTextField }) {
                                entries.append(SearchEntry(route: route, text: .init(title: label.stringValue, detail: "", aliases: ""), target: child, section: section))
                            }
                        }
                    }
                    return
                }
                for child in node.subviews { visit(child, disclosure: disclosure) }
            }
            visit(page.stack)
            entries.append(SearchEntry(route: route, text: .init(title: route.title, detail: route.group, aliases: route.aliases), target: nil, section: nil))
        }
    }

    func search(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if searchField.stringValue != query { searchField.stringValue = query }
        if trimmed.isEmpty {
            if isSearching { selectPage(selectedRoute, animated: false) }
            return
        }
        if !isSearching {
            cancelShortcutRecording()
            onRouteVisibility?(selectedRoute, false)
            changingSelection = true
            sidebarTable.deselectAll(nil)
            changingSelection = false
            sidebarSelectionCapsule?.sync(toRow: -1, animated: true)
            if let index = rows.firstIndex(where: { $0.route == selectedRoute }) { refreshSidebarForeground(row: index) }
        }
        isSearching = true
        let prepared = SettingsSearchText.prepareQuery(trimmed)
        let matches = entries.enumerated().compactMap { index, entry -> (Int, Int, SearchEntry)? in
            guard let score = entry.text.score(for: prepared) else { return nil }
            return (score, index, entry)
        }
        let specificRoutes = Set(matches.filter { $0.2.target != nil }.map { $0.2.route })
        let ranked = matches.filter { score, _, entry in
            // Keep exact category matches, but prefer concrete preference
            // results over duplicate broad aliases (e.g. node_modules).
            entry.target != nil || score >= 75 || !specificRoutes.contains(entry.route)
        }.sorted { a, b in a.0 == b.0 ? a.1 < b.1 : a.0 > b.0 }
        let newIndexes = ranked.map { $0.1 }
        let changed = resultEntryIndexes != newIndexes || resultsTable.numberOfRows != ranked.count
        resultEntryIndexes = newIndexes
        results = ranked.map { $0.2 }
        onTitleChanged?(
            L("所有设置 · \(results.count) 项匹配", "All Settings · \(results.count) matches"),
            L("搜索结果", "Search Results")
        )
        if changed { resultsTable.reloadData() }
        resultsTable.deselectAll(nil)
        if results.isEmpty {
            let message = L("没有找到匹配的设置。试试功能名称或更短的关键词。", "No matching settings. Try a feature name or a shorter keyword.")
            if emptyLabel.stringValue != message { emptyLabel.stringValue = message }
            mount(emptySearchHost, animated: false)
        } else {
            mount(resultsScroll, animated: false)
            resultsTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            resultsTable.scrollRowToVisible(0)
        }
    }

    func selectSearchResult(at index: Int) {
        guard isSearching, results.indices.contains(index) else { return }
        let entry = results[index]
        entry.disclosure?.setExpanded(true)
        selectPage(entry.route, target: entry.target)
    }

    @objc private func openClickedResult() {
        let index = resultsTable.clickedRow
        if index >= 0 { selectSearchResult(at: index) }
    }

    @objc private func searchFieldAction() {
        if searchField.stringValue.isEmpty { search("") }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSSearchField === searchField else { return }
        search(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)), isSearching, !results.isEmpty {
            selectSearchResult(at: max(0, resultsTable.selectedRow))
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)), isSearching {
            search(""); focusSearch(); return true
        }
        if isSearching, !results.isEmpty,
           commandSelector == #selector(NSResponder.moveDown(_:)) || commandSelector == #selector(NSResponder.moveUp(_:)) {
            let delta = commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let index = min(results.count - 1, max(0, resultsTable.selectedRow + delta))
            resultsTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            resultsTable.scrollRowToVisible(index)
            return true
        }
        return false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { tableView === sidebarTable ? rows.count : results.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        tableView === sidebarTable && rows.indices.contains(row) && rows[row].route == nil
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        tableView !== sidebarTable || (rows.indices.contains(row) && rows[row].route != nil)
    }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if tableView === sidebarTable {
            return rows[row].route == nil ? (row == 0 ? 22 : 29) : 29
        }
        return 52
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard tableView === sidebarTable else { return nil }
        return tableView.reusableRowView(GlassSelectionRowView())
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !changingSelection, notification.object as? NSTableView === sidebarTable,
              rows.indices.contains(sidebarTable.selectedRow),
              let route = rows[sidebarTable.selectedRow].route else { return }
        selectPage(route)
    }

    private func refreshSidebarForeground(row: Int) {
        guard let cell = sidebarTable.view(atColumn: 0, row: row, makeIfNecessary: false) as? SettingsSidebarItemCell else { return }
        styleSidebarForeground(cell, selected: sidebarTable.selectedRow == row)
    }

    private func styleSidebarForeground(_ cell: SettingsSidebarItemCell, selected: Bool) {
        cell.textField?.textColor = .labelColor
        cell.textField?.font = .systemFont(ofSize: NSFont.systemFontSize, weight: selected ? .semibold : .regular)
        cell.routeIcon.contentTintColor = selected ? .labelColor : .controlAccentColor
    }

    private func routeImage(_ route: SettingsRoute) -> NSImage? {
        NSImage(systemSymbolName: route.symbol, accessibilityDescription: route.title)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === sidebarTable {
            let item = rows[row]
            if let route = item.route {
                // Match SidebarViewController's native macOS source-list cell: crisp SF Symbol + label.
                let id = NSUserInterfaceItemIdentifier("SettingsSidebarItem")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SettingsSidebarItemCell) ?? {
                    let v = SettingsSidebarItemCell()
                    v.identifier = id
                    let iv = v.routeIcon
                    iv.imageScaling = .scaleProportionallyDown
                    iv.setContentCompressionResistancePriority(.required, for: .horizontal)
                    iv.translatesAutoresizingMaskIntoConstraints = false
                    let title = NSTextField(labelWithString: "")
                    title.font = .systemFont(ofSize: NSFont.systemFontSize)
                    title.translatesAutoresizingMaskIntoConstraints = false
                    SettingsUI.configureTruncatingLabel(title)
                    v.addSubview(iv)
                    v.addSubview(title)
                    v.textField = title
                    iv.setAccessibilityElement(false)
                    NSLayoutConstraint.activate([
                        iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 13),
                        iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                        iv.widthAnchor.constraint(equalToConstant: 17),
                        iv.heightAnchor.constraint(equalToConstant: 17),
                        title.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 9),
                        title.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12),
                        title.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                    ])
                    return v
                }()
                cell.textField?.stringValue = item.title
                cell.textField?.toolTip = item.title
                cell.routeIcon.image = routeImage(route)
                styleSidebarForeground(cell, selected: sidebarTable.selectedRow == row)
                return cell
            } else {
                let id = NSUserInterfaceItemIdentifier("SettingsSidebarGroup")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let v = NSTableCellView()
                    v.identifier = id
                    let title = NSTextField(labelWithString: "")
                    title.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
                    title.textColor = LiquidGlassTokens.readableSecondaryText
                    title.translatesAutoresizingMaskIntoConstraints = false
                    SettingsUI.configureTruncatingLabel(title)
                    v.addSubview(title)
                    v.textField = title
                    NSLayoutConstraint.activate([
                        title.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
                        title.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12),
                        title.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -4)
                    ])
                    return v
                }()
                cell.textField?.stringValue = item.title
                cell.textField?.toolTip = item.title
                return cell
            }
        } else {
            let entry = results[row]
            let cell = NSTableCellView()
            let icon = NSImageView(image: routeImage(entry.route) ?? NSImage())
            icon.imageScaling = .scaleProportionallyDown
            icon.contentTintColor = .controlAccentColor
            icon.translatesAutoresizingMaskIntoConstraints = false

            let title = NSTextField(labelWithString: entry.text.title)
            title.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
            title.toolTip = entry.text.title
            title.translatesAutoresizingMaskIntoConstraints = false
            SettingsUI.configureTruncatingLabel(title)

            let subtitle = NSTextField(labelWithString: [entry.route.group, entry.route.title, entry.section].compactMap { $0 }.joined(separator: " › "))
            subtitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            subtitle.textColor = LiquidGlassTokens.readableSecondaryText
            subtitle.translatesAutoresizingMaskIntoConstraints = false
            SettingsUI.configureTruncatingLabel(subtitle)

            let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
            chevron.translatesAutoresizingMaskIntoConstraints = false
            chevron.contentTintColor = .tertiaryLabelColor

            cell.addSubview(icon)
            cell.addSubview(title)
            cell.addSubview(subtitle)
            cell.addSubview(chevron)
            cell.imageView = icon
            cell.textField = title

            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 19),
                icon.heightAnchor.constraint(equalToConstant: 18),
                chevron.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
                chevron.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                chevron.widthAnchor.constraint(equalToConstant: 9),
                chevron.heightAnchor.constraint(equalToConstant: 12),
                title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
                title.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -12),
                title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 9),
                subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                subtitle.trailingAnchor.constraint(equalTo: title.trailingAnchor),
                subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3)
            ])
            return cell
        }
    }
}

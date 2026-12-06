import AppKit
import Foundation
import QuartzCore

// MARK: - Squarified Treemap View (Interactive CoreGraphics Visualization)

@MainActor
final class SpaceTreemapView: NSView {
    private struct Tile {
        let entry: DirectorySpaceReport.Entry
        let rect: NSRect
        let color: NSColor
    }

    private var entries: [DirectorySpaceReport.Entry] = []
    private var tiles: [Tile] = []
    private var selectedURLs: Set<URL> = []
    var scanningStatusText: String? { didSet { if oldValue != scanningStatusText { needsDisplay = true } } }
    private var hoveredIndex: Int? {
        didSet { if oldValue != hoveredIndex { needsDisplay = true } }
    }
    private var trackingAreaRef: NSTrackingArea?

    var onSelect: (([DirectorySpaceReport.Entry]) -> Void)?
    var onDoubleClick: ((DirectorySpaceReport.Entry) -> Void)?
    var onContextMenu: ((DirectorySpaceReport.Entry) -> NSMenu?)?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
    }

    required init?(coder: NSCoder) { nil }

    func update(entries: [DirectorySpaceReport.Entry], selectedURLs: Set<URL>) {
        self.entries = entries.filter { ($0.bytes ?? 0) > 0 }
        self.selectedURLs = selectedURLs
        recomputeTiles()
        needsDisplay = true
    }

    func updateSelection(_ urls: Set<URL>) {
        guard urls != selectedURLs else { return }
        selectedURLs = urls
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        recomputeTiles()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = tiles.firstIndex { $0.rect.contains(pt) }
        hoveredIndex = idx
        if let idx {
            let e = tiles[idx].entry
            toolTip = "\(e.url.lastPathComponent) · \(e.measuredSize)\n\(e.url.path)"
        } else {
            toolTip = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = tiles.firstIndex(where: { $0.rect.contains(pt) }) else {
            selectedURLs = []
            onSelect?([])
            needsDisplay = true
            return
        }
        let entry = tiles[idx].entry
        if event.clickCount == 2 {
            onDoubleClick?(entry)
            return
        }
        selectedURLs = [entry.url.standardizedFileURL]
        onSelect?([entry])
        needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = tiles.firstIndex(where: { $0.rect.contains(pt) }) else { return nil }
        let entry = tiles[idx].entry
        if !selectedURLs.contains(entry.url.standardizedFileURL) {
            selectedURLs = [entry.url.standardizedFileURL]
            onSelect?([entry])
            needsDisplay = true
        }
        return onContextMenu?(entry)
    }

    private func recomputeTiles() {
        tiles.removeAll()
        let insetBounds = bounds.insetBy(dx: 4, dy: 4)
        guard insetBounds.width > 12, insetBounds.height > 12, !entries.isEmpty else { return }

        // Cap visible tiles for legibility; group tail into largest 48 items
        let visible = Array(entries.prefix(48))
        let total = Double(visible.reduce(Int64(0)) { $0 + max(0, $1.bytes ?? 0) })
        guard total > 0 else { return }

        let totalArea = Double(insetBounds.width * insetBounds.height)
        let areas = visible.map { Double(max(1, $0.bytes ?? 1)) / total * totalArea }
        var rects: [(DirectorySpaceReport.Entry, NSRect)] = []
        squarify(items: Array(zip(visible, areas)), rect: insetBounds, out: &rects)

        tiles = rects.map { entry, rect in
            Tile(entry: entry, rect: rect, color: Self.tileColor(for: entry))
        }
    }

    private func squarify(
        items: [(DirectorySpaceReport.Entry, Double)],
        rect: NSRect,
        out: inout [(DirectorySpaceReport.Entry, NSRect)]
    ) {
        guard !items.isEmpty, rect.width > 0.5, rect.height > 0.5 else { return }
        if items.count == 1 {
            out.append((items[0].0, rect))
            return
        }

        let shortSide = Double(min(rect.width, rect.height))
        var row: [(DirectorySpaceReport.Entry, Double)] = [items[0]]
        var rowArea = items[0].1
        var index = 1

        func worstAspect(_ areas: [Double], sum: Double, side: Double) -> Double {
            guard side > 0, sum > 0 else { return .infinity }
            let s2 = side * side
            let sum2 = sum * sum
            var maxRatio = 0.0
            for a in areas where a > 0 {
                let r1 = (s2 * a) / sum2
                let r2 = sum2 / (s2 * a)
                maxRatio = max(maxRatio, max(r1, r2))
            }
            return maxRatio
        }

        while index < items.count {
            let next = items[index]
            let currentWorst = worstAspect(row.map(\.1), sum: rowArea, side: shortSide)
            let candidateWorst = worstAspect(row.map(\.1) + [next.1], sum: rowArea + next.1, side: shortSide)
            if candidateWorst <= currentWorst {
                row.append(next)
                rowArea += next.1
                index += 1
            } else {
                break
            }
        }

        let horizontalSplit = rect.width >= rect.height
        let stripThickness = CGFloat(rowArea / max(1, Double(horizontalSplit ? rect.height : rect.width)))

        var cursor: CGFloat = horizontalSplit ? rect.minY : rect.minX
        for (entry, area) in row {
            let length = stripThickness > 0 ? CGFloat(area / Double(stripThickness)) : 0
            let tileRect: NSRect
            if horizontalSplit {
                tileRect = NSRect(x: rect.minX, y: cursor, width: min(stripThickness, rect.width), height: length)
            } else {
                tileRect = NSRect(x: cursor, y: rect.minY, width: length, height: min(stripThickness, rect.height))
            }
            out.append((entry, tileRect))
            cursor += length
        }

        let remaining: NSRect
        if horizontalSplit {
            let used = min(stripThickness, rect.width)
            remaining = NSRect(x: rect.minX + used, y: rect.minY, width: max(0, rect.width - used), height: rect.height)
        } else {
            let used = min(stripThickness, rect.height)
            remaining = NSRect(x: rect.minX, y: rect.minY + used, width: rect.width, height: max(0, rect.height - used))
        }

        if index < items.count {
            squarify(items: Array(items[index...]), rect: remaining, out: &out)
        }
    }

    private static func tileColor(for entry: DirectorySpaceReport.Entry) -> NSColor {
        if entry.isDirectory && !entry.isPackage {
            return NSColor.systemBlue
        }
        let ext = entry.url.pathExtension.lowercased()
        if ["mp4", "mov", "mkv", "avi", "webm", "m4v"].contains(ext) { return .systemPurple }
        if ["png", "jpg", "jpeg", "heic", "webp", "gif", "psd", "raw", "dng", "tiff"].contains(ext) { return .systemPink }
        if ["mp3", "wav", "flac", "aac", "m4a", "ogg"].contains(ext) { return .systemOrange }
        if ["zip", "tar", "gz", "7z", "rar", "dmg", "pkg", "iso", "xz"].contains(ext) { return .systemYellow }
        if ["swift", "ts", "tsx", "js", "py", "rs", "go", "c", "cpp", "java", "kt", "json", "md"].contains(ext) { return .systemTeal }
        if entry.isPackage { return .systemIndigo }
        return .systemGray
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bg = NSColor.labelColor.withAlphaComponent(isDark ? 0.05 : 0.035)
        bg.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()

        if tiles.isEmpty {
            let text = scanningStatusText ?? L("暂无可视化数据", "No size data to visualize")
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineSpacing = 4
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: para
            ]
            let bounding = (text as NSString).boundingRect(
                with: NSSize(width: max(120, bounds.width - 32), height: 120),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            let drawRect = NSRect(
                x: (bounds.width - bounding.width) / 2,
                y: (bounds.height - bounding.height) / 2,
                width: bounding.width,
                height: bounding.height
            )
            (text as NSString).draw(in: drawRect, withAttributes: attrs)
            return
        }

        for (index, tile) in tiles.enumerated() {
            let drawn = tile.rect.insetBy(dx: 2, dy: 2)
            guard drawn.width > 1, drawn.height > 1 else { continue }
            let isSelected = selectedURLs.contains(tile.entry.url.standardizedFileURL)
            let isHovered = hoveredIndex == index

            let baseAlpha: CGFloat
            if isSelected {
                baseAlpha = isDark ? 0.62 : 0.50
            } else if isHovered {
                baseAlpha = isDark ? 0.44 : 0.34
            } else {
                baseAlpha = isDark ? 0.28 : 0.20
            }

            let radius: CGFloat = min(6, min(drawn.width, drawn.height) * 0.25)
            let path = NSBezierPath(roundedRect: drawn, xRadius: radius, yRadius: radius)
            tile.color.withAlphaComponent(baseAlpha).setFill()
            path.fill()

            if isSelected {
                NSColor.controlAccentColor.setStroke()
                path.lineWidth = 2.0
                path.stroke()
            } else {
                tile.color.withAlphaComponent(isDark ? 0.55 : 0.45).setStroke()
                path.lineWidth = 0.75
                path.stroke()
            }

            // Draw name + size labels if tile is large enough
            if drawn.width >= 54 && drawn.height >= 26 {
                let textRect = drawn.insetBy(dx: 6, dy: 5)
                let titlePara = NSMutableParagraphStyle()
                titlePara.lineBreakMode = .byTruncatingTail
                let nameAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: titlePara
                ]
                let name = tile.entry.url.lastPathComponent as NSString
                name.draw(in: NSRect(x: textRect.minX, y: textRect.minY, width: textRect.width, height: 15), withAttributes: nameAttrs)

                if drawn.height >= 40 {
                    let sizeAttrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: titlePara
                    ]
                    let sizeStr = tile.entry.measuredSize as NSString
                    sizeStr.draw(in: NSRect(x: textRect.minX, y: textRect.minY + 16, width: textRect.width, height: 14), withAttributes: sizeAttrs)
                }
            }
        }
    }
}

// MARK: - Stat Card View (Spacedrive HeroStats Inspired)

private final class SpaceStatCardView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "—")
    private let subtitleLabel = NSTextField(labelWithString: "")

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .semibold)
        valueLabel.textColor = .labelColor
        valueLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = .systemFont(ofSize: 10.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [titleLabel, valueLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    func update(title: String? = nil, value: String, subtitle: String, accentColor: NSColor? = nil) {
        if let title { titleLabel.stringValue = title }
        valueLabel.stringValue = value
        valueLabel.textColor = accentColor ?? .labelColor
        subtitleLabel.stringValue = subtitle
        subtitleLabel.toolTip = subtitle
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.42 : 0.65).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        }
    }
}

final class SpaceRoundedCardView: NSView {
    private let cornerRadius: CGFloat
    private let showsBorder: Bool

    init(cornerRadius: CGFloat = 10, showsBorder: Bool = true) {
        self.cornerRadius = cornerRadius
        self.showsBorder = showsBorder
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.borderWidth = showsBorder ? 1 : 0
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.30 : 0.45).cgColor
            if showsBorder {
                layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
            }
        }
    }
}

// MARK: - Custom Table for Keyboard & Context Menu

private final class SpaceCleanupTableView: NSTableView {
    var onKeyDown: ((NSEvent) -> Bool)?
    var menuProvider: ((Int) -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row)
    }
}

// MARK: - Full-Width Space & Cleanup Tab ViewController

@MainActor
final class SpaceCleanupTabViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let spaceAnalysis = PaneSpaceAnalysis()
    private(set) var currentDirectory: URL
    private var backHistory: [URL] = []
    private var forwardHistory: [URL] = []

    var onOpenInWorkspace: ((URL, [URL]) -> Void)?
    var onSelectionChanged: (() -> Void)?
    var onDirectoryChanged: ((URL) -> Void)?

    // Header controls
    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let upButton = NSButton()
    private let breadcrumbBar = BreadcrumbBarView()
    private let volumePopup = NSPopUpButton()
    private let openInWorkspaceButton = SpacePillButton(tone: .subtle)
    private let scanButton = SpacePillButton(tone: .subtle)
    private let spinner = NSProgressIndicator()
    private var mountedVolumes: [(name: String, url: URL)] = []

    // Overview strip
    private let volumeLabel = NSTextField(labelWithString: "")
    private let volumeBar = VolumeCapacityBar()
    private let dirSizeCard = SpaceStatCardView(title: L("当前目录占用", "Folder Size"))
    private let filesCard = SpaceStatCardView(title: L("扫描状态与文件数", "Files & Status"))
    private let cleanableCard = SpaceStatCardView(title: L("可清理候选估算", "Cleanup Candidates"))
    private let freeSpaceCard = SpaceStatCardView(title: L("当前卷可用空间", "Volume Available"))

    private static var allCategoryTitles: [String] {
        DirectorySpaceReport.Category.allCases.map(\.title) + [
            L("应用卸载", "Uninstall Apps"),
            L("已删应用残留", "Orphan Leftovers")
        ]
    }

    // Category tabs + filter
    private let categoryBar = SpaceCategoryPillBar(titles: SpaceCleanupTabViewController.allCategoryTitles)
    private let filterField = NSSearchField()
    private let reasonBanner = NSTextField(wrappingLabelWithString: "")

    // Content area (Treemap + Table + Build Contents Preview + App Uninstaller + Orphan Leftovers)
    private let contentSplit = NSSplitView()
    private let treemapView = SpaceTreemapView()
    private let tableCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let tableScroll = NSScrollView()
    private let tableView = SpaceCleanupTableView()
    private let buildPreviewView = SpaceBuildContentsPreviewView()
    private let appUninstallerView = AppUninstallerView()
    private let orphanLeftoversView = OrphanLeftoversView()

    // Contextual action toolbar (positioned above table)
    private let cleanupBar = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let cleanupSummaryLabel = NSTextField(labelWithString: "")
    private let selectRecommendedButton = SpacePillButton(tone: .accent)
    private let clearChecksButton = SpacePillButton(tone: .subtle)
    private let revealButton = SpacePillButton(tone: .subtle)
    private let trashCheckedButton = SpacePillButton(tone: .destructive)

    private enum BuildStatusFilter {
        case all, idleOnly, activeOnly
    }

    private enum TableSortMode {
        case sizeDesc, sizeAsc, ageDesc, ageAsc, nameAsc
    }

    private var entries: [DirectorySpaceReport.Entry] = []
    private var checkedURLs: Set<URL> = []
    private var maximumBytes: Int64 = 1
    private var filterText = ""
    private var buildStatusFilter: BuildStatusFilter = .all
    private var tableSortMode: TableSortMode = .sizeDesc

    private var isAppUninstallerTab: Bool {
        categoryBar.selectedIndex == DirectorySpaceReport.Category.allCases.count
    }

    private var isOrphanLeftoversTab: Bool {
        categoryBar.selectedIndex == DirectorySpaceReport.Category.allCases.count + 1
    }

    private var category: DirectorySpaceReport.Category {
        let idx = max(0, min(categoryBar.selectedIndex, DirectorySpaceReport.Category.allCases.count - 1))
        return DirectorySpaceReport.Category.allCases[idx]
    }

    private var isCleanupCategory: Bool {
        switch category {
        case .oldDownloads, .installers, .buildProducts: return true
        case .children, .largeFiles: return false
        }
    }

    var selectedSpaceEntries: [DirectorySpaceReport.Entry] {
        tableView.selectedRowIndexes.compactMap { entries.indices.contains($0) ? entries[$0] : nil }
    }

    var selectedFileItems: [FileItem] {
        selectedSpaceEntries.compactMap(\.availableItem)
    }

    func openAppUninstaller(selecting appURL: URL? = nil) {
        let idx = DirectorySpaceReport.Category.allCases.count
        categoryBar.select(index: idx, animated: true)
        categoryChanged()
        if let appURL {
            appUninstallerView.focusApp(at: appURL)
        }
    }

    func stopAllScans() {
        spaceAnalysis.stop()
        appUninstallerView.stopScan()
        orphanLeftoversView.stopScan()
    }

    init(initialURL: URL) {
        self.currentDirectory = initialURL.standardizedFileURL
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        self.view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        populateVolumes()
        spaceAnalysis.onChange = { [weak self] in
            self?.refreshUI()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(directoryContentsChanged(_:)), name: .directoryContentsDidChange, object: nil
        )
        openDirectory(currentDirectory, pushHistory: false)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        DispatchQueue.main.async { [weak self] in
            self?.ensureBalancedSplitIfNeeded()
        }
    }

    private func ensureBalancedSplitIfNeeded() {
        let totalWidth = contentSplit.bounds.width
        guard totalWidth > 260 else { return }
        if !treemapView.isHidden {
            let leftWidth = treemapView.frame.width
            if leftWidth < 120 || leftWidth > totalWidth - 200 {
                contentSplit.setPosition(round(totalWidth * 0.46), ofDividerAt: 0)
            }
        } else if !buildPreviewView.isHidden {
            let rightWidth = buildPreviewView.frame.width
            if rightWidth < 180 || rightWidth > totalWidth - 260 {
                contentSplit.setPosition(round(totalWidth * 0.62), ofDividerAt: 1)
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func openDirectory(_ url: URL, pushHistory: Bool = true) {
        let target = url.standardizedFileURL
        if pushHistory && target != currentDirectory {
            backHistory.append(currentDirectory)
            forwardHistory.removeAll()
        }
        currentDirectory = target
        checkedURLs.removeAll()
        breadcrumbBar.update(url: target)
        backButton.isEnabled = !backHistory.isEmpty
        forwardButton.isEnabled = !forwardHistory.isEmpty
        upButton.isEnabled = target.deletingLastPathComponent().standardizedFileURL != target
        syncVolumeSelection()
        onDirectoryChanged?(target)
        spaceAnalysis.open(target, forceRescan: false)
        refreshUI()
    }

    func focusEntry(_ entry: DirectorySpaceReport.Entry) {
        guard entry.availableItem != nil else {
            NSSound.beep()
            return
        }
        categoryBar.select(index: 0, animated: true)
        if !filterText.isEmpty {
            filterText = ""
            filterField.stringValue = ""
        }
        refreshUI()
        let target = entry.url.standardizedFileURL
        if let row = entries.firstIndex(where: { $0.url.standardizedFileURL == target }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            treemapView.updateSelection([target])
            onSelectionChanged?()
        }
    }

    func previewSelected() {
        let urls = selectedFileItems.map(\.url)
        guard !urls.isEmpty else { return }
        FilePreviewController.shared.toggle(urls, relativeTo: view.window)
    }

    func revealSelectedInWorkspace() {
        guard let url = selectedFileItems.first?.url else { return }
        onOpenInWorkspace?(url.deletingLastPathComponent(), [url])
    }

    // MARK: - UI Construction

    private func setupUI() {
        // 1. Header bar
        configureIconBtn(backButton, symbol: "chevron.left", tooltip: L("后退 (⌘[)", "Back (⌘[)"), action: #selector(goBack))
        configureIconBtn(forwardButton, symbol: "chevron.right", tooltip: L("前进 (⌘])", "Forward (⌘])"), action: #selector(goForward))
        configureIconBtn(upButton, symbol: "chevron.up", tooltip: L("上级目录 (⌘↑)", "Parent Folder (⌘↑)"), action: #selector(goUp))
        breadcrumbBar.onNavigate = { [weak self] url in self?.openDirectory(url) }
        breadcrumbBar.translatesAutoresizingMaskIntoConstraints = false

        volumePopup.controlSize = .small
        volumePopup.target = self
        volumePopup.action = #selector(volumeSelected)

        openInWorkspaceButton.title = L("新标签页打开", "Open in New Tab")
        openInWorkspaceButton.setSymbol("plus.rectangle.on.folder")
        openInWorkspaceButton.toolTip = L("在新的单工作区标签页中打开当前目录", "Open current folder in a new single-pane tab")
        openInWorkspaceButton.tone = .subtle
        openInWorkspaceButton.target = self
        openInWorkspaceButton.action = #selector(openCurrentInWorkspace)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        scanButton.title = L("重新扫描", "Rescan")
        scanButton.setSymbol("arrow.clockwise")
        scanButton.tone = .subtle
        scanButton.target = self
        scanButton.action = #selector(scanAction)

        let headerBar = NSStackView(views: [backButton, forwardButton, upButton, breadcrumbBar, volumePopup, openInWorkspaceButton, spinner, scanButton])
        headerBar.orientation = .horizontal
        headerBar.alignment = .centerY
        headerBar.spacing = 6
        breadcrumbBar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        breadcrumbBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 2. Volume bar + 4 Hero Stat Cards
        volumeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        volumeLabel.textColor = .secondaryLabelColor
        volumeBar.translatesAutoresizingMaskIntoConstraints = false
        volumeBar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let volumeStack = NSStackView(views: [volumeLabel, volumeBar])
        volumeStack.orientation = .vertical
        volumeStack.alignment = .leading
        volumeStack.spacing = 4
        volumeLabel.widthAnchor.constraint(equalTo: volumeStack.widthAnchor).isActive = true
        volumeBar.widthAnchor.constraint(equalTo: volumeStack.widthAnchor).isActive = true

        let cardsStack = NSStackView(views: [dirSizeCard, filesCard, cleanableCard, freeSpaceCard])
        cardsStack.orientation = .horizontal
        cardsStack.distribution = .fillEqually
        cardsStack.spacing = 10

        // 3. Category switcher (animated sliding pill bar) + search filter
        categoryBar.onSelect = { [weak self] _ in
            self?.categoryChanged()
        }

        filterField.controlSize = .small
        filterField.placeholderString = L("筛选路径或名称…", "Filter path or name…")
        filterField.delegate = self
        filterField.target = self
        filterField.action = #selector(filterChanged)
        filterField.sendsSearchStringImmediately = true
        filterField.widthAnchor.constraint(equalToConstant: 200).isActive = true

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let modeBar = NSStackView(views: [categoryBar, spacer, filterField])
        modeBar.orientation = .horizontal
        modeBar.alignment = .centerY
        modeBar.spacing = 10

        reasonBanner.font = .systemFont(ofSize: 11)
        reasonBanner.textColor = .secondaryLabelColor
        reasonBanner.maximumNumberOfLines = 2
        reasonBanner.setContentCompressionResistancePriority(.required, for: .vertical)
        reasonBanner.setContentHuggingPriority(.required, for: .vertical)

        // 4. Split view: Left Treemap + Right Table
        treemapView.onSelect = { [weak self] selected in
            guard let self else { return }
            let urls = Set(selected.map { $0.url.standardizedFileURL })
            let rows = self.entries.indices.filter { urls.contains(self.entries[$0].url.standardizedFileURL) }
            self.tableView.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
            if let first = rows.first { self.tableView.scrollRowToVisible(first) }
            self.onSelectionChanged?()
        }
        treemapView.onDoubleClick = { [weak self] entry in
            self?.handleEntryDoubleClick(entry)
        }
        treemapView.onContextMenu = { [weak self] entry in
            self?.buildContextMenu(for: [entry])
        }

        setupTable()
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableCard.addSubview(tableScroll)
        NSLayoutConstraint.activate([
            tableScroll.topAnchor.constraint(equalTo: tableCard.topAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),
            tableScroll.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor)
        ])
        buildPreviewView.isHidden = true
        buildPreviewView.onDrillDown = { [weak self] url in
            guard let self else { return }
            self.categoryBar.select(index: 0, animated: true)
            self.openDirectory(url)
        }
        buildPreviewView.onRevealFile = { [weak self] url in
            self?.onOpenInWorkspace?(url.deletingLastPathComponent(), [url])
        }

        contentSplit.isVertical = true
        contentSplit.dividerStyle = .thin
        contentSplit.addArrangedSubview(treemapView)
        contentSplit.addArrangedSubview(tableCard)
        contentSplit.addArrangedSubview(buildPreviewView)
        contentSplit.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        contentSplit.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        contentSplit.setHoldingPriority(.defaultLow, forSubviewAt: 2)
        contentSplit.setContentHuggingPriority(.defaultLow, for: .vertical)
        contentSplit.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        // 5. Contextual Action Bar (positioned directly above the table/treemap split)
        setupCleanupBar()

        appUninstallerView.isHidden = true
        appUninstallerView.onOpenInNewTab = { [weak self] dir, sel in
            self?.onOpenInWorkspace?(dir, sel)
        }
        appUninstallerView.onTrashCompleted = { [weak self] msg in
            self?.spaceAnalysis.recordTrashFeedback(msg)
        }

        orphanLeftoversView.isHidden = true
        orphanLeftoversView.onOpenInNewTab = { [weak self] dir, sel in
            self?.onOpenInWorkspace?(dir, sel)
        }
        orphanLeftoversView.onTrashCompleted = { [weak self] msg in
            self?.spaceAnalysis.recordTrashFeedback(msg)
        }

        let topSection = NSStackView(views: [headerBar, volumeStack, cardsStack, modeBar, reasonBanner])
        topSection.orientation = .vertical
        topSection.alignment = .leading
        topSection.spacing = 9
        topSection.setContentHuggingPriority(.required, for: .vertical)
        topSection.setContentCompressionResistancePriority(.required, for: .vertical)
        for v in [headerBar, volumeStack, cardsStack, modeBar, reasonBanner] {
            v.widthAnchor.constraint(equalTo: topSection.widthAnchor).isActive = true
        }

        for v in [topSection, cleanupBar, contentSplit, appUninstallerView, orphanLeftoversView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        NSLayoutConstraint.activate([
            topSection.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            topSection.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            topSection.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            cleanupBar.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            cleanupBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            cleanupBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            cleanupBar.heightAnchor.constraint(equalToConstant: 38),

            contentSplit.topAnchor.constraint(equalTo: cleanupBar.bottomAnchor, constant: 8),
            contentSplit.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            contentSplit.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            contentSplit.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),

            appUninstallerView.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            appUninstallerView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            appUninstallerView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            appUninstallerView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),

            orphanLeftoversView.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            orphanLeftoversView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            orphanLeftoversView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            orphanLeftoversView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
    }

    private func setupTable() {
        let checkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("check"))
        checkCol.title = ""
        checkCol.width = 28
        checkCol.minWidth = 28
        checkCol.maxWidth = 28

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = L("项目", "Item")
        nameCol.minWidth = 170
        nameCol.width = 240
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let metaCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("meta"))
        metaCol.title = L("状态 / 距今 ▾", "Status / Age ▾")
        metaCol.minWidth = 125
        metaCol.width = 165
        metaCol.resizingMask = .userResizingMask

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.title = L("占用估算 ↓", "Estimated Size ↓")
        sizeCol.minWidth = 100
        sizeCol.width = 128
        sizeCol.resizingMask = .userResizingMask

        tableView.addTableColumn(checkCol)
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(metaCol)
        tableView.addTableColumn(sizeCol)
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.style = .plain
        tableView.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
        tableView.backgroundColor = .clear
        tableView.cornerView = NSView()
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.onKeyDown = { [weak self] event in
            self?.handleSpaceKeyDown(event) ?? false
        }
        tableView.menuProvider = { [weak self] row in
            guard let self, row >= 0 else { return nil }
            let items = self.selectedSpaceEntries
            return items.isEmpty ? nil : self.buildContextMenu(for: items)
        }

        tableScroll.documentView = tableView
        tableScroll.drawsBackground = false
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .noBorder
    }

    private func handleSpaceKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if keyCode == 49 && flags.isEmpty {
            previewSelected()
            return true
        }
        if keyCode == 51 && flags == .command {
            trashSelectedEntries()
            return true
        }
        if keyCode == 126 && flags == .command {
            goUp()
            return true
        }
        if flags == .command && chars == "[" {
            goBack()
            return true
        }
        if flags == .command && chars == "]" {
            goForward()
            return true
        }
        if flags == .command && chars == "r" {
            spaceAnalysis.scan(currentDirectory)
            return true
        }
        if flags == .command && chars == "f" {
            view.window?.makeFirstResponder(filterField)
            return true
        }
        if flags == [.command, .option] && chars == "c" {
            let urls = selectedSpaceEntries.isEmpty ? [currentDirectory] : selectedSpaceEntries.map(\.url)
            FileOperations.copyPathsToPasteboard(urls, namesOnly: false)
            return true
        }
        return false
    }

    private func setupCleanupBar() {
        cleanupBar.wantsLayer = true
        cleanupBar.layer?.cornerRadius = 10

        cleanupSummaryLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        cleanupSummaryLabel.textColor = .secondaryLabelColor
        cleanupSummaryLabel.lineBreakMode = .byTruncatingTail
        cleanupSummaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        selectRecommendedButton.title = L("勾选建议项", "Select Recommended")
        selectRecommendedButton.setSymbol("checkmark.circle")
        selectRecommendedButton.tone = .accent
        selectRecommendedButton.target = self
        selectRecommendedButton.action = #selector(selectRecommendedCleanup)

        clearChecksButton.title = L("清空勾选", "Clear")
        clearChecksButton.setSymbol("xmark.circle")
        clearChecksButton.tone = .subtle
        clearChecksButton.target = self
        clearChecksButton.action = #selector(clearChecks)

        revealButton.title = L("新标签页定位", "Reveal in New Tab")
        revealButton.setSymbol("plus.rectangle.on.folder")
        revealButton.toolTip = L("在新的单工作区标签页中打开并定位选中项", "Open and reveal selection in a new single-pane tab")
        revealButton.tone = .subtle
        revealButton.target = self
        revealButton.action = #selector(revealButtonClicked)

        trashCheckedButton.title = L("移到废纸篓", "Move to Trash")
        trashCheckedButton.setSymbol("trash")
        trashCheckedButton.tone = .destructive
        trashCheckedButton.target = self
        trashCheckedButton.action = #selector(trashCheckedAction)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let barStack = NSStackView(views: [
            cleanupSummaryLabel, spacer, selectRecommendedButton, clearChecksButton, revealButton, trashCheckedButton
        ])
        barStack.orientation = .horizontal
        barStack.alignment = .centerY
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        cleanupBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.leadingAnchor.constraint(equalTo: cleanupBar.leadingAnchor, constant: 10),
            barStack.trailingAnchor.constraint(equalTo: cleanupBar.trailingAnchor, constant: -10),
            barStack.centerYAnchor.constraint(equalTo: cleanupBar.centerYAnchor)
        ])
    }

    private func configureIconBtn(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = .secondaryLabelColor
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 22).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    // MARK: - Volumes & Data Refresh

    private func populateVolumes() {
        mountedVolumes = [(name: "Macintosh HD", url: URL(fileURLWithPath: "/"))]
        let keys: [URLResourceKey] = [.volumeNameKey]
        if let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) {
            for vol in mounted {
                let std = vol.standardizedFileURL
                if std.path == "/" { continue }
                let name = (try? std.resourceValues(forKeys: Set(keys)).volumeName) ?? std.lastPathComponent
                mountedVolumes.append((name: name, url: std))
            }
        }
        volumePopup.removeAllItems()
        for vol in mountedVolumes {
            volumePopup.addItem(withTitle: vol.name)
        }
        syncVolumeSelection()
    }

    private func syncVolumeSelection() {
        let cur = currentDirectory.path
        if let idx = mountedVolumes.lastIndex(where: { cur == $0.url.path || cur.hasPrefix($0.url.path == "/" ? "/" : $0.url.path + "/") }) {
            volumePopup.selectItem(at: idx)
        }
    }

    private func refreshUI() {
        // Volume capacity strip
        let capacity = VolumeCapacityInfo.read(for: currentDirectory)
        if let capacity {
            volumeLabel.stringValue = capacity.summaryText
            volumeBar.fraction = capacity.usedFraction
            let pct = Int(round(capacity.usedFraction * 100))
            freeSpaceCard.update(
                value: FileItem.formattedSize(capacity.availableBytes),
                subtitle: L("已用 \(pct)% · 共 \(FileItem.formattedSize(capacity.totalBytes))", "\(pct)% used of \(FileItem.formattedSize(capacity.totalBytes))"),
                accentColor: capacity.usedFraction >= 0.90 ? .systemRed : (capacity.usedFraction >= 0.80 ? .systemOrange : nil)
            )
        } else {
            volumeLabel.stringValue = ""
            volumeBar.fraction = 0
            freeSpaceCard.update(value: "—", subtitle: L("无法读取卷容量", "Volume info unavailable"))
        }

        let liveCandidates: (bytes: Int64, count: Int) = {
            guard let report = spaceAnalysis.report else { return (0, 0) }
            let oldDl = report.ranking(.oldDownloads).entries
            let oldInst = report.ranking(.installers).entries
            let idleBuilds = report.ranking(.buildProducts).entries.filter { $0.projectActivity != .active }
            var seen = Set<URL>()
            var candidateBytes: Int64 = 0
            var candidateCount = 0
            for item in oldDl + oldInst + idleBuilds {
                if seen.insert(item.url.standardizedFileURL).inserted {
                    candidateBytes += max(0, item.bytes ?? 0)
                    candidateCount += 1
                }
            }
            return (candidateBytes, candidateCount)
        }()

        // Scanning vs completed state
        if let progress = spaceAnalysis.progress {
            spinner.startAnimation(nil)
            scanButton.title = L("取消", "Cancel")
            let isViewingSubfolder = spaceAnalysis.scanRoot != nil && spaceAnalysis.scanRoot != currentDirectory
            let scanRootName = spaceAnalysis.scanRoot.map { $0.path == "/" ? "Macintosh HD" : $0.lastPathComponent } ?? ""
            let displayedBytes = isViewingSubfolder ? (spaceAnalysis.report?.bytes ?? 0) : progress.bytes
            let displayedFiles = isViewingSubfolder ? (spaceAnalysis.report?.files ?? 0) : progress.files
            dirSizeCard.update(
                value: FileItem.formattedSize(displayedBytes),
                subtitle: isViewingSubfolder
                    ? L("随 \(scanRootName) 扫描实时更新…", "Updating live with \(scanRootName) scan…")
                    : L("正在多核扫描…", "Scanning across cores…")
            )
            filesCard.update(
                value: "\(displayedFiles)",
                subtitle: isViewingSubfolder
                    ? L("本目录已读（总计 \(progress.files)）", "In folder (\(progress.files) total)")
                    : L("已读取文件数", "Files read so far")
            )
            if liveCandidates.count > 0 {
                cleanableCard.update(
                    value: FileItem.formattedSize(liveCandidates.bytes),
                    subtitle: L("扫描中 · 已发现 \(liveCandidates.count) 项", "Scanning · \(liveCandidates.count) found so far"),
                    accentColor: .controlAccentColor
                )
            } else {
                cleanableCard.update(value: "…", subtitle: L("扫描中实时汇总", "Updating as scan runs…"))
            }
            treemapView.scanningStatusText = isViewingSubfolder
                ? L("正在等待 \(scanRootName) 扫描进入此目录…\n总计已读取 \(progress.files) 个文件 · \(FileItem.formattedSize(progress.bytes))",
                    "Waiting for \(scanRootName) scan to reach this folder…\n\(progress.files) files read · \(FileItem.formattedSize(progress.bytes))")
                : L("正在多核扫描目录占用…\n已读取 \(progress.files) 个文件 · \(FileItem.formattedSize(progress.bytes))",
                    "Scanning folder space across CPU cores…\n\(progress.files) files read · \(FileItem.formattedSize(progress.bytes))")
        } else {
            treemapView.scanningStatusText = nil
            spinner.stopAnimation(nil)
            scanButton.title = L("重新扫描", "Rescan")
            if let report = spaceAnalysis.report {
                let shareText: String
                if let capacity, capacity.usedBytes > 0 {
                    let pct = min(100, Int(round(Double(report.bytes) / Double(capacity.usedBytes) * 100)))
                    shareText = L("约占卷已用空间的 \(pct)%", "~\(pct)% of used volume space")
                } else {
                    shareText = currentDirectory.lastPathComponent
                }
                dirSizeCard.update(value: report.sizeText, subtitle: shareText)

                let stateText: String
                switch report.state {
                case .complete: stateText = L("完整测量", "Complete")
                case .partial: stateText = L("部分测量（\(report.errors) 项受限）", "Partial (\(report.errors) skipped)")
                case .unavailable: stateText = L("此目录无法读取", "Unreadable")
                }
                filesCard.update(value: "\(report.files)", subtitle: stateText)

                cleanableCard.update(
                    value: liveCandidates.count > 0 ? FileItem.formattedSize(liveCandidates.bytes) : L("0 B", "0 B"),
                    subtitle: liveCandidates.count > 0
                        ? L("共 \(liveCandidates.count) 项可评估清理", "\(liveCandidates.count) items to review")
                        : L("未发现明显旧文件或闲置构建产物", "No stale candidates found"),
                    accentColor: liveCandidates.count > 0 ? .controlAccentColor : nil
                )
            } else {
                dirSizeCard.update(value: "—", subtitle: L("扫描已停止", "Scan stopped"))
                filesCard.update(value: "—", subtitle: "")
                cleanableCard.update(value: "—", subtitle: "")
            }
        }

        // Banner text
        if isAppUninstallerTab {
            reasonBanner.stringValue = L(
                "选择已安装应用可查看其本体与 ~/Library 关联目录，勾选后统一移入废纸篓可还原。",
                "Select an installed app to inspect its bundle and ~/Library related files. Items move to Trash safely."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isOrphanLeftoversTab {
            reasonBanner.stringValue = L(
                "反向比对本机已安装应用，扫描已删除软件残留的 ~/Library 目录与 ~/ 隐藏目录（已自动保护系统与开发工具，右键可忽略）。",
                "Finds ~/Library and hidden ~/ leftovers from removed apps (system & dev tools protected; right-click to ignore)."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if let feedback = spaceAnalysis.lastTrashFeedback {
            reasonBanner.stringValue = feedback
            reasonBanner.textColor = .controlAccentColor
        } else if spaceAnalysis.stale {
            reasonBanner.stringValue = L("目录已发生变化，点击「重新扫描」可更新排行与候选列表。", "Folder changed. Click Rescan to update rankings.")
            reasonBanner.textColor = .systemOrange
        } else {
            reasonBanner.stringValue = category.reason ?? L("按文件报告的磁盘占用估算（包含隐藏文件）。双击目录可继续下钻，单击联动右侧检查器。", "Estimated from reported file allocation (including hidden files). Double-click a folder to drill down.")
            reasonBanner.textColor = .secondaryLabelColor
        }

        let showingAppTools = isAppUninstallerTab || isOrphanLeftoversTab
        cleanupBar.isHidden = showingAppTools
        contentSplit.isHidden = showingAppTools
        appUninstallerView.isHidden = !isAppUninstallerTab
        orphanLeftoversView.isHidden = !isOrphanLeftoversTab
        if showingAppTools { return }

        // Entries & columns (preserve user selection across live streaming refreshes)
        let previousSelection = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        var ranked = spaceAnalysis.report?.ranking(category).entries ?? []
        if !filterText.isEmpty {
            ranked = ranked.filter { $0.url.path.localizedCaseInsensitiveContains(filterText) }
        }
        if category == .buildProducts {
            switch buildStatusFilter {
            case .all:
                break
            case .idleOnly:
                ranked = ranked.filter { $0.projectActivity != .active }
            case .activeOnly:
                ranked = ranked.filter { $0.projectActivity == .active }
            }
        }
        switch tableSortMode {
        case .sizeDesc:
            ranked.sort { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
        case .sizeAsc:
            ranked.sort { ($0.bytes ?? Int64.max) < ($1.bytes ?? Int64.max) }
        case .ageDesc:
            ranked.sort { ($0.activityReferenceDate ?? .distantFuture) < ($1.activityReferenceDate ?? .distantFuture) }
        case .ageAsc:
            ranked.sort { ($0.activityReferenceDate ?? .distantPast) > ($1.activityReferenceDate ?? .distantPast) }
        case .nameAsc:
            ranked.sort { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
        }
        entries = ranked
        maximumBytes = max(entries.compactMap(\.bytes).max() ?? 0, 1)

        // Update column header titles to reflect active filter & sort
        if let nameCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name")) {
            nameCol.title = tableSortMode == .nameAsc ? L("项目 ↑", "Item ↑") : L("项目", "Item")
        }
        if let sizeCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("size")) {
            switch tableSortMode {
            case .sizeDesc: sizeCol.title = L("占用估算 ↓", "Estimated Size ↓")
            case .sizeAsc: sizeCol.title = L("占用估算 ↑", "Estimated Size ↑")
            default: sizeCol.title = L("占用估算", "Estimated Size")
            }
        }
        if let metaCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("meta")) {
            metaCol.isHidden = (category == .children)
            if category == .buildProducts {
                switch buildStatusFilter {
                case .all: metaCol.title = L("状态 / 距今 ▾", "Status / Age ▾")
                case .idleOnly: metaCol.title = L("状态：仅闲置 ▾", "Status: Idle ▾")
                case .activeOnly: metaCol.title = L("状态：仅活跃 ▾", "Status: Active ▾")
                }
            } else {
                switch tableSortMode {
                case .ageDesc: metaCol.title = L("修改时间 ↑（最久）", "Modified (Oldest)")
                case .ageAsc: metaCol.title = L("修改时间 ↓（最近）", "Modified (Newest)")
                default: metaCol.title = L("修改时间 / 距今", "Modified / Age")
                }
            }
        }

        // Toggle Treemap (Directory Breakdown) vs Build Contents Preview (Build Candidates)
        let showTreemap = (category == .children)
        let showBuildPreview = (category == .buildProducts)
        treemapView.isHidden = !showTreemap
        buildPreviewView.isHidden = !showBuildPreview
        if showTreemap || showBuildPreview { ensureBalancedSplitIfNeeded() }
        if let checkCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("check")) {
            checkCol.isHidden = !isCleanupCategory
        }

        tableView.reloadData()
        if !previousSelection.isEmpty {
            let restoredRows = entries.indices.filter { previousSelection.contains(entries[$0].url.standardizedFileURL) }
            if !restoredRows.isEmpty {
                tableView.selectRowIndexes(IndexSet(restoredRows), byExtendingSelection: false)
            }
        } else if showBuildPreview && !entries.isEmpty && tableView.selectedRowIndexes.isEmpty {
            // Auto-select first build candidate so right-side directory contents preview is immediately populated
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        let selectedURLSet = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        if showTreemap {
            treemapView.update(entries: entries, selectedURLs: selectedURLSet)
        }
        if showBuildPreview {
            updateBuildPreview()
        }
        updateCleanupBar()
    }

    private func updateCleanupBar() {

        selectRecommendedButton.isHidden = !isCleanupCategory
        clearChecksButton.isHidden = !isCleanupCategory || checkedURLs.isEmpty

        let actionEntries: [DirectorySpaceReport.Entry]
        if isCleanupCategory && !checkedURLs.isEmpty {
            actionEntries = entries.filter { checkedURLs.contains($0.url.standardizedFileURL) }
        } else {
            actionEntries = selectedSpaceEntries
        }

        let totalBytes = actionEntries.compactMap(\.bytes).reduce(0, +)
        if isCleanupCategory {
            if checkedURLs.isEmpty {
                cleanupSummaryLabel.stringValue = L("勾选要清理的项目，或点「勾选建议项」自动跳过近期活跃项目", "Check items to clean, or click Select Recommended (skips active projects)")
            } else {
                cleanupSummaryLabel.stringValue = L(
                    "已勾选 \(actionEntries.count) 项 · 预计移入废纸篓 \(FileItem.formattedSize(totalBytes))",
                    "\(actionEntries.count) checked · ~\(FileItem.formattedSize(totalBytes)) to Trash"
                )
            }
        } else {
            if actionEntries.isEmpty {
                cleanupSummaryLabel.stringValue = L("共 \(entries.count) 项 · 单击选中可预览或定位", "\(entries.count) items · Select to preview or reveal")
            } else {
                cleanupSummaryLabel.stringValue = L(
                    "已选中 \(actionEntries.count) 项 · \(FileItem.formattedSize(totalBytes))",
                    "\(actionEntries.count) selected · \(FileItem.formattedSize(totalBytes))"
                )
            }
        }

        let hasSelection = !selectedSpaceEntries.isEmpty
        revealButton.isEnabled = hasSelection
        trashCheckedButton.isEnabled = !actionEntries.isEmpty
        trashCheckedButton.title = actionEntries.count > 1
            ? L("移到废纸篓 (\(actionEntries.count))", "Move to Trash (\(actionEntries.count))")
            : L("移到废纸篓", "Move to Trash")
    }

    // MARK: - Actions

    @objc private func goBack() {
        guard let prev = backHistory.popLast() else { return }
        forwardHistory.append(currentDirectory)
        openDirectory(prev, pushHistory: false)
    }

    @objc private func goForward() {
        guard let next = forwardHistory.popLast() else { return }
        backHistory.append(currentDirectory)
        openDirectory(next, pushHistory: false)
    }

    @objc private func goUp() {
        let parent = currentDirectory.deletingLastPathComponent().standardizedFileURL
        guard parent != currentDirectory else { return }
        openDirectory(parent)
    }

    @objc private func volumeSelected() {
        let idx = volumePopup.indexOfSelectedItem
        guard mountedVolumes.indices.contains(idx) else { return }
        openDirectory(mountedVolumes[idx].url)
    }

    @objc private func openCurrentInWorkspace() {
        onOpenInWorkspace?(currentDirectory, [])
    }

    @objc private func scanAction() {
        if isAppUninstallerTab {
            if appUninstallerView.isScanning { appUninstallerView.stopScan() }
            else { appUninstallerView.rescan() }
            return
        }
        if isOrphanLeftoversTab {
            if orphanLeftoversView.isScanning { orphanLeftoversView.stopScan() }
            else { orphanLeftoversView.rescan() }
            return
        }
        if spaceAnalysis.isScanning {
            spaceAnalysis.stop()
        } else {
            spaceAnalysis.scan(currentDirectory)
        }
    }

    @objc private func categoryChanged() {
        checkedURLs.removeAll()
        if isAppUninstallerTab {
            appUninstallerView.ensureLoaded()
            appUninstallerView.applySearchFilter(filterText)
        } else if isOrphanLeftoversTab {
            orphanLeftoversView.ensureLoaded()
            orphanLeftoversView.applySearchFilter(filterText)
        }
        refreshUI()
        onSelectionChanged?()
        let activeView: NSView
        if isAppUninstallerTab {
            activeView = appUninstallerView
        } else if isOrphanLeftoversTab {
            activeView = orphanLeftoversView
        } else {
            activeView = contentSplit
        }
        activeView.wantsLayer = true
        activeView.alphaValue = 0.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            activeView.animator().alphaValue = 1.0
        }
    }

    @objc private func filterChanged() {
        filterText = filterField.stringValue
        if isAppUninstallerTab {
            appUninstallerView.applySearchFilter(filterText)
        } else if isOrphanLeftoversTab {
            orphanLeftoversView.applySearchFilter(filterText)
        } else {
            refreshUI()
        }
    }

    @objc private func selectRecommendedCleanup() {
        checkedURLs.removeAll()
        for entry in entries {
            // Never auto-check recently active build products (Mole purge safety rule)
            if category == .buildProducts && entry.projectActivity == .active { continue }
            checkedURLs.insert(entry.url.standardizedFileURL)
        }
        tableView.reloadData()
        updateCleanupBar()
    }

    @objc private func clearChecks() {
        checkedURLs.removeAll()
        tableView.reloadData()
        updateCleanupBar()
    }

    @objc private func previewButtonClicked() { previewSelected() }
    @objc private func revealButtonClicked() { revealSelectedInWorkspace() }

    @objc private func trashCheckedAction() {
        let targets: [DirectorySpaceReport.Entry]
        if isCleanupCategory && !checkedURLs.isEmpty {
            targets = entries.filter { checkedURLs.contains($0.url.standardizedFileURL) }
        } else {
            targets = selectedSpaceEntries
        }
        moveEntriesToTrash(targets)
    }

    private func trashSelectedEntries() {
        moveEntriesToTrash(selectedSpaceEntries)
    }

    private func moveEntriesToTrash(_ targetEntries: [DirectorySpaceReport.Entry]) {
        let items = targetEntries.compactMap(\.availableItem)
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        let estimatedBytes = targetEntries.compactMap(\.bytes).reduce(0, +)
        if AppSettings.shared.confirmBeforeTrash {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = items.count == 1
                ? L("确定要将“\(items[0].name)”移到废纸篓吗？", "Move “\(items[0].name)” to Trash?")
                : L("确定要将这 \(items.count) 个项目移到废纸篓吗？", "Move \(items.count) items to Trash?")
            let sizeInfo = estimatedBytes > 0 ? L("（预计约 \(FileItem.formattedSize(estimatedBytes))）", " (~\(FileItem.formattedSize(estimatedBytes)))") : ""
            alert.informativeText = L("文件将移入系统废纸篓\(sizeInfo)，可在废纸篓中还原。", "Items will be moved to Trash\(sizeInfo) and can be restored from Trash.")
            alert.addButton(withTitle: L("移到废纸篓", "Move to Trash"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            if let window = view.window, window.attachedSheet == nil {
                alert.beginSheetModal(for: window) { [weak self] response in
                    guard response == .alertFirstButtonReturn else { return }
                    self?.performMoveEntriesToTrash(items: items, estimatedBytes: estimatedBytes)
                }
                return
            } else if alert.runModal() != .alertFirstButtonReturn {
                return
            }
        }
        performMoveEntriesToTrash(items: items, estimatedBytes: estimatedBytes)
    }

    private func performMoveEntriesToTrash(items: [FileItem], estimatedBytes: Int64) {
        do {
            let urls = items.map(\.url)
            try FileOperations.moveToTrash(urls: urls)
            checkedURLs.subtract(urls.map(\.standardizedFileURL))
            let freeText = VolumeCapacityInfo.read(for: currentDirectory)?.shortFreeText
                ?? FileOperations.availableDiskSpaceString(for: currentDirectory)
            let sizePart = estimatedBytes > 0 ? L("（约 \(FileItem.formattedSize(estimatedBytes))）", " (~\(FileItem.formattedSize(estimatedBytes)))") : ""
            let feedback = L(
                "已移到废纸篓：\(items.count) 项\(sizePart) · 当前卷 \(freeText)",
                "Moved \(items.count) item(s) to Trash\(sizePart) · Volume \(freeText)"
            )
            spaceAnalysis.recordTrashFeedback(feedback, removedURLs: urls)
            refreshUI()
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("移到废纸篓失败", "Couldn’t Move to Trash")
            alert.informativeText = error.localizedDescription
            if let window = view.window, window.attachedSheet == nil {
                alert.beginSheetModal(for: window, completionHandler: nil)
            } else {
                alert.runModal()
            }
        }
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard entries.indices.contains(row) else { return }
        handleEntryDoubleClick(entries[row])
    }

    private func handleEntryDoubleClick(_ entry: DirectorySpaceReport.Entry) {
        let exists = entry.availableItem != nil || FileManager.default.fileExists(atPath: entry.url.path)
        guard exists else {
            NSSound.beep()
            return
        }
        if entry.isDirectory && !entry.isPackage {
            if category != .children {
                categoryBar.select(index: 0, animated: true)
            }
            openDirectory(entry.url)
        } else {
            onOpenInWorkspace?(entry.url.deletingLastPathComponent(), [entry.url])
        }
    }

    private func buildContextMenu(for targetEntries: [DirectorySpaceReport.Entry]) -> NSMenu {
        let menu = NSMenu()
        if let first = targetEntries.first {
            if first.isDirectory && !first.isPackage {
                let drill = NSMenuItem(title: L("进入此目录分析", "Analyze This Folder"), action: #selector(contextDrillDown(_:)), keyEquivalent: "")
                drill.target = self
                drill.representedObject = first.url
                menu.addItem(drill)
            }
            let reveal = NSMenuItem(title: L("在新标签页中定位", "Reveal in New Tab"), action: #selector(contextReveal(_:)), keyEquivalent: "")
            reveal.target = self
            reveal.representedObject = first.url
            menu.addItem(reveal)

            let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(contextCopyPath(_:)), keyEquivalent: "")
            copyPath.target = self
            copyPath.representedObject = targetEntries.map(\.url)
            menu.addItem(copyPath)

            menu.addItem(.separator())
            let trash = NSMenuItem(title: L("移到废纸篓", "Move to Trash"), action: #selector(contextTrash(_:)), keyEquivalent: "")
            trash.target = self
            trash.representedObject = targetEntries
            menu.addItem(trash)
        }
        return menu
    }

    @objc private func contextDrillDown(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openDirectory(url)
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onOpenInWorkspace?(url.deletingLastPathComponent(), [url])
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let urls = sender.representedObject as? [URL] else { return }
        FileOperations.copyPathsToPasteboard(urls, namesOnly: false)
    }

    @objc private func contextTrash(_ sender: NSMenuItem) {
        guard let targetEntries = sender.representedObject as? [DirectorySpaceReport.Entry] else { return }
        moveEntriesToTrash(targetEntries)
    }

    @objc private func rowCheckToggled(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard entries.indices.contains(row) else { return }
        let url = entries[row].url.standardizedFileURL
        if sender.state == .on {
            checkedURLs.insert(url)
        } else {
            checkedURLs.remove(url)
        }
        updateCleanupBar()
    }

    @objc private func settingsDidChange() {
        categoryBar.updateTitles(Self.allCategoryTitles)
        tableView.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
        buildPreviewView.syncRowHeight()
        appUninstallerView.syncRowHeight()
        orphanLeftoversView.syncRowHeight()
        refreshUI()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === filterField else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            if !filterText.isEmpty || !filterField.stringValue.isEmpty {
                filterText = ""
                filterField.stringValue = ""
                refreshUI()
            }
            view.window?.makeFirstResponder(tableView)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            view.window?.makeFirstResponder(tableView)
            return true
        default:
            return false
        }
    }

    @objc private func directoryContentsChanged(_ note: Notification) {
        guard let changed = note.object as? URL else { return }
        spaceAnalysis.invalidate(containing: changed)
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let urls = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        treemapView.updateSelection(urls)
        updateBuildPreview()
        updateCleanupBar()
        onSelectionChanged?()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let entry = entries[row]

        switch id.rawValue {
        case "check":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(rowCheckToggled(_:)))
                cb.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(cb)
                NSLayoutConstraint.activate([
                    cb.centerXAnchor.constraint(equalTo: v.centerXAnchor),
                    cb.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            if let cb = cell.subviews.first as? NSButton {
                cb.state = checkedURLs.contains(entry.url.standardizedFileURL) ? .on : .off
            }
            return cell

        case "name":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12.5, weight: .regular)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: entry.url.path)
            if category == .children {
                cell.textField?.stringValue = entry.url.lastPathComponent
            } else {
                let parentName = entry.url.deletingLastPathComponent().lastPathComponent
                cell.textField?.stringValue = "\(entry.url.lastPathComponent)  ·  \(parentName)"
            }
            cell.toolTip = entry.url.path
            return cell

        case "meta":
            if category == .buildProducts, let activity = entry.projectActivity {
                let badgeID = NSUserInterfaceItemIdentifier("metaBadge")
                let badge = (tableView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
                badge.identifier = badgeID
                let color: NSColor
                switch activity {
                case .active: color = .systemOrange
                case .idle: color = .systemGreen
                case .unknown: color = .secondaryLabelColor
                }
                badge.configure(text: entry.buildAgeDetailText(), color: color, tooltip: entry.buildAgeTooltipText())
                return badge
            }
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            cell.identifier = id
            cell.font = .systemFont(ofSize: 11, weight: .medium)
            cell.lineBreakMode = .byTruncatingTail
            if let modified = entry.modified {
                let days = max(0, Calendar.current.dateComponents([.day], from: modified, to: Date()).day ?? 0)
                cell.stringValue = "\(FileItem.formattedDate(modified)) · \(DirectorySpaceReport.Entry.formattedDaysAgo(days))"
                cell.toolTip = L("修改时间：\(FileItem.formattedDate(modified))（距今 \(days) 天）", "Modified: \(FileItem.formattedDate(modified)) (\(days)d ago)")
                cell.textColor = .secondaryLabelColor
            } else {
                cell.stringValue = "—"
                cell.toolTip = nil
                cell.textColor = .secondaryLabelColor
            }
            return cell

        case "size":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SpaceTabSizeCell) ?? SpaceTabSizeCell()
            cell.identifier = id
            cell.sizeLabel.stringValue = entry.measuredSize
            let viewedBytes = spaceAnalysis.report?.bytes ?? 0
            let total = max(viewedBytes > 0 ? viewedBytes : (spaceAnalysis.progress?.bytes ?? 1), 1)
            let pct = Double(entry.bytes ?? 0) / Double(total) * 100
            cell.percentLabel.stringValue = pct >= 0.1 ? String(format: "%.1f%%", pct) : "<0.1%"
            cell.bar.fraction = Double(entry.bytes ?? 0) / Double(maximumBytes)
            cell.toolTip = entry.measuredSize
            return cell

        default:
            return nil
        }
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        switch tableColumn.identifier.rawValue {
        case "meta":
            if category == .buildProducts {
                presentBuildStatusColumnMenu(for: tableColumn)
            } else {
                tableSortMode = (tableSortMode == .ageDesc) ? .ageAsc : .ageDesc
                refreshUI()
            }
        case "size":
            tableSortMode = (tableSortMode == .sizeDesc) ? .sizeAsc : .sizeDesc
            refreshUI()
        case "name":
            tableSortMode = (tableSortMode == .nameAsc) ? .sizeDesc : .nameAsc
            refreshUI()
        default:
            break
        }
    }

    private func presentBuildStatusColumnMenu(for column: NSTableColumn) {
        let menu = NSMenu()
        let filterItems: [(title: String, filter: BuildStatusFilter)] = [
            (L("全部状态", "All Statuses"), .all),
            (L("仅看闲置（推荐清理）", "Idle Only (Recommended)"), .idleOnly),
            (L("仅看近期活跃", "Active Only"), .activeOnly)
        ]
        for (idx, item) in filterItems.enumerated() {
            let mi = NSMenuItem(title: item.title, action: #selector(selectBuildStatusFilter(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = idx
            mi.state = (buildStatusFilter == item.filter) ? .on : .off
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let sortOldest = NSMenuItem(title: L("按闲置天数排序（最久优先）", "Sort by Oldest First"), action: #selector(sortBuildByOldest), keyEquivalent: "")
        sortOldest.target = self
        sortOldest.state = (tableSortMode == .ageDesc) ? .on : .off
        menu.addItem(sortOldest)

        let sortNewest = NSMenuItem(title: L("按活跃时间排序（最近优先）", "Sort by Most Recent"), action: #selector(sortBuildByNewest), keyEquivalent: "")
        sortNewest.target = self
        sortNewest.state = (tableSortMode == .ageAsc) ? .on : .off
        menu.addItem(sortNewest)

        let sortSize = NSMenuItem(title: L("按占用大小排序", "Sort by Size"), action: #selector(sortBuildBySize), keyEquivalent: "")
        sortSize.target = self
        sortSize.state = (tableSortMode == .sizeDesc) ? .on : .off
        menu.addItem(sortSize)

        if let headerView = tableView.headerView {
            let colIdx = tableView.column(withIdentifier: column.identifier)
            let rect = colIdx >= 0 ? headerView.headerRect(ofColumn: colIdx) : headerView.bounds
            menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.maxY + 2), in: headerView)
        }
    }

    @objc private func selectBuildStatusFilter(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: buildStatusFilter = .idleOnly
        case 2: buildStatusFilter = .activeOnly
        default: buildStatusFilter = .all
        }
        refreshUI()
    }

    @objc private func sortBuildByOldest() {
        tableSortMode = .ageDesc
        refreshUI()
    }

    @objc private func sortBuildByNewest() {
        tableSortMode = .ageAsc
        refreshUI()
    }

    @objc private func sortBuildBySize() {
        tableSortMode = .sizeDesc
        refreshUI()
    }

    private func updateBuildPreview() {
        guard category == .buildProducts else { return }
        guard let selected = selectedSpaceEntries.first else {
            buildPreviewView.showEmpty(message: L("点击左侧构建产物目录，即可查看其内部子项与占用大小", "Select a build candidate to inspect its contents and sizes"))
            return
        }
        if let cachedSub = spaceAnalysis.report?.treeIndex?.report(for: selected.url) {
            let children = cachedSub.ranking(.children).entries
            buildPreviewView.display(parent: selected, children: children, totalBytes: max(selected.bytes ?? cachedSub.bytes, 1))
        } else {
            // Live fallback while scan is still in progress: list direct children immediately
            let rawItems = (try? DirectoryReader.items(at: selected.url)) ?? []
            let fallbackEntries: [DirectorySpaceReport.Entry] = rawItems.map { item in
                let bytes = item.fileSize ?? FolderSizeCalculator.shared.cachedSize(for: item.url, modifiedAt: item.modificationDate)
                return DirectorySpaceReport.Entry(
                    url: item.url,
                    isDirectory: item.isDirectory,
                    isPackage: item.isPackage,
                    modified: item.modificationDate,
                    identity: nil,
                    bytes: bytes,
                    state: bytes == nil ? .partial : .complete
                )
            }.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            buildPreviewView.display(parent: selected, children: fallbackEntries, totalBytes: max(selected.bytes ?? 1, 1))
        }
    }
}

// MARK: - Build Candidate Contents Preview Panel

@MainActor
private final class SpaceBuildContentsPreviewView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let card = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let drillButton = SpacePillButton(title: L("深入分析", "Drill Down"), symbol: "arrow.down.right.circle", tone: .accent)
    private let headerSeparator = NSBox()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private var parentEntry: DirectorySpaceReport.Entry?
    private var childEntries: [DirectorySpaceReport.Entry] = []
    private var totalBytes: Int64 = 1
    private var maxBytes: Int64 = 1

    var onDrillDown: ((URL) -> Void)?
    var onRevealFile: ((URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    func syncRowHeight() {
        tableView.rowHeight = max(26, AppSettings.shared.listRowHeight)
    }

    private func setup() {
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 22).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 22).isActive = true

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        metaLabel.font = .systemFont(ofSize: 11)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingMiddle
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        drillButton.target = self
        drillButton.action = #selector(drillDownClicked)
        drillButton.setContentHuggingPriority(.required, for: .horizontal)

        let textStack = NSStackView(views: [titleLabel, metaLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let headerStack = NSStackView(views: [iconView, textStack, drillButton])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        headerSeparator.boxType = .separator
        headerSeparator.translatesAutoresizingMaskIntoConstraints = false

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("childName"))
        nameCol.title = L("目录内容", "Contents")
        nameCol.minWidth = 120
        nameCol.width = 200
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("childSize"))
        sizeCol.title = L("大小", "Size")
        sizeCol.minWidth = 85
        sizeCol.width = 110
        sizeCol.resizingMask = .userResizingMask

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(sizeCol)
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.style = .plain
        tableView.rowHeight = max(26, AppSettings.shared.listRowHeight)
        tableView.backgroundColor = .clear
        tableView.cornerView = NSView()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(rowDoubleClicked)

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(headerStack)
        card.addSubview(headerSeparator)
        card.addSubview(scrollView)
        card.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            headerStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            headerStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            headerSeparator.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 8),
            headerSeparator.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            headerSeparator.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: card.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: card.leadingAnchor, constant: 20),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -20)
        ])
    }

    func showEmpty(message: String) {
        parentEntry = nil
        childEntries = []
        iconView.image = NSImage(systemSymbolName: "folder.badge.questionmark", accessibilityDescription: nil)
        titleLabel.stringValue = L("构建目录内容预览", "Build Folder Contents")
        metaLabel.stringValue = ""
        drillButton.isHidden = true
        emptyLabel.stringValue = message
        emptyLabel.isHidden = false
        scrollView.isHidden = true
        tableView.reloadData()
    }

    func display(parent: DirectorySpaceReport.Entry, children: [DirectorySpaceReport.Entry], totalBytes: Int64) {
        self.parentEntry = parent
        self.childEntries = children
        self.totalBytes = max(totalBytes, 1)
        self.maxBytes = max(children.first?.bytes ?? 1, 1)

        iconView.image = NSWorkspace.shared.icon(forFile: parent.url.path)
        let parentFolder = parent.url.deletingLastPathComponent().lastPathComponent
        titleLabel.stringValue = "\(parent.url.lastPathComponent)  (\(parentFolder))  ·  \(parent.measuredSize)"
        titleLabel.toolTip = parent.url.path
        let ageLine = parent.buildAgeDetailText()
        metaLabel.stringValue = L("\(ageLine) · 共 \(children.count) 个直接子项", "\(ageLine) · \(children.count) direct items")
        metaLabel.toolTip = parent.buildAgeTooltipText()
        drillButton.isHidden = false

        if children.isEmpty {
            emptyLabel.stringValue = L("该目录为空或暂无可读取子项", "Folder is empty or unreadable")
            emptyLabel.isHidden = false
            scrollView.isHidden = true
        } else {
            emptyLabel.isHidden = true
            scrollView.isHidden = false
        }
        tableView.reloadData()
    }

    @objc private func drillDownClicked() {
        guard let url = parentEntry?.url else { return }
        onDrillDown?(url)
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard childEntries.indices.contains(row) else { return }
        let item = childEntries[row]
        if item.isDirectory && !item.isPackage {
            onDrillDown?(item.url)
        } else {
            onRevealFile?(item.url)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { childEntries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard childEntries.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let entry = childEntries[row]

        if id.rawValue == "childName" {
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 15),
                    iv.heightAnchor.constraint(equalToConstant: 15),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: entry.url.path)
            cell.textField?.stringValue = entry.url.lastPathComponent
            cell.toolTip = entry.url.path
            return cell
        }

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SpaceTabSizeCell) ?? SpaceTabSizeCell()
        cell.identifier = id
        if let bytes = entry.bytes {
            cell.sizeLabel.stringValue = FileItem.formattedSize(bytes)
            let pct = Double(bytes) / Double(totalBytes) * 100
            cell.percentLabel.stringValue = pct >= 0.1 ? String(format: "%.1f%%", pct) : "<0.1%"
            cell.bar.fraction = Double(bytes) / Double(maxBytes)
        } else {
            cell.sizeLabel.stringValue = L("—", "—")
            cell.percentLabel.stringValue = ""
            cell.bar.fraction = 0
        }
        return cell
    }
}

private final class SpaceTabSizeCell: NSTableCellView {
    let sizeLabel = NSTextField(labelWithString: "")
    let percentLabel = NSTextField(labelWithString: "")
    let bar = VolumeCapacityBar()

    init() {
        super.init(frame: .zero)
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.alignment = .right
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        percentLabel.textColor = .secondaryLabelColor
        percentLabel.alignment = .left

        let topRow = NSStackView(views: [percentLabel, NSView(), sizeLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY

        let stack = NSStackView(views: [topRow, bar])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bar.heightAnchor.constraint(equalToConstant: 3)
        ])
    }

    required init?(coder: NSCoder) { nil }
}

// MARK: - Spacedrive-Inspired Pill Button & Status Badge

final class SpacePillButton: NSButton {
    enum Tone {
        case subtle
        case accent
        case destructive
    }

    var tone: Tone {
        didSet { updateStyle() }
    }

    private var isHovered = false {
        didSet { if oldValue != isHovered { updateStyle() } }
    }
    private var trackingRef: NSTrackingArea?

    override var isEnabled: Bool {
        didSet { updateStyle() }
    }

    override var title: String {
        didSet {
            updateStyle()
            invalidateIntrinsicContentSize()
        }
    }

    init(title: String = "", symbol: String? = nil, tone: Tone = .subtle) {
        self.tone = tone
        super.init(frame: .zero)
        self.isBordered = false
        self.bezelStyle = .inline
        self.font = .systemFont(ofSize: 11.5, weight: .medium)
        self.imagePosition = symbol != nil ? .imageLeading : .noImage
        self.imageHugsTitle = true
        self.wantsLayer = true
        self.layer?.cornerRadius = 7
        self.layer?.borderWidth = 1
        self.title = title
        if let symbol {
            setSymbol(symbol)
        }
        self.translatesAutoresizingMaskIntoConstraints = false
        self.heightAnchor.constraint(equalToConstant: 26).isActive = true
        updateStyle()
    }

    required init?(coder: NSCoder) { nil }

    func setSymbol(_ name: String) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        self.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        self.imagePosition = .imageLeading
        updateStyle()
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        let horizontalPad: CGFloat = (image != nil) ? 18 : 16
        return NSSize(width: max(base.width + horizontalPad, 30), height: 26)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    private func updateStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fg: NSColor
            let bg: NSColor
            let border: NSColor

            if !isEnabled {
                fg = NSColor.labelColor.withAlphaComponent(0.32)
                bg = NSColor.labelColor.withAlphaComponent(isDark ? 0.04 : 0.03)
                border = NSColor.separatorColor.withAlphaComponent(0.30)
            } else {
                switch tone {
                case .subtle:
                    fg = .labelColor
                    bg = NSColor.labelColor.withAlphaComponent(isHovered ? (isDark ? 0.14 : 0.10) : (isDark ? 0.075 : 0.055))
                    border = NSColor.separatorColor.withAlphaComponent(isHovered ? 0.75 : 0.48)
                case .accent:
                    fg = isDark ? NSColor.white : NSColor.controlAccentColor
                    bg = NSColor.controlAccentColor.withAlphaComponent(isHovered ? (isDark ? 0.36 : 0.22) : (isDark ? 0.24 : 0.14))
                    border = NSColor.controlAccentColor.withAlphaComponent(isHovered ? 0.65 : 0.42)
                case .destructive:
                    fg = .white
                    bg = NSColor.systemRed.withAlphaComponent(isHovered ? 0.98 : 0.86)
                    border = NSColor.systemRed.withAlphaComponent(isHovered ? 1.0 : 0.90)
                }
            }

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = border.cgColor
            CATransaction.commit()
            contentTintColor = fg
            let weight: NSFont.Weight = (tone == .destructive || tone == .accent) ? .semibold : .medium
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: weight),
                .foregroundColor: fg
            ]
            attributedTitle = NSAttributedString(string: title, attributes: attrs)
        }
    }
}

/// Spacedrive-style category switcher with a smooth sliding active pill indicator.
@MainActor
private final class SpaceCategoryPillBar: NSView {
    private let indicator = NSView()
    private let stack = NSStackView()
    private var buttons: [NSButton] = []
    private(set) var selectedIndex: Int = 0
    var onSelect: ((Int) -> Void)?

    init(titles: [String]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 6
        indicator.layer?.borderWidth = 0.75
        addSubview(indicator)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])

        for (idx, title) in titles.enumerated() {
            let btn = NSButton()
            btn.title = title
            btn.tag = idx
            btn.isBordered = false
            btn.bezelStyle = .inline
            btn.font = .systemFont(ofSize: 12, weight: .medium)
            btn.target = self
            btn.action = #selector(itemClicked(_:))
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
            buttons.append(btn)
            stack.addArrangedSubview(btn)
        }

        updateAppearance()
        updateButtonStyles()
    }

    required init?(coder: NSCoder) { nil }

    func updateTitles(_ titles: [String]) {
        for (idx, title) in titles.enumerated() where buttons.indices.contains(idx) {
            buttons[idx].title = title
        }
        updateButtonStyles()
        needsLayout = true
    }

    func select(index: Int, animated: Bool) {
        guard buttons.indices.contains(index) else { return }
        selectedIndex = index
        updateButtonStyles()
        positionIndicator(animated: animated)
    }

    override func layout() {
        super.layout()
        positionIndicator(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
        updateButtonStyles()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.06 : 0.045).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
            indicator.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.88 : 0.92).cgColor
            indicator.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    private func updateButtonStyles() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (idx, btn) in buttons.enumerated() {
                let isSelected = (idx == selectedIndex)
                let color: NSColor = isSelected ? .white : .secondaryLabelColor
                let weight: NSFont.Weight = isSelected ? .semibold : .medium
                btn.attributedTitle = NSAttributedString(string: "  \(btn.title.trimmingCharacters(in: .whitespaces))  ", attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: weight),
                    .foregroundColor: color
                ])
            }
        }
    }

    private func positionIndicator(animated: Bool) {
        guard buttons.indices.contains(selectedIndex) else { return }
        stack.layoutSubtreeIfNeeded()
        let targetFrame = stack.convert(buttons[selectedIndex].frame, to: self)
        guard targetFrame.width > 0 else { return }
        if animated && indicator.frame.width > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                indicator.animator().frame = targetFrame
            }
        } else {
            indicator.frame = targetFrame
        }
    }

    @objc private func itemClicked(_ sender: NSButton) {
        guard sender.tag != selectedIndex else { return }
        select(index: sender.tag, animated: true)
        onSelect?(sender.tag)
    }
}

final class SpaceStatusBadgeCell: NSTableCellView {
    private let pill = NSView()
    private let label = NSTextField(labelWithString: "")
    private var badgeColor: NSColor = .secondaryLabelColor

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    init() {
        super.init(frame: .zero)
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 5
        pill.layer?.borderWidth = 0.75
        pill.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        pill.addSubview(label)
        addSubview(pill)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -2),

            pill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            pill.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(text: String, color: NSColor, tooltip: String?) {
        label.stringValue = text
        badgeColor = color
        toolTip = tooltip
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isEmphasized = (backgroundStyle == .emphasized)
            if isEmphasized {
                pill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
                pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
                label.textColor = .white
            } else {
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                pill.layer?.backgroundColor = badgeColor.withAlphaComponent(isDark ? 0.18 : 0.12).cgColor
                pill.layer?.borderColor = badgeColor.withAlphaComponent(isDark ? 0.36 : 0.28).cgColor
                label.textColor = badgeColor
            }
        }
    }
}

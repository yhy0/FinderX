import AppKit
import Foundation

@MainActor
func fileDropOperation(_ info: NSDraggingInfo) -> NSDragOperation {
    if info.draggingPasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil) {
        return .copy
    }
    let allowed = info.draggingSourceOperationMask
    // External sources receive the final drag operation before a queued transfer completes.
    if info.draggingSource != nil, !NSEvent.modifierFlags.contains(.option), allowed.contains(.move) {
        return .move
    }
    return allowed.contains(.copy) ? .copy : []
}

final class FileNode: NSObject {
    var item: FileItem
    let lowercaseName: String
    var children: [FileNode]?
    var childrenError: Error?
    var childrenLoadOperation: Operation?
    var childrenLoadID: UUID?
    var requestedExpanded = false
    deinit { childrenLoadOperation?.cancel() }

    init(item: FileItem) {
        self.item = item
        lowercaseName = item.name.lowercased()
    }
}

final class FileOutlineView: NSOutlineView {
    var onActivate: (() -> Void)?
    var onDoubleClickEmpty: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var contextMenuProvider: ((_ clickedRow: Int) -> NSMenu?)?
    var keyDownHandler: ((_ event: NSEvent) -> Bool)?

    private var hoveredRow: Int = -1 {
        didSet {
            guard oldValue != hoveredRow else { return }
            if oldValue >= 0, oldValue < numberOfRows {
                setNeedsDisplay(rect(ofRow: oldValue))
            }
            if hoveredRow >= 0, hoveredRow < numberOfRows {
                setNeedsDisplay(rect(ofRow: hoveredRow))
            }
        }
    }
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&hoverTrackingArea, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect])
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let r = row(at: pt)
        hoveredRow = (r >= 0 && r < numberOfRows) ? r : -1
    }

    override func mouseExited(with event: NSEvent) {
        hoveredRow = -1
    }

    override func reloadData() {
        hoveredRow = -1
        super.reloadData()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        onAppearanceChanged?()
    }

    enum FileCommand { case cut, copy, paste, information }
    var onFileCommand: ((FileCommand) -> Void)?

    @objc func cut(_ sender: Any?) { onFileCommand?(.cut) }
    @objc func copy(_ sender: Any?) { onFileCommand?(.copy) }
    @objc func paste(_ sender: Any?) { onFileCommand?(.paste) }
    @objc func showInformation(_ sender: Any?) { onFileCommand?(.information) }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, row(at: point) < 0 {
            onDoubleClickEmpty?()
            return
        }
        super.mouseDown(with: event)
    }

    override func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        // The AppKit conformance declares this optional callback, but not every
        // macOS superclass implements it (NSOutlineView does not on macOS 27).
        if NSOutlineView.instancesRespond(to: #selector(NSDraggingSource.draggingSession(_:movedTo:))) {
            super.draggingSession(session, movedTo: screenPoint)
        }
        FileShelfController.shared.nativeFileDragMoved(session)
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var rect = super.frameOfOutlineCell(atRow: row)
        if rect.width > 0 {
            rect.origin.x += 4
        }
        return rect
    }

    override func drawBackground(inClipRect clipRect: NSRect) {
        super.drawBackground(inClipRect: clipRect)
        let isDark = isDarkAppearance
        let isLiquidGlass = AppSettings.shared.backgroundMaterial == .liquidGlass
        let zebraColor: NSColor = isDark
            ? NSColor.white.withAlphaComponent(isLiquidGlass ? 0.052 : 0.042)
            : NSColor.black.withAlphaComponent(isLiquidGlass ? 0.032 : 0.040)
        let horizontalInset: CGFloat = 6
        let verticalInset: CGFloat = 1.5
        let cornerRadius: CGFloat = 7

        let step = rowHeight + intercellSpacing.height
        guard step > 0 else { return }

        let existingRows = numberOfRows
        guard existingRows > 0 else { return }
        let firstRow = max(0, Int(floor(clipRect.minY / step)))
        guard firstRow < existingRows else { return }
        let lastRow = min(existingRows - 1, max(firstRow, Int(ceil(clipRect.maxY / step))))

        for row in firstRow...lastRow {
            if selectedRowIndexes.contains(row) { continue }
            let rowRect = rect(ofRow: row)
            guard rowRect.intersects(clipRect) else { continue }

            let pillRect = rowRect.insetBy(dx: horizontalInset, dy: verticalInset)
            guard pillRect.width > 0, pillRect.height > 0 else { continue }
            let path = NSBezierPath(roundedRect: pillRect, xRadius: cornerRadius, yRadius: cornerRadius)

            if row < existingRows,
               let node = item(atRow: row) as? FileNode,
               let tagColor = FinderTagStore.primaryColor(for: node.item.tagNames) {
                let alpha: CGFloat = (row == hoveredRow) ? (isDark ? 0.22 : 0.16) : (isDark ? 0.14 : 0.10)
                tagColor.withAlphaComponent(alpha).setFill()
                path.fill()
            } else if row < existingRows && row == hoveredRow {
                let hoverFill = isDark
                    ? NSColor.white.withAlphaComponent(isLiquidGlass ? 0.10 : 0.085)
                    : NSColor.black.withAlphaComponent(isLiquidGlass ? 0.055 : 0.06)
                hoverFill.setFill()
                path.fill()
                let hoverBorder = isDark
                    ? NSColor.white.withAlphaComponent(0.12)
                    : NSColor.black.withAlphaComponent(0.08)
                hoverBorder.setStroke()
                path.lineWidth = 0.6
                path.stroke()
            } else if !row.isMultiple(of: 2) {
                zebraColor.setFill()
                path.fill()
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onActivate?()
        super.rightMouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onActivate?()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0 {
            if !selectedRowIndexes.contains(row) {
                selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else {
            deselectAll(nil)
        }
        return contextMenuProvider?(row)
    }

    override func keyDown(with event: NSEvent) {
        if keyDownHandler?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}

/// Translucent table header view that blends cleanly over Liquid Glass panes instead of
/// drawing AppKit's default opaque controlBackgroundColor strip.
private final class TranslucentTableHeaderView: NSTableHeaderView {
    override var isOpaque: Bool { false }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let clip = superview as? NSClipView {
            clip.drawsBackground = false
            clip.backgroundColor = .clear
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = isDarkAppearance
        let wash = isDark
            ? NSColor.white.withAlphaComponent(0.032)
            : NSColor.black.withAlphaComponent(0.022)
        wash.setFill()
        dirtyRect.fill()

        let bottomLine = NSRect(x: dirtyRect.minX, y: bounds.maxY - 0.5, width: dirtyRect.width, height: 0.5)
        NSColor.separatorColor.withAlphaComponent(isDark ? 0.35 : 0.28).setFill()
        bottomLine.fill()

        guard let tableView else { return }
        let activeSort = tableView.sortDescriptors.first
        let columns = tableView.tableColumns
        let dividerColor = NSColor.separatorColor.withAlphaComponent(isDark ? 0.30 : 0.24)
        let titlePara = NSMutableParagraphStyle()
        titlePara.lineBreakMode = .byTruncatingTail

        for (index, column) in columns.enumerated() {
            let rect = headerRect(ofColumn: index)
            guard rect.intersects(dirtyRect), rect.width > 1 else { continue }

            let isSorted = activeSort?.key == column.identifier.rawValue
            let chevronWidth: CGFloat = isSorted ? 14 : 0
            let textRect = NSRect(
                x: rect.minX + 8,
                y: rect.minY + floor((rect.height - 15) * 0.5),
                width: max(0, rect.width - 14 - chevronWidth),
                height: 15
            )
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: isSorted ? .semibold : .medium),
                .foregroundColor: isSorted ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .paragraphStyle: titlePara
            ]
            (column.title as NSString).draw(in: textRect, withAttributes: attrs)

            if isSorted, let ascending = activeSort?.ascending {
                let symbol = ascending ? "chevron.up" : "chevron.down"
                let cfg = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))
                if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                    let size = img.size
                    let iconRect = NSRect(
                        x: rect.maxX - size.width - 8,
                        y: rect.midY - size.height * 0.5,
                        width: size.width,
                        height: size.height
                    )
                    img.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
                }
            }

            if index < columns.count - 1 {
                let sepRect = NSRect(x: rect.maxX - 0.5, y: rect.minY + 5, width: 0.5, height: max(0, rect.height - 10))
                dividerColor.setFill()
                sepRect.fill()
            }
        }
    }
}



/// Lightweight in-card header/status row replacing the floating glass capsules.
final class PaneChromeRowView: NSView {
    let contentContainer = NSView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentContainer)
        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setSoftAccentTint(_ active: Bool, animated: Bool = true) {}
}

/// Borderless icon button that stays light at rest and shows a soft rounded pill on hover.
final class PaneHeaderIconButton: NSButton {
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingAreaRef, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect])
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true; updateHoverFill() }
    override func mouseExited(with event: NSEvent) { isHovered = false; updateHoverFill() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHoverFill()
    }
    private func updateHoverFill() {
        wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            let show = isHovered && isEnabled
            layer?.cornerRadius = 6
            layer?.cornerCurve = .continuous
            let color: NSColor = dark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.06)
            layer?.backgroundColor = show ? color.cgColor : NSColor.clear.cgColor
        }
    }
}

final class FilePaneViewController: NSViewController,
                                    NSOutlineViewDataSource,
                                    NSOutlineViewDelegate,
                                    NSSearchFieldDelegate,
                                    WorkspaceContextMenuActionHandler {

    enum PaneMode: Equatable {
        case directory(URL)
        case recents
        case tag(String)

        var displayTitle: String {
            switch self {
            case .directory(let url): return url.lastPathComponent
            case .recents: return L("最近使用", "Recents")
            case .tag(let name): return L("标签：\(name)", "Tag: \(name)")
            }
        }
    }

    enum BrowsingMode: CaseIterable {
        case list, thumbnails, space

        var title: String {
            switch self {
            case .list: return L("列表", "List")
            case .thumbnails: return L("缩略图", "Thumbnails")
            case .space: return L("空间用量", "Space Usage")
            }
        }

        var symbol: String {
            switch self {
            case .list: return "list.bullet"
            case .thumbnails: return "square.grid.2x2"
            case .space: return "chart.bar.xaxis"
            }
        }
    }

    private static let columns: [(type: FileSortColumn, width: CGFloat, minimumWidth: CGFloat)] = [
        (.name, 220, 120),
        (.dateModified, 125, 90),
        (.size, 75, 55),
        (.kind, 95, 65)
    ]
    private static let tableSpacing = NSSize(width: 10, height: 2)

    static var preferredListWidth: CGFloat {
        columns.reduce(0) { $0 + $1.width + tableSpacing.width }
            + NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
    }

    let paneIndex: Int
    var onActivate: ((FilePaneViewController) -> Void)?
    var onDirectoryChanged: ((FilePaneViewController, URL) -> Void)?
    var onInspectionChanged: ((FilePaneViewController) -> Void)?
    var onOpenSpaceTab: ((URL) -> Void)?
    var onUninstallApp: ((URL) -> Void)?
    var onCycleNextPane: ((FilePaneViewController) -> Void)?
    var onToggleFocusZoom: ((FilePaneViewController) -> Void)?

    private(set) var browsingMode: BrowsingMode = AppStorage.filePaneBrowsingModeRaw == 1 ? .thumbnails : .list
    let spaceAnalysis = PaneSpaceAnalysis()
    private var thumbnails: PaneThumbnailsView?
    private(set) var paneMode: PaneMode
    private(set) var currentDirectory: URL
    private(set) var sortColumn: FileSortColumn = AppStorage.filePaneSortColumnRaw.flatMap(FileSortColumn.init(rawValue:)) ?? .dateModified
    private(set) var sortAscending: Bool = AppStorage.filePaneSortAscending ?? false
    private(set) var showHiddenFiles: Bool = AppSettings.shared.showHiddenFilesGlobal {
        didSet { if oldValue != showHiddenFiles { sortedNodes = nil } }
    }

    private let folderSizeSubscriber = UUID()
    private let folderSizes: FolderSizeCalculator
    private let folderSizesEnabled: () -> Bool
    private var folderSizeDemandPaths: Set<String> = []
    private var folderSizeDemandWork: DispatchWorkItem?
    private var sizeSortDebounceWork: DispatchWorkItem?
    private static let maxSizeSortPrewarmFolders = 120
    private var allItems: [FileItem] = [] {
        didSet { sortedNodes = nil }
    }
    private var sortedNodes: [FileNode]?
    private var rootNodes: [FileNode] = []
    private var filterText: String = ""
    private var filterClickMonitor: Any?

    private var backHistory: [URL] = []
    private var forwardHistory: [URL] = []
    private var directoryObservation: (url: URL, token: UUID)?
    private var updatesPaused = false
    private var presentationActive = true
    private var deferredDirectorySnapshot: DirectoryContents.Snapshot?
    private struct SuspendedBrowsingState {
        let url: URL
        let selected: [URL]
        let expanded: [URL]
        let listOrigin: NSPoint
        let gridOrigin: NSPoint?
    }
    private var suspendedBrowsingState: SuspendedBrowsingState?
    private var directoryError: Error?
    private var isLoadingDirectory = false
    private var isCurrentDirectoryRemote = false
    private var isCurrentDirectoryCloud = false
    /// Set when navigation clears the list before the new directory's rows exist; the
    /// scroll-to-top is repeated after layout so a synchronous cached snapshot cannot
    /// leave the previous directory's scroll offset behind.
    private var pendingNavigationScrollToTop = false
    private var cloudEnrichmentGeneration: UInt64 = 0
    private let directoryUsage: DirectoryUsageStore
    private var pendingUsageVisit: URL?
    private var pendingSelection: [URL]?
    private var pendingExpansion: [URL] = []
    private var pendingRenameURL: URL?
    private var pendingArrivalHighlightURLs: Set<URL> = []
    private var pendingArrivalDeadline: CFTimeInterval = 0
    private var virtualQuery: NSMetadataQuery?
    private var virtualQueryFailed = false
    private var virtualResultCount: Int?
    private var virtualGathering = false
    private var statusToastTimer: Timer?
    private var capacityQueryID: UUID?
    private var capacityOperation: Operation?
    private var capacityCache: (url: URL, text: String, checkedAt: TimeInterval)?
    private static let capacityQueue: OperationQueue = {
        let queue = OperationQueue(); queue.name = "FinderX.VolumeCapacity"; queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility; return queue
    }()
    private static let childReadQueue: OperationQueue = {
        let queue = OperationQueue(); queue.name = "FinderX.OutlineChildren"; queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated; return queue
    }()
    private var batchRenameSheet: BatchRenameSheet?
    private var renameEditor: (item: FileItem, field: NSTextField, ancestors: [URL])?
    private var refreshAfterEditing = false
    private var sharingPicker: NSSharingServicePicker?
    private var archiveSheet: ArchiveOperationSheet?
    private weak var springLoadTarget: FileNode?
    private var springLoadWorkItem: DispatchWorkItem?

    var canGoBack: Bool { !backHistory.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }

    var showsFocusBorder: Bool = true {
        didSet {
            guard oldValue != showsFocusBorder else { return }
            updateActiveAppearance()
        }
    }

    var isActivePane: Bool = false {
        didSet {
            guard oldValue != isActivePane else { return }
            if !isActivePane { hideFilterField() }
            updateActiveAppearance()
        }
    }

    /// Smart visual focus: subtly recedes inactive panes in multi-pane mode using
    /// pure composited layer opacity (zero blur recalculation, zero timers).
    var isInactiveReceded: Bool = false {
        didSet {
            guard oldValue != isInactiveReceded else { return }
            updateActiveAppearance()
        }
    }

    // UI Components
    private static let floatingTopInset: CGFloat = 36
    private static let floatingBottomInset: CGFloat = 24

    private let navPill = PaneChromeRowView()
    private let focusBorder = BorderFlowLightView(cornerRadius: LiquidGlassTokens.SplitPane.cornerRadius, restingLineWidth: 1.0, quietRim: true)
    private let backButton = PaneHeaderIconButton()
    private let forwardButton = PaneHeaderIconButton()
    private let breadcrumbBar = BreadcrumbBarView()
    private let filterToggleButton = PaneHeaderIconButton()
    private let moreButton = PaneHeaderIconButton()
    private let focusZoomButton = PaneHeaderIconButton()
    private var focusZoomWidthConstraint: NSLayoutConstraint?
    private let browsingButton = PaneHeaderIconButton()
    private let spaceButton = NSButton()
    private let filterField = FinderSearchField(style: .inline)

    private let scrollView = GlassScrollView()
    private let scrollEdgeMask = CAGradientLayer()
    private let outlineView = FileOutlineView()
    private let paneFluidMotion = PaneFluidMotion()
    private var pendingDirectoryMotion: (url: URL, context: PaneFluidMotion.Context, direction: PaneFluidMotion.Direction)?
    private var isRestoringOutlineExpansion = false

    private let statusPill = PaneChromeRowView()
    private let hiddenToggleButton = PaneHeaderIconButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let chooseFolderButton = NSButton()
    private let openTrashInFinderButton = NSButton()

    // Floating multi-select Liquid Glass action island
    private let selectionActionPill = GlassSurfaceView(role: .floatingPill, cornerRadius: 16, enablesRimGlint: true, allowsNonKeyGlint: true)
    private let selectionCountLabel = NSTextField(labelWithString: "")
    private let selectionShelfButton = NSButton()
    private let selectionRenameButton = NSButton()
    private let selectionCompressButton = NSButton()
    private let selectionCompareButton = NSButton()
    private let selectionTrashButton = NSButton()
    private let selectionClearButton = NSButton()
    private var isSelectionPillVisible = false

    // Floating cross-pane drag intent badge + subtle drop-zone sensing overlay
    private let dragIntentPill = GlassSurfaceView(role: .floatingPill, cornerRadius: 13, enablesRimGlint: false, allowsNonKeyGlint: true)
    private let dragIntentIcon = NSImageView()
    private let dragIntentLabel = NSTextField(labelWithString: "")
    private var dragIntentHideWorkItem: DispatchWorkItem?
    private var lastDragIntentKey: String = ""
    private let dropZoneOverlayLayer = CAShapeLayer()
    private var isDropZoneHighlighted = false
    private var lastDropZoneTint: NSColor?

    private let initialSelection: [URL]
    private let virtualQueryStarter: (NSMetadataQuery) -> Bool

    init(paneIndex: Int, initialURL: URL, initialSelection: [URL] = [],
         virtualQueryStarter: @escaping (NSMetadataQuery) -> Bool = { $0.start() },
         folderSizes: FolderSizeCalculator = .shared,
         folderSizesEnabled: @escaping () -> Bool = { AppSettings.shared.calculateFolderSizes },
         directoryUsage: DirectoryUsageStore? = nil) {
        self.paneIndex = paneIndex
        let std = initialURL.standardizedFileURL
        self.currentDirectory = std
        self.paneMode = .directory(std)
        self.initialSelection = initialSelection.map(\.standardizedFileURL)
        self.virtualQueryStarter = virtualQueryStarter
        self.folderSizes = folderSizes
        self.folderSizesEnabled = folderSizesEnabled
        self.directoryUsage = directoryUsage ?? .shared
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private final class AppearanceObservingRootView: NSView {
        var onAppearanceChanged: (() -> Void)?
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            onAppearanceChanged?()
        }
    }

    override func loadView() {
        // The host assigns the actual pane frame when its split geometry is
        // ready. Native glass may lay out during viewDidLoad, before that
        // assignment; a zero-width root makes the two 8-point insets
        // mathematically impossible and breaks AppKit glass constraints.
        let root = AppearanceObservingRootView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in
            self?.updateActiveAppearance()
        }
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupLayout()
        setupOutlineView()
        setupNotifications()
        spaceAnalysis.onChange = { [weak self] in
            guard let self else { return }
            self.onInspectionChanged?(self)
        }
        if Self.containsHiddenURL(initialSelection) {
            showHiddenFiles = true
        }
        if browsingMode == .thumbnails {
            updateBrowsingPresentation(selection: [])
        }
        loadDirectory(currentDirectory, pushHistory: false, selecting: initialSelection)
    }

    deinit {
        if let observation = directoryObservation {
            Task { @MainActor in DirectoryContents.shared.removeObserver(observation.token, from: observation.url) }
        }
        let sizeOwner = folderSizeSubscriber
        folderSizeDemandWork?.cancel()
        sizeSortDebounceWork?.cancel()
        folderSizes.unsubscribe(sizeOwner)
        let sizeCalculator = folderSizes
        Task { @MainActor in sizeCalculator.releaseWatch(owner: sizeOwner) }
        stopVirtualQuery()
        if let filterClickMonitor { NSEvent.removeMonitor(filterClickMonitor) }
        statusToastTimer?.invalidate()
        springLoadWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - UI Setup

    private func setupLayout() {
        navPill.translatesAutoresizingMaskIntoConstraints = false
        statusPill.translatesAutoresizingMaskIntoConstraints = false
        focusBorder.translatesAutoresizingMaskIntoConstraints = false
        focusBorder.setAccessibilityElement(false)
        configureIconButton(backButton, symbol: "chevron.left", tooltip: L("后退 (⌘[)", "Back (⌘[)"), action: #selector(goBack))
        configureIconButton(forwardButton, symbol: "chevron.right", tooltip: L("前进 (⌘])", "Forward (⌘])"), action: #selector(goForward))
        configureIconButton(filterToggleButton, symbol: "magnifyingglass", tooltip: L("过滤当前目录 (⌘F)", "Filter Folder (⌘F)"), action: #selector(toggleFilterField))
        configureIconButton(moreButton, symbol: "ellipsis", tooltip: L("当前目录更多操作", "More Folder Actions"), action: #selector(showMoreMenu(_:)))
        configureIconButton(focusZoomButton, symbol: "arrow.up.left.and.arrow.down.right", tooltip: L("专注放大当前分区", "Focus Zoom Pane"), action: #selector(focusZoomClicked(_:)))
        focusZoomButton.isHidden = true
        let focusZoomWidth = focusZoomButton.widthAnchor.constraint(equalToConstant: 0)
        focusZoomWidth.isActive = true
        focusZoomWidthConstraint = focusZoomWidth

        configureIconButton(browsingButton, symbol: browsingMode.symbol, tooltip: L("当前分区视图", "Pane View"),
                            action: #selector(showBrowsingMenu(_:)))
        breadcrumbBar.translatesAutoresizingMaskIntoConstraints = false
        breadcrumbBar.onNavigate = { [weak self] url in
            self?.navigate(to: url)
        }
        breadcrumbBar.onActivatePane = { [weak self] in
            guard let self = self else { return }
            self.onActivate?(self)
        }

        filterField.placeholderString = L("筛选文件名", "Filter by Name")
        filterField.delegate = self
        filterField.isHidden = true

        let navContent = navPill.contentContainer
        navContent.addSubview(backButton)
        navContent.addSubview(forwardButton)
        navContent.addSubview(breadcrumbBar)
        navContent.addSubview(filterField)
        navContent.addSubview(filterToggleButton)
        navContent.addSubview(browsingButton)
        navContent.addSubview(focusZoomButton)
        navContent.addSubview(moreButton)

        scrollView.documentView = outlineView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: Self.floatingTopInset, left: 0, bottom: Self.floatingBottomInset, right: 0)
        scrollView.scrollerInsets = NSEdgeInsets(top: Self.floatingTopInset, left: 0, bottom: Self.floatingBottomInset, right: 0)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentView.wantsLayer = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollClipBoundsDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollClipBoundsDidChange),
            name: NSView.frameDidChangeNotification,
            object: scrollView.contentView
        )

        configureIconButton(hiddenToggleButton, symbol: "eye.slash", tooltip: L("显示/隐藏隐藏文件 (⌘⇧.)", "Show/Hide Hidden Files (⌘⇧.)"), action: #selector(toggleHiddenButtonClicked))

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chooseFolderButton.title = L("选择文件夹…", "Choose Folder…")
        chooseFolderButton.bezelStyle = .rounded
        chooseFolderButton.controlSize = .mini
        chooseFolderButton.target = self
        chooseFolderButton.action = #selector(chooseDirectory)
        chooseFolderButton.isHidden = true
        openTrashInFinderButton.title = L("在访达中打开废纸篓", "Open Trash in Finder")
        openTrashInFinderButton.bezelStyle = .rounded
        openTrashInFinderButton.controlSize = .mini
        openTrashInFinderButton.target = self
        openTrashInFinderButton.action = #selector(openTrashInFinderClicked)
        openTrashInFinderButton.toolTip = L("在访达中打开废纸篓，可查看外置磁盘等其他位置的废纸篓项目", "Open the Trash in Finder to also see items from external disks and other locations")
        openTrashInFinderButton.isHidden = true
        spaceButton.title = L("空间", "Space")
        spaceButton.bezelStyle = .inline
        spaceButton.controlSize = .small
        spaceButton.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: nil)
        spaceButton.imagePosition = .imageLeading
        spaceButton.font = .systemFont(ofSize: 10, weight: .medium)
        spaceButton.toolTip = L("分析当前文件夹的空间用量", "Analyze this folder’s space usage")
        spaceButton.target = self
        spaceButton.action = #selector(toggleSpaceView)
        spaceButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let statusContent = NSStackView(views: [statusLabel, chooseFolderButton, openTrashInFinderButton, spaceButton])
        statusContent.alignment = .centerY
        statusContent.translatesAutoresizingMaskIntoConstraints = false

        let statusContainer = statusPill.contentContainer
        statusContainer.addSubview(hiddenToggleButton)
        statusContainer.addSubview(statusContent)

        setupSelectionActionPill()
        setupDragIntentPill()

        // Full-bleed scrollView sits beneath the floating Liquid Glass pills so items glide and refract underneath.
        view.addSubview(scrollView)
        view.addSubview(navPill)
        view.addSubview(dragIntentPill)
        view.addSubview(selectionActionPill)
        view.addSubview(statusPill)
        view.addSubview(focusBorder)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            navPill.topAnchor.constraint(equalTo: view.topAnchor),
            navPill.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navPill.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navPill.heightAnchor.constraint(equalToConstant: 36),

            focusBorder.topAnchor.constraint(equalTo: view.topAnchor),
            focusBorder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            focusBorder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            focusBorder.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            backButton.leadingAnchor.constraint(equalTo: navContent.leadingAnchor, constant: 12),
            backButton.centerYAnchor.constraint(equalTo: navContent.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 24),

            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 2),
            forwardButton.centerYAnchor.constraint(equalTo: navContent.centerYAnchor),
            forwardButton.widthAnchor.constraint(equalToConstant: 24),

            moreButton.trailingAnchor.constraint(equalTo: navContent.trailingAnchor, constant: -12),
            moreButton.centerYAnchor.constraint(equalTo: navContent.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 24),

            focusZoomButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -2),
            focusZoomButton.centerYAnchor.constraint(equalTo: navContent.centerYAnchor),

            browsingButton.trailingAnchor.constraint(equalTo: focusZoomButton.leadingAnchor, constant: -2),
            browsingButton.centerYAnchor.constraint(equalTo: navContent.centerYAnchor),
            browsingButton.widthAnchor.constraint(equalToConstant: 24),

            filterToggleButton.trailingAnchor.constraint(equalTo: browsingButton.leadingAnchor, constant: -4),
            filterToggleButton.centerYAnchor.constraint(equalTo: navContent.centerYAnchor),
            filterToggleButton.widthAnchor.constraint(equalToConstant: 24),

            filterField.leadingAnchor.constraint(equalTo: breadcrumbBar.leadingAnchor),
            filterField.trailingAnchor.constraint(equalTo: breadcrumbBar.trailingAnchor),
            filterField.centerYAnchor.constraint(equalTo: navContent.centerYAnchor),

            breadcrumbBar.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 6),
            breadcrumbBar.trailingAnchor.constraint(equalTo: filterToggleButton.leadingAnchor, constant: -6),
            breadcrumbBar.topAnchor.constraint(equalTo: navContent.topAnchor, constant: 2),
            breadcrumbBar.bottomAnchor.constraint(equalTo: navContent.bottomAnchor, constant: -2),

            statusPill.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusPill.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusPill.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusPill.heightAnchor.constraint(equalToConstant: 24),

            hiddenToggleButton.leadingAnchor.constraint(equalTo: statusContainer.leadingAnchor, constant: 12),
            hiddenToggleButton.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),
            hiddenToggleButton.widthAnchor.constraint(equalToConstant: 24),

            statusContent.leadingAnchor.constraint(equalTo: hiddenToggleButton.trailingAnchor, constant: 8),
            statusContent.trailingAnchor.constraint(equalTo: statusContainer.trailingAnchor, constant: -12),
            statusContent.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),

            selectionActionPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            selectionActionPill.bottomAnchor.constraint(equalTo: statusPill.topAnchor, constant: -8),
            selectionActionPill.heightAnchor.constraint(equalToConstant: 32),
            selectionActionPill.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 12),
            selectionActionPill.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -12),

            dragIntentPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dragIntentPill.topAnchor.constraint(equalTo: navPill.bottomAnchor, constant: 8),
            dragIntentPill.heightAnchor.constraint(equalToConstant: 26)
        ])

        updateActiveAppearance()
    }

    private func setupSelectionActionPill() {
        selectionActionPill.translatesAutoresizingMaskIntoConstraints = false
        selectionActionPill.isHidden = true
        selectionActionPill.alphaValue = 0

        selectionCountLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        selectionCountLabel.textColor = .labelColor
        selectionCountLabel.lineBreakMode = .byTruncatingTail
        selectionCountLabel.setContentHuggingPriority(.required, for: .horizontal)

        configureSelectionPillButton(selectionShelfButton, symbol: "tray.and.arrow.down.fill", tooltip: L("飞入文件暂存架", "Fly to File Shelf"), tint: .controlAccentColor, action: #selector(selectionPillFlyToShelf))
        configureSelectionPillButton(selectionRenameButton, symbol: "pencil.line", tooltip: L("批量重命名", "Batch Rename"), tint: .labelColor, action: #selector(selectionPillBatchRename))
        configureSelectionPillButton(selectionCompressButton, symbol: "archivebox", tooltip: L("压缩选中项", "Compress Selected"), tint: .labelColor, action: #selector(selectionPillCompress))
        configureSelectionPillButton(selectionCompareButton, symbol: "square.split.2x1", tooltip: L("对比两个文件", "Compare 2 Files"), tint: .labelColor, action: #selector(selectionPillCompare))
        configureSelectionPillButton(selectionTrashButton, symbol: "trash", tooltip: L("移到废纸篓", "Move to Trash"), tint: .systemRed, action: #selector(selectionPillTrash))
        configureSelectionPillButton(selectionClearButton, symbol: "xmark", tooltip: L("取消选择", "Clear Selection"), tint: .secondaryLabelColor, action: #selector(selectionPillClear))

        let sep = SoftSeparatorView(axis: .vertical)
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: 1).isActive = true
        sep.heightAnchor.constraint(equalToConstant: 14).isActive = true

        let row = NSStackView(views: [
            selectionCountLabel, sep,
            selectionShelfButton, selectionRenameButton, selectionCompressButton,
            selectionCompareButton, selectionTrashButton, selectionClearButton
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.detachesHiddenViews = true
        row.translatesAutoresizingMaskIntoConstraints = false
        selectionActionPill.contentContainer.addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: selectionActionPill.contentContainer.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: selectionActionPill.contentContainer.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: selectionActionPill.contentContainer.centerYAnchor)
        ])
    }

    private func configureSelectionPillButton(_ button: NSButton, symbol: String, tooltip: String, tint: NSColor, action: Selector) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        button.imagePosition = .imageOnly
        button.bezelStyle = .inline
        button.isBordered = false
        button.contentTintColor = tint
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    private func setupDragIntentPill() {
        dragIntentPill.translatesAutoresizingMaskIntoConstraints = false
        dragIntentPill.isHidden = true
        dragIntentPill.alphaValue = 0

        dragIntentIcon.translatesAutoresizingMaskIntoConstraints = false
        dragIntentLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        dragIntentLabel.textColor = .labelColor
        dragIntentLabel.lineBreakMode = .byTruncatingMiddle

        let row = NSStackView(views: [dragIntentIcon, dragIntentLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        row.translatesAutoresizingMaskIntoConstraints = false
        dragIntentPill.contentContainer.addSubview(row)

        NSLayoutConstraint.activate([
            dragIntentIcon.widthAnchor.constraint(equalToConstant: 14),
            dragIntentIcon.heightAnchor.constraint(equalToConstant: 14),
            row.leadingAnchor.constraint(equalTo: dragIntentPill.contentContainer.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: dragIntentPill.contentContainer.trailingAnchor, constant: -11),
            row.centerYAnchor.constraint(equalTo: dragIntentPill.contentContainer.centerYAnchor)
        ])
    }

    private func updateSelectionActionPill(selected: [FileItem], selectedSize: Int64) {
        let shouldShow = selected.count >= 2 && browsingMode != .space
        if shouldShow {
            let sizeText = selectedSize > 0 ? " · " + FileItem.formattedSize(selectedSize) : ""
            selectionCountLabel.stringValue = L("已选 \(selected.count) 项\(sizeText)", "\(selected.count) selected\(sizeText)")
            let canCompare = selected.count == 2 && selected.allSatisfy { !$0.isNavigableFolder }
            selectionCompareButton.isHidden = !canCompare
        }
        guard shouldShow != isSelectionPillVisible else { return }
        isSelectionPillVisible = shouldShow
        if shouldShow {
            selectionActionPill.applyCurrentSettings()
            selectionActionPill.isHidden = false
            if FinderMotion.shouldReduceMotion {
                selectionActionPill.alphaValue = 1
            } else {
                selectionActionPill.alphaValue = 0
                FinderMotion.presentPanelSpring(selectionActionPill, scaleFrom: 0.90, yOffset: -8)
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    selectionActionPill.animator().alphaValue = 1
                }
            }
        } else {
            if FinderMotion.shouldReduceMotion {
                selectionActionPill.alphaValue = 0
                selectionActionPill.isHidden = true
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.14
                    selectionActionPill.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isSelectionPillVisible else { return }
                        self.selectionActionPill.isHidden = true
                    }
                })
            }
        }
    }

    @objc private func selectionPillFlyToShelf() {
        let items = selectedFileItems()
        guard !items.isEmpty else { return }
        FinderHaptics.tap()
        let urls = items.map(\.url)
        if let win = view.window {
            let pillInWin = selectionActionPill.convert(selectionActionPill.bounds, to: nil)
            let screenRect = win.convertToScreen(pillInWin)
            ShelfCaptureOverlayController.shared.flyToShelf(urls: urls, from: NSPoint(x: screenRect.midX, y: screenRect.midY))
        } else {
            FileShelfController.shared.addAndShow(urls: urls)
        }
    }

    @objc private func selectionPillBatchRename() {
        let items = selectedFileItems()
        guard items.count > 1 else { return }
        FinderHaptics.tap()
        batchRenameItems(items)
    }

    @objc private func selectionPillCompress() {
        let items = selectedFileItems()
        guard !items.isEmpty else { return }
        FinderHaptics.tap()
        compressItems(items, immediately: false)
    }

    @objc private func selectionPillCompare() {
        let items = selectedFileItems()
        guard items.count == 2 else { return }
        FinderHaptics.tap()
        FileDiffWindowController.present(leftURL: items[0].url, rightURL: items[1].url)
    }

    @objc private func selectionPillTrash() {
        let items = selectedFileItems()
        guard !items.isEmpty else { return }
        FinderHaptics.tap()
        moveToTrashItems(items)
    }

    @objc private func selectionPillClear() {
        FinderHaptics.tap()
        outlineView.deselectAll(nil)
        thumbnails?.select([], scrollToSelection: false)
        updateStatusBar()
    }

    private func setDropZoneHighlighted(_ highlighted: Bool, tint: NSColor) {
        if isDropZoneHighlighted == highlighted,
           lastDropZoneTint == tint, dropZoneOverlayLayer.frame == view.bounds { return }
        lastDropZoneTint = tint
        view.wantsLayer = true
        guard let hostLayer = view.layer else { return }
        if dropZoneOverlayLayer.superlayer == nil {
            dropZoneOverlayLayer.lineWidth = 1.5
            dropZoneOverlayLayer.opacity = 0
            hostLayer.addSublayer(dropZoneOverlayLayer)
        }
        let insetRect = view.bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = LiquidGlassTokens.SplitPane.cornerRadius
        let path = CGPath(roundedRect: insetRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.begin()
        CATransaction.setAnimationDuration(FinderMotion.shouldReduceMotion ? 0 : 0.14)
        dropZoneOverlayLayer.frame = view.bounds
        dropZoneOverlayLayer.path = path
        dropZoneOverlayLayer.strokeColor = tint.withAlphaComponent(highlighted ? 0.9 : 0.0).cgColor
        dropZoneOverlayLayer.fillColor = tint.withAlphaComponent(highlighted ? 0.055 : 0.0).cgColor
        dropZoneOverlayLayer.opacity = highlighted ? 1.0 : 0.0
        CATransaction.commit()
        isDropZoneHighlighted = highlighted
        focusBorder.setDropTarget(highlighted)
    }

    private func showTransferProgressIntent(copy: Bool, destination: URL, progress: FileTransferProgress) {
        dragIntentHideWorkItem?.cancel()
        let tint: NSColor = copy ? .systemGreen : .controlAccentColor
        let folderName = destination.lastPathComponent.isEmpty ? destination.path : destination.lastPathComponent
        let symbol = copy ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.right.circle.fill"
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        dragIntentIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        dragIntentIcon.contentTintColor = tint
        let pctPart: String
        if let total = progress.totalBytes, total > 0 {
            let pct = min(99, max(1, Int((Double(progress.bytes) / Double(total)) * 100.0)))
            pctPart = " · \(pct)%"
        } else {
            pctPart = ""
        }
        dragIntentLabel.stringValue = copy
            ? L("正在复制到「\(folderName)」\(pctPart)", "Copying to “\(folderName)”\(pctPart)")
            : L("正在移动到「\(folderName)」\(pctPart)", "Moving to “\(folderName)”\(pctPart)")
        lastDragIntentKey = "transfer|\(destination.path)"
        dragIntentPill.setSoftAccentTint(true, color: tint, animated: !dragIntentPill.isHidden)
        if dragIntentPill.isHidden {
            dragIntentPill.applyCurrentSettings()
            dragIntentPill.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                dragIntentPill.animator().alphaValue = 1
            }
        }
    }

    private func showDragIntent(operation: NSDragOperation, targetURL: URL) {
        dragIntentHideWorkItem?.cancel()
        guard !operation.isEmpty else {
            hideDragIntent()
            return
        }
        let isCopy = operation == .copy
        let tint: NSColor = isCopy ? .systemGreen : .controlAccentColor
        setDropZoneHighlighted(true, tint: tint)
        let folderName = targetURL.lastPathComponent.isEmpty ? targetURL.path : targetURL.lastPathComponent
        let key = "\(isCopy ? "copy" : "move")|\(targetURL.path)"
        if key != lastDragIntentKey {
            if lastDragIntentKey.isEmpty { FinderHaptics.alignment() }
            else { FinderHaptics.levelChange() }
            lastDragIntentKey = key
            let symbol = isCopy ? "plus.circle.fill" : "arrow.down.circle.fill"
            let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            dragIntentIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            dragIntentIcon.contentTintColor = tint
            dragIntentLabel.stringValue = isCopy
                ? L("复制到「\(folderName)」", "Copy to “\(folderName)”")
                : L("移动到「\(folderName)」", "Move to “\(folderName)”")
            dragIntentPill.setSoftAccentTint(true, color: tint, animated: !dragIntentPill.isHidden)
            FinderMotion.triggerSymbolFeedback(on: dragIntentIcon, kind: .pop)
        }
        if dragIntentPill.isHidden {
            dragIntentPill.applyCurrentSettings()
            dragIntentPill.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                dragIntentPill.animator().alphaValue = 1
            }
        }
        let work = DispatchWorkItem { [weak self] in
            self?.hideDragIntent()
        }
        dragIntentHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    private func hideDragIntent() {
        dragIntentHideWorkItem?.cancel()
        dragIntentHideWorkItem = nil
        lastDragIntentKey = ""
        if isDropZoneHighlighted {
            setDropZoneHighlighted(false, tint: .controlAccentColor)
        }
        guard !dragIntentPill.isHidden else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            dragIntentPill.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.lastDragIntentKey.isEmpty else { return }
                self.dragIntentPill.isHidden = true
            }
        })
    }

    private func configureIconButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        button.bezelStyle = .inline
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setupOutlineView() {
        var nameColumn: NSTableColumn?
        for (colType, width, minWidth) in Self.columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(colType.rawValue))
            col.title = colType.title
            col.width = width
            col.minWidth = minWidth
            col.resizingMask = colType == .name ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            let defaultAscending = (colType != .dateModified && colType != .size)
            col.sortDescriptorPrototype = NSSortDescriptor(key: colType.rawValue, ascending: defaultAscending)
            outlineView.addTableColumn(col)
            if colType == .name { nameColumn = col }
        }

        outlineView.outlineTableColumn = nameColumn
        outlineView.sortDescriptors = [NSSortDescriptor(key: sortColumn.rawValue, ascending: sortAscending)]
        outlineView.indentationPerLevel = 14
        outlineView.style = .plain
        outlineView.backgroundColor = .clear
        outlineView.headerView = TranslucentTableHeaderView()
        if let headerClip = outlineView.headerView?.superview as? NSClipView {
            headerClip.drawsBackground = false
            headerClip.backgroundColor = .clear
        }
        outlineView.cornerView = NSView()
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.allowsMultipleSelection = true
        outlineView.allowsColumnReordering = false
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        outlineView.intercellSpacing = Self.tableSpacing
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(handleDoubleClick)
        outlineView.registerForDraggedTypes(
            [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        )
        outlineView.setDraggingSourceOperationMask([.move, .copy, .link, .generic], forLocal: true)
        outlineView.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: false)

        outlineView.onActivate = { [weak self] in
            guard let self = self else { return }
            self.onActivate?(self)
        }
        outlineView.onAppearanceChanged = { [weak self] in
            guard let self, self.renameEditor == nil, !self.updatesPaused else { return }
            let visible = self.outlineView.rows(in: self.outlineView.visibleRect)
            guard visible.location != NSNotFound, visible.length > 0 else { return }
            self.outlineView.reloadData(
                forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
                columnIndexes: IndexSet(integer: 0)
            )
        }

        outlineView.contextMenuProvider = { [weak self] clickedRow in
            guard let self = self else { return nil }
            let items: [FileItem] = clickedRow >= 0 ? self.selectedFileItems() : []
            return ContextMenuBuilder.buildMenu(for: items, handler: self)
        }

        outlineView.keyDownHandler = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        outlineView.onDoubleClickEmpty = { [weak self] in
            guard let self, case .directory = self.paneMode else { return }
            self.goUp()
            self.focusTable()
        }
        outlineView.onFileCommand = { [weak self] command in self?.runFileCommand(command) }
        // 挂载表头后立即触发一次排版，确保 contentView.contentInsets.top 已计入悬浮路径栏与表头高度
        scrollView.tile()
        scrollListToTop()
    }

    private func runFileCommand(_ command: FileOutlineView.FileCommand) {
        let selected = selectedFileItems()
        switch command {
        case .cut:
            if !selected.isEmpty { cutItems(selected) }
        case .copy:
            if !selected.isEmpty { copyItems(selected) }
        case .paste:
            pasteIntoDirectory(currentDirectory)
        case .information:
            showProperties(for: selected.isEmpty ? [currentDirectory] : selected.map(\.url))
        }
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipboardChanged),
            name: .fileClipboardDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange(_:)),
            name: .appSettingsDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(filterWindowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(paneWindowKeyChanged(_:)), name: NSWindow.didBecomeKeyNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(paneWindowKeyChanged(_:)), name: NSWindow.didResignKeyNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(spaceContentsChanged(_:)), name: .directoryContentsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(folderSizesInvalidated(_:)), name: .folderSizeDidInvalidate, object: nil
        )
    }

    @objc private func spaceContentsChanged(_ note: Notification) {
        guard let directory = note.object as? URL else { return }
        spaceAnalysis.invalidate(containing: directory)
    }

    @objc private func folderSizesInvalidated(_ note: Notification) {
        guard (note.object as? FolderSizeCalculator) === folderSizes,
              let paths = note.userInfo?["paths"] as? Set<String> else { return }
        reloadVisibleFolderSizes(paths: paths)
        if sortColumn == .size {
            scheduleSizeSortReapply()
        }
    }

    /// 解析用于「按大小排序」的真实字节数：普通文件直接用 fileSize，目录/包合并 FolderSizeCalculator 异步缓存值。
    private func resolvedSizeForSort(_ item: FileItem) -> Int64? {
        if let direct = item.fileSize, !sizeEligible(item) {
            return direct
        }
        guard sizeEligible(item), folderSizesEnabled(), !isCurrentDirectoryRemote else {
            return item.fileSize
        }
        if let cached = folderSizes.cachedMeasurement(for: item.url, modifiedAt: item.modificationDate),
           cached.state != .unavailable {
            return cached.bytes
        }
        if let stale = folderSizes.lastMeasurement(for: item.url), stale.state != .unavailable {
            return stale.bytes
        }
        if let progress = folderSizes.inFlightProgress(for: item.url) {
            return progress
        }
        return nil
    }

    /// 按大小排序期间，异步目录体积陆续回写时以 180ms 防抖批量重排，避免每算完一个目录即全表闪跳。
    private func scheduleSizeSortReapply() {
        guard sortColumn == .size, !updatesPaused, presentationActive else { return }
        sizeSortDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.sortColumn == .size, !self.updatesPaused, self.presentationActive else { return }
            self.sizeSortDebounceWork = nil
            self.sortedNodes = nil
            self.applyFilterAndSort(preserveSelection: true)
        }
        sizeSortDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private var canShowFolderSizes: Bool {
        !updatesPaused && presentationActive && browsingMode == .list
            && folderSizesEnabled() && !isCurrentDirectoryRemote && !isCurrentDirectoryCloud
    }

    private func sizeEligible(_ item: FileItem) -> Bool {
        item.isNavigableFolder || (item.isDirectory && item.isPackage)
    }

    private func visibleFolderSizeRows() -> Range<Int> {
        let column = outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
        guard canShowFolderSizes,
              column >= 0, !outlineView.tableColumns[column].isHidden,
              outlineView.rect(ofColumn: column).intersects(outlineView.visibleRect) else { return 0..<0 }
        let visible = outlineView.rows(in: outlineView.visibleRect)
        guard visible.location != NSNotFound else { return 0..<0 }
        let upper = min(NSMaxRange(visible), outlineView.numberOfRows)
        return visible.location < upper ? visible.location..<upper : 0..<0
    }

    private func hasVisibleFolderSizeDemand(for node: FileNode) -> Bool {
        visibleFolderSizeRows().contains(outlineView.row(forItem: node))
    }

    /// End only this pane's measurement demand. Keep the shared observations,
    /// watcher and completed cache for low-cost return to the same directory.
    private func detachFolderSizeDemand() {
        folderSizeDemandWork?.cancel()
        folderSizeDemandWork = nil
        sizeSortDebounceWork?.cancel()
        sizeSortDebounceWork = nil
        folderSizeDemandPaths.removeAll()
        folderSizes.unsubscribe(folderSizeSubscriber)
    }

    private func scheduleFolderSizeDemandSync() {
        guard canShowFolderSizes, folderSizeDemandWork == nil else { return }
        // Scroll can deliver many frame/bounds notifications per gesture.
        // Coalesce them without extending the deadline on every notification.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.folderSizeDemandWork = nil
            self.syncFolderSizeDemand()
        }
        folderSizeDemandWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func syncFolderSizeDemand() {
        var desiredPaths = Set<String>()
        if canShowFolderSizes {
            for row in visibleFolderSizeRows() {
                if let node = outlineView.item(atRow: row) as? FileNode, sizeEligible(node.item) {
                    desiredPaths.insert(node.item.url.standardizedFileURL.path)
                }
            }
        }

        // 按大小排序时（含列表与缩略图模式），有界预热当前目录待算文件夹，确保大体积目录纳入真实大小排序。
        var sortPrewarmItems: [FileItem] = []
        if sortColumn == .size, !updatesPaused, presentationActive, folderSizesEnabled(), !isCurrentDirectoryRemote {
            for node in rootNodes where sizeEligible(node.item) {
                let path = node.item.url.standardizedFileURL.path
                desiredPaths.insert(path)
                if folderSizes.cachedMeasurement(for: node.item.url, modifiedAt: node.item.modificationDate) == nil {
                    sortPrewarmItems.append(node.item)
                }
                if sortPrewarmItems.count >= Self.maxSizeSortPrewarmFolders { break }
            }
        }

        let entered = desiredPaths.subtracting(folderSizeDemandPaths)
        folderSizeDemandPaths = desiredPaths
        folderSizes.unsubscribe(folderSizeSubscriber, keepingPaths: desiredPaths)
        if canShowFolderSizes, !entered.isEmpty { reloadVisibleFolderSizes(paths: entered) }
        for item in sortPrewarmItems {
            let targetURL = item.url
            let modDate = item.modificationDate
            folderSizes.calculateSize(
                for: targetURL,
                modifiedAt: modDate,
                subscriber: folderSizeSubscriber,
                onProgress: nil,
                completion: { [weak self] url, _ in
                    guard let self, self.sortColumn == .size else { return }
                    if self.canShowFolderSizes {
                        self.reloadVisibleFolderSizes(paths: [url.standardizedFileURL.path])
                    }
                    self.scheduleSizeSortReapply()
                }
            )
        }
    }

    private func reloadVisibleFolderSizes(paths: Set<String>? = nil) {
        guard canShowFolderSizes, renameEditor == nil else { return }
        let column = outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
        guard column >= 0 else { return }
        var changed = IndexSet()
        for row in visibleFolderSizeRows() {
            guard let node = outlineView.item(atRow: row) as? FileNode,
                  sizeEligible(node.item),
                  paths?.contains(node.item.url.standardizedFileURL.path) ?? true else { continue }
            changed.insert(row)
        }
        if !changed.isEmpty {
            outlineView.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: column))
            if !changed.intersection(outlineView.selectedRowIndexes).isEmpty { updateStatusBar() }
        }
    }

    private static func folderSizeText(_ measurement: FolderSizeCalculator.Measurement, stale: Bool = false) -> String {
        guard measurement.state != .unavailable else { return "—" }
        let formatted = FileItem.formattedSize(measurement.bytes)
        if stale { return "≈ " + formatted + "…" }
        return measurement.state == .partial ? "≥ " + formatted : formatted
    }

    @objc private func settingsDidChange(_ note: Notification) {
        if note.affectsSettings(.calculateFolderSizes), !folderSizesEnabled() {
            detachFolderSizeDemand()
        }
        if note.affectsSettings(.calculateFolderSizes), folderSizesEnabled(),
           !updatesPaused, !isCurrentDirectoryRemote, case .directory(let url) = paneMode {
            folderSizes.watchDirectory(url, owner: folderSizeSubscriber)
        }
        if note.affectsSettings(.showHiddenFilesGlobal) { setShowHiddenFiles(AppSettings.shared.showHiddenFilesGlobal) }
        if note.affectsSettingsDomain(.language) { capacityCache = nil }
        // Keyboard preferences are read on demand, not a reason to re-render a directory.
        guard note.affectsSettingsDomain(.typography, .language)
                || note.affectsSettings(.calculateFolderSizes) else { return }
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        for col in outlineView.tableColumns {
            if let sortCol = FileSortColumn(rawValue: col.identifier.rawValue) {
                col.title = sortCol.title
            }
        }
        breadcrumbBar.refreshLocalization()
        filterField.placeholderString = L("筛选文件名", "Filter by Name")
        spaceButton.title = L("空间", "Space")
        updateFilterButton()
        updateStatusBar()
        outlineView.reloadData()
        outlineView.needsDisplay = true
        scheduleFolderSizeDemandSync()
    }

    private static func containsHiddenURL(_ urls: [URL]) -> Bool {
        urls.contains { url in
            if url.lastPathComponent.hasPrefix(".") { return true }
            return (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) == true
        }
    }

    @objc private func paneWindowKeyChanged(_ note: Notification) {
        guard let window = note.object as? NSWindow, window === view.window else { return }
        updateActiveAppearance()
    }

    private func updateActiveAppearance() {
        let isMultiPane = showsFocusBorder
        let activeMulti = isActivePane && isMultiPane
        let receded = isInactiveReceded && isMultiPane && !isActivePane
        let animated = view.window?.isVisible == true && !FinderMotion.shouldReduceMotion

        navPill.setSoftAccentTint(activeMulti, animated: animated)
        statusPill.setSoftAccentTint(false, animated: false)
        focusBorder.setActive(activeMulti, animated: animated)

        // Inactive panes stay fully legible; only the active rim and breadcrumb weight differ.
        _ = receded
        let contentAlpha: CGFloat = 1.0
        let navAlpha: CGFloat = 1.0
        let statusAlpha: CGFloat = 1.0
        focusBorder.setWindowKey(view.window?.isKeyWindow ?? true)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FinderMotion.Duration.fast
                ctx.timingFunction = FinderMotion.Timing.easeOut
                scrollView.animator().alphaValue = contentAlpha
                thumbnails?.animator().alphaValue = contentAlpha
                navPill.animator().alphaValue = navAlpha
                statusPill.animator().alphaValue = statusAlpha
            }
        } else {
            scrollView.alphaValue = contentAlpha
            thumbnails?.alphaValue = contentAlpha
            navPill.alphaValue = navAlpha
            statusPill.alphaValue = statusAlpha
        }

        breadcrumbBar.setActive(isMultiPane ? isActivePane : true)
    }

    @objc private func scrollClipBoundsDidChange() {
        updateScrollEdgeFade()
        scheduleFolderSizeDemandSync()
    }

    private func updateScrollEdgeFade() {
        ScrollEdgeFadeHelper.update(
            scrollView: scrollView,
            maskLayer: scrollEdgeMask,
            axis: .vertical,
            fadePixels: 24,
            maxFadeFraction: 0.18
        )
    }

    func focusTable() {
        let responder: NSResponder
        switch browsingMode {
        case .list, .space: responder = outlineView
        case .thumbnails: responder = thumbnails?.firstResponder ?? outlineView
        }
        view.window?.makeFirstResponder(responder)
    }

    @objc private func showBrowsingMenu(_ sender: NSButton) {
        onActivate?(self)
        let isDirectoryMode: Bool = {
            if case .directory = paneMode { return true }
            return false
        }()
        let items: [GlassMorphMenuItem] = BrowsingMode.allCases.map { mode in
            let enabled = (mode == .space) ? isDirectoryMode : true
            return .action(
                title: mode.title,
                symbol: mode.symbol,
                isSelected: browsingMode == mode,
                isEnabled: enabled
            ) { [weak self] in
                self?.setBrowsingMode(mode)
            }
        }
        GlassMorphMenu.present(items: items, from: sender, preferredWidth: 168, alignment: .trailing)
    }

    @objc private func chooseBrowsingMode(_ sender: NSMenuItem) {
        guard BrowsingMode.allCases.indices.contains(sender.tag) else { return }
        setBrowsingMode(BrowsingMode.allCases[sender.tag])
    }

    @objc private func toggleSpaceView() {
        showSpaceUsage()
    }

    func showSpaceUsage() {
        guard case .directory(let dir) = paneMode else { return }
        onActivate?(self)
        onOpenSpaceTab?(dir)
    }

    func revealInList(_ url: URL) {
        setBrowsingMode(.list)
        navigate(to: url.deletingLastPathComponent(), selecting: [url])
        focusTable()
    }

    func openSpaceDirectory(_ url: URL) {
        onActivate?(self)
        onOpenSpaceTab?(url)
    }

    func focusSpaceEntry(_ entry: DirectorySpaceReport.Entry) {
        guard entry.availableItem != nil else {
            NSSound.beep()
            return
        }
        revealInList(entry.url)
    }

    func setBrowsingMode(_ mode: BrowsingMode, persist: Bool = true) {
        if mode == .space {
            showSpaceUsage()
            return
        }
        guard mode != browsingMode else {
            focusTable()
            return
        }
        paneFluidMotion.cancel()
        pendingDirectoryMotion = nil
        let previous = captureBrowsingMotion(includeIcons: true)
        let selected = selectedFileItems().map(\.url)
        browsingMode = mode
        if persist { AppStorage.filePaneBrowsingModeRaw = (mode == .thumbnails) ? 1 : 0 }
        updateBrowsingPresentation(selection: selected)
        view.layoutSubtreeIfNeeded()
        if let previous, let browser = motionBrowser {
            paneFluidMotion.animate(from: previous, direction: .reflow,
                                    destinationIcons: visibleMotionIconFrames(), in: view, above: browser)
        }
    }

    private var motionBrowser: NSView? {
        switch browsingMode {
        case .list: return scrollView
        case .thumbnails: return thumbnails
        case .space: return nil
        }
    }

    private func captureBrowsingMotion(includeIcons: Bool = false) -> PaneFluidMotion.Context? {
        guard isViewLoaded, !updatesPaused, presentationActive, let browser = motionBrowser else { return nil }
        return paneFluidMotion.capture(browser: browser, in: view, topInset: Self.floatingTopInset,
                                       bottomInset: Self.floatingBottomInset,
                                       icons: includeIcons ? visibleMotionIconFrames() : [:])
    }

    private func visibleMotionIconFrames() -> [URL: PaneFluidMotion.Icon] {
        if browsingMode == .thumbnails { return thumbnails?.transitionIcons(in: view) ?? [:] }
        guard browsingMode == .list, let name = outlineView.outlineTableColumn,
              outlineView.numberOfRows > 0 else { return [:] }
        let column = outlineView.column(withIdentifier: name.identifier)
        guard column >= 0 else { return [:] }
        let range = outlineView.rows(in: outlineView.visibleRect)
        guard range.location != NSNotFound, range.length > 0 else { return [:] }
        var frames: [URL: PaneFluidMotion.Icon] = [:]
        for row in range.location..<min(outlineView.numberOfRows, NSMaxRange(range)) {
            guard let node = outlineView.item(atRow: row) as? FileNode,
                  let cell = outlineView.view(atColumn: column, row: row, makeIfNecessary: false) as? NSTableCellView,
                  let image = cell.imageView else { continue }
            frames[node.item.url.standardizedFileURL] = .init(rect: view.convert(image.bounds, from: image), image: image.image)
        }
        return frames
    }

    private func updateBrowsingPresentation(selection: [URL]) {
        scrollView.isHidden = browsingMode != .list
        if browsingMode != .list { detachFolderSizeDemand() }
        thumbnails?.isHidden = browsingMode != .thumbnails
        browsingButton.image = NSImage(systemSymbolName: browsingMode.symbol, accessibilityDescription: browsingMode.title)
        browsingButton.toolTip = L("当前分区视图：\(browsingMode.title)", "Pane View: \(browsingMode.title)")
        switch browsingMode {
        case .list, .space:
            if selection.isEmpty {
                if outlineView.numberOfSelectedRows > 0 { outlineView.deselectAll(nil) }
            } else {
                selectURLs(selection, scroll: true)
            }
        case .thumbnails:
            let grid = thumbnailBrowser()
            grid.isHidden = false
            grid.display(rootNodes.map(\.item), selection: selection, scrollToSelection: true)
        }
        updateActiveAppearance()
        focusTable()
        browsingSelectionChanged()
        if browsingMode == .list { scheduleFolderSizeDemandSync() }
    }

    private func attachBrowser(_ browser: NSView) {
        browser.translatesAutoresizingMaskIntoConstraints = false
        if let sv = browser as? NSScrollView {
            sv.automaticallyAdjustsContentInsets = false
            sv.contentInsets = NSEdgeInsets(top: Self.floatingTopInset, left: 0, bottom: Self.floatingBottomInset, right: 0)
            sv.scrollerInsets = NSEdgeInsets(top: Self.floatingTopInset, left: 0, bottom: Self.floatingBottomInset, right: 0)
        }
        view.addSubview(browser, positioned: .below, relativeTo: navPill)
        NSLayoutConstraint.activate([
            browser.topAnchor.constraint(equalTo: view.topAnchor),
            browser.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            browser.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func thumbnailBrowser() -> PaneThumbnailsView {
        if let thumbnails { return thumbnails }
        let browser = PaneThumbnailsView()
        browser.onActivate = { [weak self] in
            guard let self else { return }
            self.onActivate?(self)
        }
        browser.onKeyDown = { [weak self] event in self?.handleKeyDown(event) ?? false }
        browser.onCommand = { [weak self] command in self?.runFileCommand(command) }
        browser.onSelection = { [weak self] in self?.browsingSelectionChanged() }
        browser.onOpen = { [weak self] item in self?.openItems([item]) }
        browser.onDrop = { [weak self] info, destination in self?.acceptFileDrop(info, in: destination) ?? false }
        browser.onDropFeedback = { [weak self] operation, destination in
            guard let self else { return }
            self.showDragIntent(operation: operation, targetURL: destination ?? self.currentDirectory)
        }
        browser.menuProvider = { [weak self] hasSelection in self?.browsingMenu(hasSelection: hasSelection) }
        attachBrowser(browser)
        thumbnails = browser
        return browser
    }

    var selectedSpaceEntries: [DirectorySpaceReport.Entry] { [] }

    private func browsingMenu(hasSelection: Bool) -> NSMenu {
        let menu = ContextMenuBuilder.buildMenu(for: hasSelection ? selectedFileItems() : [], handler: self)
        if hasSelection, let entry = selectedSpaceEntries.first {
            let locate = NSMenuItem(title: L("在列表中定位", "Reveal in List"), action: #selector(revealSpaceItem(_:)), keyEquivalent: "")
            locate.target = self
            locate.representedObject = entry.url
            menu.insertItem(locate, at: 0)
        }
        return menu
    }

    @objc private func revealSpaceItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        revealInList(url)
    }

    private func browsingSelectionChanged() {
        updateStatusBar()
        onInspectionChanged?(self)
    }

    // MARK: - Navigation & Virtual Spotlight Views (Recents / Finder Tags)

    func navigate(to url: URL) {
        navigate(to: url, selecting: [])
    }

    func navigate(to url: URL, selecting selection: [URL]) {
        let target = url.standardizedFileURL
        let normalizedSelection = selection.map(\.standardizedFileURL)
        if !normalizedSelection.isEmpty, Self.containsHiddenURL(normalizedSelection) {
            showHiddenFiles = true
        }
        if case .directory(let cur) = paneMode, cur == target {
            if normalizedSelection.isEmpty {
                refreshDirectory()
            } else {
                let filter = filterText.lowercased()
                if !filter.isEmpty, normalizedSelection.contains(where: { !$0.lastPathComponent.lowercased().contains(filter) }) {
                    clearFilterField()
                }
                reloadFilesFromDisk(selecting: normalizedSelection)
            }
            return
        }
        loadDirectory(target, pushHistory: true, selecting: normalizedSelection, recordUsage: true)
    }

    /// For explicit launcher/single-window opens that reuse the existing
    /// directory or construct a pane with an initial URL. Ordinary navigation
    /// already records once via loadDirectory; callers must not double-count it.
    func noteExplicitDirectoryOpen() {
        guard isViewLoaded, !updatesPaused, !isCurrentDirectoryRemote,
              case .directory(let url) = paneMode, pendingUsageVisit == nil else { return }
        if isLoadingDirectory {
            pendingUsageVisit = url
        } else if directoryError == nil {
            directoryUsage.recordVisit(url)
        }
    }

    func showRecents() {
        paneFluidMotion.cancel()
        pendingDirectoryMotion = nil
        if browsingMode == .space { setBrowsingMode(.list) }
        clearFilterField()
        stopVirtualQuery()
        stopWatching()
        paneMode = .recents
        spaceButton.isHidden = true
        breadcrumbBar.updateVirtual(title: L("最近使用", "Recents"))
        clearVirtualResults()

        let query = NSMetadataQuery()
        let thirtyDaysAgo = Date(timeIntervalSinceNow: -30 * 24 * 3600)
        query.predicate = NSPredicate(
            format: "kMDItemLastUsedDate >= %@ && kMDItemContentTypeTree != 'public.folder'",
            thirtyDaysAgo as NSDate
        )
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        startVirtualQuery(query)
        onDirectoryChanged?(self, currentDirectory)
    }

    func showFinderTag(_ tag: FinderTag) {
        paneFluidMotion.cancel()
        pendingDirectoryMotion = nil
        if browsingMode == .space { setBrowsingMode(.list) }
        clearFilterField()
        stopVirtualQuery()
        stopWatching()
        paneMode = .tag(tag.name)
        spaceButton.isHidden = true
        breadcrumbBar.updateVirtual(title: L("标签：\(tag.name)", "Tag: \(tag.name)"))
        clearVirtualResults()

        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemUserTags == %@", tag.name)
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        startVirtualQuery(query)
        onDirectoryChanged?(self, currentDirectory)
    }

    private func clearVirtualResults() {
        virtualResultCount = nil
        virtualQueryFailed = false
        virtualGathering = true
        // Do not display, select or allow actions on the previous directory
        // or previous tag while the new metadata query has no results yet.
        pendingArrivalHighlightURLs.removeAll()
        allItems = []
        applyFilterAndSort(preserveSelection: false, resetScrollToTop: true)
    }

    private func startVirtualQuery(_ query: NSMetadataQuery) {
        guard !updatesPaused else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(virtualQueryDidFinish(_:)),
            name: .NSMetadataQueryDidFinishGathering,
            object: query
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(virtualQueryDidFinish(_:)),
            name: .NSMetadataQueryDidUpdate,
            object: query
        )
        self.virtualQuery = query
        if !virtualQueryStarter(query) {
            stopVirtualQuery()
            virtualQueryFailed = true
            virtualGathering = false
            updateStatusBar()
        }
    }

    private func stopVirtualQuery() {
        virtualResultCount = nil
        virtualQueryFailed = false
        virtualGathering = false
        if let q = virtualQuery {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: q)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
            q.stop()
            virtualQuery = nil
        }
    }

    @objc private func virtualQueryDidFinish(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === virtualQuery else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }

        virtualResultCount = query.resultCount
        virtualGathering = query.isGathering
        let limit = min(query.resultCount, 200)
        var items: [FileItem] = []
        items.reserveCapacity(limit)
        for i in 0..<limit {
            guard let md = query.result(at: i) as? NSMetadataItem,
                  let path = md.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if let fileItem = FileItem(url: URL(fileURLWithPath: path)) {
                items.append(fileItem)
            }
        }
        let wasEmpty = allItems.isEmpty
        self.allItems = items
        applyFilterAndSort(preserveSelection: !wasEmpty, resetScrollToTop: wasEmpty)
    }

    private func loadDirectory(_ url: URL, pushHistory: Bool, selecting selection: [URL] = [],
                               motion explicitDirection: PaneFluidMotion.Direction? = nil, recordUsage: Bool = false) {
        let target = url.standardizedFileURL
        let isDirectoryChange = target != currentDirectory || paneMode != .directory(target)
        paneFluidMotion.cancel()
        let previous = (target != currentDirectory || paneMode != .directory(target)) ? captureBrowsingMotion() : nil
        let oldParts = currentDirectory.pathComponents
        let newParts = target.pathComponents
        let isAncestor = newParts.count < oldParts.count && oldParts.starts(with: newParts)
        let direction = explicitDirection ?? (isAncestor ? .backward : .forward)
        stopVirtualQuery()
        if pushHistory && target != currentDirectory {
            backHistory.append(currentDirectory)
            forwardHistory.removeAll()
        }

        if currentDirectory != target {
            capacityOperation?.cancel(); capacityOperation = nil
            capacityQueryID = nil
            capacityCache = nil
            deferredDirectorySnapshot = nil
            suspendedBrowsingState = nil
            pendingArrivalHighlightURLs.removeAll()
            spaceAnalysis.leave(currentDirectory, discard: true)
        }
        currentDirectory = target
        isCurrentDirectoryRemote = NetworkServerService.isRemoteVolume(target)
        isCurrentDirectoryCloud = NetworkServerService.isCloudManagedPath(target)
        cloudEnrichmentGeneration &+= 1
        paneMode = .directory(target)
        clearFilterField()

        breadcrumbBar.update(url: target)
        updateNavButtons()
        stopWatching()
        // Scans belong to the shared cache, not the pane that requested them.
        // stopWatching() has detached this pane without cancelling shared work.
        if !selection.isEmpty {
            pendingSelection = selection
        }
        directoryError = nil
        let hasCached = DirectoryContents.shared.cachedItems(for: target) != nil
        if !hasCached || isDirectoryChange {
            // Entering another directory (even a cached one) is a real navigation:
            // drop the previous directory's rows, selection and scroll position so the
            // cached snapshot is applied as a fresh load (scroll to top), never as an
            // in-place refresh that could leave stale UI (e.g. two empty folders).
            isLoadingDirectory = true
            allItems = []
            pendingNavigationScrollToTop = selection.isEmpty
            applyFilterAndSort(preserveSelection: false, resetScrollToTop: true)
        } else {
            isLoadingDirectory = false
        }
        // A cached DirectoryContents snapshot may arrive synchronously; install the
        // intent first. The real content animates only after the actual result arrives.
        pendingDirectoryMotion = previous.map { (target, $0, direction) }
        if recordUsage && !isCurrentDirectoryRemote && !isCurrentDirectoryCloud && !updatesPaused { pendingUsageVisit = target }
        startWatching(url: target)
        if !isCurrentDirectoryRemote && !isCurrentDirectoryCloud {
            DeveloperIndexGuardService.shared.noteVisitedDirectory(target)
        }
        onDirectoryChanged?(self, target)
    }

    private func startWatching(url: URL) {
        guard !updatesPaused else { return }
        if folderSizesEnabled(), !isCurrentDirectoryRemote, !isCurrentDirectoryCloud {
            folderSizes.watchDirectory(url, owner: folderSizeSubscriber)
        }
        let token = DirectoryContents.shared.observe(url) { [weak self] snapshot in
            guard let self, self.paneMode == .directory(url) else { return }
            self.applyDirectorySnapshot(snapshot)
        }
        directoryObservation = (url, token)
    }

    private func removeDirectoryObservation() {
        if let observation = directoryObservation {
            DirectoryContents.shared.removeObserver(observation.token, from: observation.url)
            directoryObservation = nil
        }
        folderSizes.releaseWatch(owner: folderSizeSubscriber)
        detachFolderSizeDemand()
    }

    func setUpdatesPaused(_ paused: Bool) {
        guard updatesPaused != paused else { return }
        updatesPaused = paused
        guard isViewLoaded else { return }
        if paused {
            pendingUsageVisit = nil
            if case .directory = paneMode {
                var expanded: [URL] = []
                func collect(_ nodes: [FileNode]) {
                    for node in nodes where node.requestedExpanded {
                        expanded.append(node.item.url)
                        if let children = node.children { collect(children) }
                    }
                }
                collect(rootNodes)
                suspendedBrowsingState = SuspendedBrowsingState(url: currentDirectory,
                    selected: selectedFileItems().map(\.url), expanded: expanded,
                    listOrigin: scrollView.contentView.bounds.origin, gridOrigin: thumbnails?.contentView.bounds.origin)
            }
            deferredDirectorySnapshot = nil
            pendingDirectoryMotion = nil
            capacityOperation?.cancel(); capacityOperation = nil
            capacityQueryID = nil
            paneFluidMotion.cancel()
            hideFilterField()
            removeDirectoryObservation()
            stopVirtualQuery()
            spaceAnalysis.leave(currentDirectory, discard: true)
            // 释放隐藏/后台面板持有的文件项与树节点数组，恢复可见时通过 DirectoryContents 自动重载
            allItems.removeAll(keepingCapacity: false)
            rootNodes.removeAll(keepingCapacity: false)
            sortedNodes = nil
            outlineView.reloadData()
            thumbnails?.display([], selection: [], scrollToSelection: false)
        } else if case .directory(let url) = paneMode {
            if let state = suspendedBrowsingState, state.url == url {
                pendingSelection = state.selected; pendingExpansion = state.expanded
            }
            startWatching(url: url)
            if browsingMode == .space { spaceAnalysis.open(url) }
        } else {
            refreshDirectory()
        }
    }

    /// Focus-hidden/occluded panes keep their data/selection. Only UI application of
    /// directory changes is deferred and the newest snapshot replaces earlier ones.
    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        if !active {
            paneFluidMotion.cancel(); pendingDirectoryMotion = nil
            capacityOperation?.cancel(); capacityOperation = nil; capacityQueryID = nil
            detachFolderSizeDemand()
        } else if !updatesPaused {
            if let snapshot = deferredDirectorySnapshot {
                deferredDirectorySnapshot = nil
                applyDirectorySnapshot(snapshot)
            } else {
                reloadVisibleFolderSizes()
            }
            scheduleFolderSizeDemandSync()
        }
    }

    private func stopWatching() {
        pendingUsageVisit = nil
        removeDirectoryObservation()
        pendingSelection = nil
        pendingExpansion = []
        pendingRenameURL = nil
        directoryError = nil
        isLoadingDirectory = false
        chooseFolderButton.isHidden = true
        openTrashInFinderButton.isHidden = true
        statusToastTimer?.invalidate()
        statusToastTimer = nil
    }

    private func reloadFilesFromDisk(selecting urls: [URL]? = nil, expanding ancestors: [URL] = []) {
        guard case .directory(let directory) = paneMode else {
            applyFilterAndSort()
            return
        }
        if let urls { pendingSelection = urls }
        if !ancestors.isEmpty { pendingExpansion = ancestors }
        guard !updatesPaused else { return }
        if renameEditor != nil {
            refreshAfterEditing = true
            return
        }
        DirectoryContents.shared.refresh(directory)
    }

    private func applyDirectorySnapshot(_ snapshot: DirectoryContents.Snapshot) {
        guard !updatesPaused else { return }
        // A failed explicit open must not turn into a learned visit if an
        // invisible pane is later recovered by a background refresh.
        if case .failure = snapshot { pendingUsageVisit = nil }
        guard presentationActive else { deferredDirectorySnapshot = snapshot; return }
        if renameEditor != nil {
            refreshAfterEditing = true
            return
        }
        let usageVisit = pendingUsageVisit
        pendingUsageVisit = nil
        let previouslyLoaded = !isLoadingDirectory && directoryError == nil
        isLoadingDirectory = false
        switch snapshot {
        case .success(let items):
            if previouslyLoaded, items == allItems, pendingSelection == nil, pendingExpansion.isEmpty {
                directoryError = nil
                return
            }
            if let usageVisit, case .directory(let url) = paneMode, usageVisit == url {
                directoryUsage.recordVisit(url, isRemote: isCurrentDirectoryRemote || isCurrentDirectoryCloud)
            }
            if folderSizesEnabled(), !isCurrentDirectoryRemote, !isCurrentDirectoryCloud, case .directory(let url) = paneMode {
                folderSizes.watchDirectory(url, owner: folderSizeSubscriber)
            }
            directoryError = nil
            if previouslyLoaded, items != allItems { spaceAnalysis.invalidate(containing: currentDirectory) }
            allItems = items
            if isCurrentDirectoryCloud {
                scheduleCloudSyncStatusEnrichment(for: items, directory: currentDirectory)
            }
        case .failure(let error):
            directoryError = error
            allItems = []
        }
        chooseFolderButton.isHidden = directoryError == nil
        updateTrashFallbackControls()
        let selection = pendingSelection
        let expansion = pendingExpansion
        pendingSelection = nil
        pendingExpansion = []
        let hasSuspendedScroll = suspendedBrowsingState?.url == currentDirectory
        applyFilterAndSort(
            preserveSelection: previouslyLoaded,
            selecting: selection,
            expanding: expansion,
            resetScrollToTop: !previouslyLoaded && selection == nil && !hasSuspendedScroll
        )
        if let state = suspendedBrowsingState, state.url == currentDirectory {
            suspendedBrowsingState = nil
            restoreScrollOrigin(state.listOrigin, in: scrollView)
            if let thumbnail = thumbnails, let origin = state.gridOrigin {
                restoreScrollOrigin(origin, in: thumbnail)
            }
        }
        if pendingNavigationScrollToTop {
            pendingNavigationScrollToTop = false
            if selection == nil, !hasSuspendedScroll, directoryError == nil {
                view.layoutSubtreeIfNeeded()
                scrollListToTop()
                if browsingMode == .thumbnails, let thumbnail = thumbnails {
                    let clip = thumbnail.contentView
                    restoreScrollOrigin(NSPoint(x: -clip.contentInsets.left, y: -clip.contentInsets.top), in: thumbnail)
                }
            }
        }
        if let pending = pendingDirectoryMotion, pending.url == currentDirectory {
            pendingDirectoryMotion = nil
            if directoryError == nil, let browser = motionBrowser {
                paneFluidMotion.animate(from: pending.context, direction: pending.direction, in: view, above: browser)
            }
        }
    }

    /// 将滚动视图约束到指定原点（完整尊重顶部悬浮路径栏/表头与底部状态栏的 contentInsets）
    private func restoreScrollOrigin(_ origin: NSPoint, in scroll: NSScrollView) {
        let clip = scroll.contentView
        let proposed = CGRect(origin: origin, size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// 将列表滚回真实顶部（位于悬浮路径栏与表头正下方，而非 y = 0）
    private func scrollListToTop() {
        let clip = scrollView.contentView
        let topOrigin = NSPoint(x: -clip.contentInsets.left, y: -clip.contentInsets.top)
        restoreScrollOrigin(topOrigin, in: scrollView)
    }

    private func applyFilterAndSort(
        preserveSelection: Bool = true,
        selecting selection: [URL]? = nil,
        expanding expansion: [URL] = [],
        resetScrollToTop: Bool = false
    ) {
        let sorted: [FileNode]
        if let sortedNodes {
            sorted = sortedNodes
        } else {
            let items = showHiddenFiles ? allItems : allItems.filter { !$0.isHidden }
            let resolver: ((FileItem) -> Int64?)? = (sortColumn == .size) ? { [weak self] in self?.resolvedSizeForSort($0) } : nil
            sorted = FileItem.sort(items, by: sortColumn, ascending: sortAscending, sizeResolver: resolver).map(FileNode.init(item:))
            sortedNodes = sorted
        }
        let filter = filterText.lowercased()
        let visible = filter.isEmpty ? sorted : sorted.filter { $0.lowercaseName.contains(filter) }
        if preserveSelection, selection == nil, expansion.isEmpty, !resetScrollToTop,
           visible.elementsEqual(rootNodes, by: { $0 === $1 }) {
            updateStatusBar()
            settlePendingFileArrivals()
            return
        }
        let savedScrollOrigin = scrollView.contentView.bounds.origin
        let selected = selection ?? (preserveSelection ? selectedOutlineItems().map(\.url) : [])
        let thumbnailSelection = selection ?? (preserveSelection ? thumbnails?.selectedItems.map(\.url) ?? [] : [])
        let expanded: [URL] = preserveSelection ? (0..<outlineView.numberOfRows).compactMap { row in
            guard let node = outlineView.item(atRow: row) as? FileNode,
                  outlineView.isItemExpanded(node) else { return nil }
            return node.item.url
        } : []
        rootNodes = visible
        outlineView.reloadData()
        isRestoringOutlineExpansion = true
        for folder in expanded + expansion {
            if let node = (0..<outlineView.numberOfRows).lazy
                .compactMap({ self.outlineView.item(atRow: $0) as? FileNode })
                .first(where: { $0.item.url == folder }) {
                outlineView.expandItem(node)
            }
        }
        isRestoringOutlineExpansion = false
        selectURLs(selected, scroll: selection != nil)
        if resetScrollToTop {
            scrollListToTop()
        } else if preserveSelection && selection == nil && expansion.isEmpty {
            // 使用 constrainBoundsRect 保留顶部悬浮栏+表头及底部状态栏的完整内边距，禁止用 max(0, y) 覆盖负起点
            restoreScrollOrigin(savedScrollOrigin, in: scrollView)
        }
        if browsingMode == .thumbnails {
            thumbnails?.display(visible.map(\.item), selection: thumbnailSelection, scrollToSelection: selection != nil)
        }
        browsingSelectionChanged()
        scheduleFolderSizeDemandSync()
        settlePendingFileArrivals()
        if let renameURL = pendingRenameURL,
           let node = rootNodes.first(where: { $0.item.url.standardizedFileURL == renameURL }) {
            pendingRenameURL = nil
            DispatchQueue.main.async { [weak self] in
                self?.renameItem(node.item)
            }
        }
    }

    /// Only transfer reports / successfully delivered file promises enqueue these URLs. Delay
    /// feedback until the corresponding real row/cell exists in the directory snapshot.
    private func settlePendingFileArrivals() {
        guard !pendingArrivalHighlightURLs.isEmpty else { return }
        guard CACurrentMediaTime() <= pendingArrivalDeadline else {
            pendingArrivalHighlightURLs.removeAll()
            return
        }
        let targets = pendingArrivalHighlightURLs
        guard view.window?.isVisible == true, !view.isHiddenOrHasHiddenAncestor else { return }
        view.layoutSubtreeIfNeeded()
        var flashed = false
        if browsingMode == .list {
            let visibleRows = outlineView.rows(in: outlineView.visibleRect)
            if visibleRows.location != NSNotFound {
                let nameColumn = outlineView.tableColumns.firstIndex(where: { $0.identifier.rawValue == FileSortColumn.name.rawValue }) ?? 0
                for row in visibleRows.location..<min(NSMaxRange(visibleRows), outlineView.numberOfRows) {
                    guard let node = outlineView.item(atRow: row) as? FileNode else { continue }
                    let url = node.item.url.standardizedFileURL
                    guard targets.contains(url), let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) else { continue }
                    let icon = (outlineView.view(atColumn: nameColumn, row: row, makeIfNecessary: false) as? NSTableCellView)?.imageView
                    let iconRect = icon.map { $0.convert($0.bounds, to: rowView) }
                    FileObjectMotion.settleArrival(on: rowView, url: url, iconRect: iconRect)
                    pendingArrivalHighlightURLs.remove(url)
                    flashed = true
                }
            }
        } else if browsingMode == .thumbnails {
            flashed = thumbnails?.settleArrivals(targets) ?? false
            if flashed { pendingArrivalHighlightURLs.removeAll() }
        }
        if flashed { FinderHaptics.alignment() }
    }

    /// True when the pane is browsing the user's Trash (~/.Trash).
    static func isTrashDirectory(_ url: URL) -> Bool {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == trash || path.hasPrefix(trash + "/")
    }

    private var isBrowsingTrash: Bool {
        guard case .directory(let url) = paneMode else { return false }
        return Self.isTrashDirectory(url)
    }

    /// The Trash pane always offers a Finder fallback (external-volume Trash lives outside
    /// ~/.Trash), and an unreadable Trash never dead-ends on "Choose Folder…".
    private func updateTrashFallbackControls() {
        let inTrash = isBrowsingTrash
        openTrashInFinderButton.isHidden = !inTrash
        if inTrash, directoryError != nil {
            chooseFolderButton.isHidden = true
        }
    }

    @objc private func openTrashInFinderClicked() {
        FileActions.openFinderTrash()
    }

    @objc private func chooseDirectory() {
        guard let window = view.window, window.attachedSheet == nil else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.directoryURL = currentDirectory.deletingLastPathComponent()
        picker.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = picker.url else { return }
            self?.navigate(to: url)
            self?.focusTable()
        }
    }

    private func updateNavButtons() {
        backButton.isEnabled = !backHistory.isEmpty
        forwardButton.isEnabled = !forwardHistory.isEmpty
    }

    private func updateStatusBar() {
        let iconName = showHiddenFiles ? "eye" : "eye.slash"
        hiddenToggleButton.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "隐藏文件")
        hiddenToggleButton.contentTintColor = showHiddenFiles ? .controlAccentColor : .secondaryLabelColor
        if let directoryError {
            statusToastTimer?.invalidate()
            statusToastTimer = nil
            statusLabel.stringValue = L("无法读取此文件夹 · \(directoryError.localizedDescription)",
                                        "Can’t read this folder · \(directoryError.localizedDescription)")
            statusLabel.toolTip = directoryError.localizedDescription
            statusLabel.textColor = .systemRed
            updateTrashFallbackControls()
            return
        }
        updateTrashFallbackControls()
        statusLabel.toolTip = nil
        if case .directory = paneMode { spaceButton.isHidden = false }
        else { spaceButton.isHidden = true }
        if isLoadingDirectory {
            statusLabel.stringValue = L("正在读取文件夹…", "Reading folder…")
            statusLabel.textColor = .secondaryLabelColor
            return
        }

        guard statusToastTimer == nil else { return }
        if case .directory = paneMode {
            // Ordinary directory status follows the shared directory snapshot.
        } else {
            updateSelectionActionPill(selected: selectedFileItems(), selectedSize: 0)
            if virtualQueryFailed {
                statusLabel.stringValue = L("无法启动索引查询 · 请刷新重试", "Couldn’t start index query · Refresh to retry")
                statusLabel.textColor = .systemRed
                return
            }
            if virtualResultCount == nil {
                statusLabel.stringValue = L("正在读取索引…", "Reading index…")
                statusLabel.textColor = .secondaryLabelColor
                return
            }
        }
        let total = rootNodes.count
        if browsingMode == .space {
            let rows = selectedSpaceEntries
            let bytes = rows.compactMap(\.bytes).reduce(0, +)
            statusLabel.stringValue = rows.isEmpty ? L("目录空间分析", "Directory Space Analysis")
                : L("已选 \(rows.count) 项 · \(FileItem.formattedSize(bytes))", "\(rows.count) selected · \(FileItem.formattedSize(bytes))")
            statusLabel.textColor = .secondaryLabelColor
            return
        }
        let selected = selectedFileItems()
        let freeSpace: String
        if case .directory = paneMode { freeSpace = currentFreeSpaceText() }
        else { freeSpace = "" }

        var totalSelectedSize: Int64 = 0
        if selected.isEmpty {
            statusLabel.stringValue = L("\(total) 个项目", "\(total) items") + (freeSpace.isEmpty ? "" : " · " + freeSpace)
        } else {
            totalSelectedSize = selected.compactMap { item in
                item.fileSize ?? folderSizes.cachedSize(for: item.url, modifiedAt: item.modificationDate)
            }.reduce(0, +)
            let sizePart = totalSelectedSize > 0 ? " " + FileItem.formattedSize(totalSelectedSize) : ""
            statusLabel.stringValue = L(
                "选择了 \(selected.count) 项\(sizePart) (共 \(total) 项)",
                "\(selected.count) selected\(sizePart) (of \(total))"
            ) + (freeSpace.isEmpty ? "" : " · " + freeSpace)
        }
        if case .directory = paneMode {
        } else if let indexed = virtualResultCount {
            if indexed > total {
                statusLabel.stringValue += L(" · 显示 \(total) / \(indexed) 个索引结果", " · Showing \(total) of \(indexed) indexed results")
            }
            if virtualGathering { statusLabel.stringValue += L(" · 仍在查询…", " · Searching…") }
        }
        statusLabel.textColor = .secondaryLabelColor
        updateSelectionActionPill(selected: selected, selectedSize: totalSelectedSize)
    }

    /// Volume queries can block on remote drives. Selection changes reuse the last
    /// snapshot; a bounded worker refreshes at most every 15 seconds per directory.
    private func currentFreeSpaceText() -> String {
        let url = currentDirectory
        let now = ProcessInfo.processInfo.systemUptime
        let cached = capacityCache.flatMap { $0.url == url ? $0 : nil }
        if !updatesPaused, presentationActive, capacityQueryID == nil, cached.map({ now - $0.checkedAt >= 15 }) ?? true {
            let id = UUID()
            capacityQueryID = id
            let operation = BlockOperation()
            capacityOperation = operation
            operation.addExecutionBlock { [weak self, weak operation] in
                guard operation?.isCancelled == false else { return }
                let info = VolumeCapacityInfo.read(for: url)
                guard operation?.isCancelled == false else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.capacityQueryID == id else { return }
                    self.capacityQueryID = nil; self.capacityOperation = nil
                    guard self.currentDirectory == url, !self.updatesPaused, self.presentationActive else { return }
                    self.capacityCache = (url, info?.shortFreeText ?? "", ProcessInfo.processInfo.systemUptime)
                    self.updateStatusBar()
                }
            }
            Self.capacityQueue.addOperation(operation)
        }
        return cached?.text ?? ""
    }

    private func showStatusToast(_ message: String, color: NSColor = .controlAccentColor) {
        statusToastTimer?.invalidate()
        statusLabel.stringValue = message
        statusLabel.toolTip = nil
        statusLabel.textColor = color
        statusToastTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in
            self?.statusToastTimer = nil
            self?.updateStatusBar()
        }
    }

    func selectedFileItems() -> [FileItem] {
        switch browsingMode {
        case .list: return selectedOutlineItems()
        case .thumbnails: return thumbnails?.selectedItems ?? []
        case .space: return selectedSpaceEntries.compactMap(\.availableItem)
        }
    }

    private func selectedOutlineItems() -> [FileItem] {
        outlineView.selectedRowIndexes.compactMap { row in
            (outlineView.item(atRow: row) as? FileNode)?.item
        }
    }

    // MARK: - Actions

    @objc func goBack() {
        onActivate?(self)
        guard let prev = backHistory.popLast() else { return }
        forwardHistory.append(currentDirectory)
        loadDirectory(prev, pushHistory: false, motion: .backward, recordUsage: true)
    }

    @objc func goForward() {
        onActivate?(self)
        guard let next = forwardHistory.popLast() else { return }
        backHistory.append(currentDirectory)
        loadDirectory(next, pushHistory: false, motion: .forward, recordUsage: true)
    }

    @objc func goUp() {
        onActivate?(self)
        let parent = currentDirectory.deletingLastPathComponent()
        if parent.standardizedFileURL != currentDirectory {
            navigate(to: parent)
        }
    }

    @objc func toggleFilterField() {
        onActivate?(self)
        guard filterField.isHidden else {
            cancelFilter()
            return
        }

        breadcrumbBar.isHidden = true
        filterField.isHidden = false
        view.window?.makeFirstResponder(filterField)
        filterClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window === self.view.window,
               [self.filterField, self.filterToggleButton].contains(where: {
                   $0.bounds.contains($0.convert(event.locationInWindow, from: nil))
               }) {
                return event
            }
            self.hideFilterField()
            return event
        }
    }

    @objc private func filterWindowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === view.window { hideFilterField() }
    }

    private func hideFilterField() {
        guard !filterField.isHidden else { return }
        if let filterClickMonitor {
            NSEvent.removeMonitor(filterClickMonitor)
            self.filterClickMonitor = nil
        }
        if let editor = filterField.currentEditor(), view.window?.firstResponder === editor {
            focusTable()
        }
        filterField.isHidden = true
        breadcrumbBar.isHidden = false
        updateFilterButton()
    }

    private func clearFilterField() {
        filterText = ""
        filterField.stringValue = ""
        hideFilterField()
        updateFilterButton()
    }

    private func cancelFilter() {
        let hadFilter = !filterText.isEmpty
        clearFilterField()
        if hadFilter { applyFilterAndSort() }
    }

    private func updateFilterButton() {
        filterToggleButton.contentTintColor = filterText.isEmpty ? .secondaryLabelColor : .controlAccentColor
        filterToggleButton.toolTip = filterText.isEmpty
            ? L("筛选当前工作区 (⌘F)", "Filter Current Workspace (⌘F)")
            : L("已筛选：\(filterText)", "Filtered by: \(filterText)")
    }

    @objc private func showMoreMenu(_ sender: NSButton) {
        onActivate?(self)
        let menu = ContextMenuBuilder.buildMenu(for: [], handler: self)
        let origin = NSPoint(x: 0, y: sender.bounds.height + 2)
        menu.popUp(positioning: nil, at: origin, in: sender)
    }

    @objc private func toggleHiddenButtonClicked() {
        onActivate?(self)
        toggleHiddenFiles()
    }

    func beginEditingPathBar() {
        breadcrumbBar.beginEditingPath()
    }

    @objc private func handleDoubleClick() {
        let clicked = outlineView.clickedRow
        guard clicked >= 0, let node = outlineView.item(atRow: clicked) as? FileNode else { return }
        openItems([node.item])
    }

    @objc private func clipboardChanged() {
        guard renameEditor == nil, !updatesPaused else { return }
        let visible = outlineView.rows(in: outlineView.visibleRect)
        guard visible.location != NSNotFound, visible.length > 0 else { return }
        outlineView.reloadData(
            forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
            columnIndexes: IndexSet(integersIn: 0..<outlineView.numberOfColumns)
        )
    }

    // MARK: - Keyboard Shortcuts

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if browsingMode == .list && (keyCode == 123 || keyCode == 124) && (flags.isEmpty || flags == .option) {
            let row = outlineView.selectedRow
            if row >= 0, let node = outlineView.item(atRow: row) as? FileNode {
                if keyCode == 124 {
                    if node.item.isNavigableFolder {
                        if !outlineView.isItemExpanded(node) {
                            setOutlineExpanded(node, expanded: true, recursive: flags == .option)
                            return true
                        } else if flags == .option {
                            setOutlineExpanded(node, expanded: true, recursive: true)
                            return true
                        } else if outlineView.numberOfChildren(ofItem: node) > 0, row + 1 < outlineView.numberOfRows {
                            outlineView.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
                            outlineView.scrollRowToVisible(row + 1)
                            return true
                        }
                    }
                } else {
                    if outlineView.isItemExpanded(node) {
                        setOutlineExpanded(node, expanded: false, recursive: flags == .option)
                        return true
                    } else if let parent = outlineView.parent(forItem: node) {
                        let parentRow = outlineView.row(forItem: parent)
                        if parentRow >= 0 {
                            outlineView.selectRowIndexes(IndexSet(integer: parentRow), byExtendingSelection: false)
                            outlineView.scrollRowToVisible(parentRow)
                            return true
                        }
                    }
                }
            }
        }
        if keyCode == 48 && flags.isEmpty {
            onCycleNextPane?(self)
            return true
        }
        if keyCode == 49 && flags.isEmpty {
            let items = selectedFileItems()
            if !items.isEmpty {
                quickLookItems(items)
                return true
            }
        }
        if (keyCode == 36 || keyCode == 76) && flags.isEmpty {
            let items = selectedFileItems()
            if !items.isEmpty {
                switch AppSettings.shared.enterKeyAction {
                case .rename:
                    renameSelection(items)
                case .open:
                    openItems(items)
                }
                return true
            }
        }
        if keyCode == 120 && flags.isEmpty {
            let items = selectedFileItems()
            if !items.isEmpty {
                renameSelection(items)
                return true
            }
        }
        if keyCode == 96 && flags.isEmpty {
            refreshDirectory()
            return true
        }
        if keyCode == 51 && flags.isEmpty {
            switch AppSettings.shared.backspaceKeyAction {
            case .moveToTrash:
                let items = selectedFileItems()
                if !items.isEmpty { moveToTrashItems(items) }
                return true
            case .goUp:
                goUp()
                return true
            case .none:
                return true
            }
        }
        if keyCode == 51 && flags == .command {
            let items = selectedFileItems()
            if !items.isEmpty {
                moveToTrashItems(items)
                return true
            }
        }
        if keyCode == 51 && flags == [.command, .option] {
            let items = selectedFileItems()
            if !items.isEmpty {
                deletePermanentlyItems(items)
                return true
            }
        }
        if flags == [.command, .option] && chars == "c" {
            let items = selectedFileItems()
            let urls = items.isEmpty ? [currentDirectory] : items.map { $0.url }
            copyPaths(urls, namesOnly: false)
            return true
        }
        if keyCode == 126 && flags == .command {
            goUp()
            return true
        }
        if keyCode == 125 && flags == .command {
            let items = selectedFileItems()
            if !items.isEmpty {
                openItems(items)
                return true
            }
        }
        if flags == .command && chars == "[" {
            goBack()
            return true
        }
        if flags == .command && chars == "]" {
            goForward()
            return true
        }
        if flags == .command {
            switch chars {
            case "o":
                let items = selectedFileItems()
                if !items.isEmpty {
                    openItems(items)
                    return true
                }
            case "r":
                refreshDirectory()
                return true
            case "f":
                toggleFilterField()
                return true
            case "l":
                beginEditingPathBar()
                return true
            default:
                break
            }
        }
        if flags == [.command, .shift] {
            switch chars {
            case "n":
                createNewItem(template: .folder, in: currentDirectory)
                return true
            case "g":
                beginEditingPathBar()
                return true
            case ".":
                toggleHiddenFiles()
                return true
            default:
                break
            }
        }
        if flags == [.command, .option] && chars == "n" {
            createNewItem(template: .plainText, in: currentDirectory)
            return true
        }
        if flags == .command && chars == "d" {
            let items = selectedFileItems()
            if !items.isEmpty {
                duplicateItems(items)
                return true
            }
        }
        if flags == [.command, .option] && chars == "v" {
            pasteMoveIntoDirectory(currentDirectory)
            return true
        }
        if flags == [.command, .control] && chars == "a" {
            let items = selectedFileItems()
            if !items.isEmpty {
                makeAliases(for: items)
                return true
            }
        }
        if flags == [.command, .control, .option] && chars == "a" {
            let items = selectedFileItems()
            if !items.isEmpty {
                makeSymbolicLinks(for: items)
                return true
            }
        }
        return false
    }

    // MARK: - ContextMenuActionHandler

    func openItems(_ items: [FileItem]) {
        FileActions.open(items, navigate: navigate(to:)) { [weak self] archive in
            self?.previewArchive(archive)
        }
    }

    func openItem(_ item: FileItem, withApplication appURL: URL) {
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([item.url], withApplicationAt: appURL, configuration: config, completionHandler: nil)
    }

    func setFocusZoomState(visible: Bool, maximized: Bool) {
        let tip = maximized ? L("恢复多分区布局", "Restore Multi-Pane Layout") : L("专注放大当前分区", "Focus Zoom Pane")
        let width: CGFloat = visible ? 24 : 0
        guard focusZoomButton.toolTip != tip || focusZoomButton.isHidden == visible || focusZoomWidthConstraint?.constant != width else { return }
        focusZoomButton.isHidden = !visible
        focusZoomWidthConstraint?.constant = width
        let symbol = maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        focusZoomButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        focusZoomButton.contentTintColor = maximized ? .controlAccentColor : .secondaryLabelColor
        focusZoomButton.toolTip = tip
        focusZoomButton.setAccessibilityLabel(tip)
    }

    @objc private func focusZoomClicked(_ sender: NSButton) {
        FinderMotion.triggerSymbolFeedback(on: sender, kind: .pop)
        onToggleFocusZoom?(self)
    }

    func quickLookItems(_ items: [FileItem]) {
        FilePreviewController.shared.toggle(
            items.map(\.url),
            relativeTo: view.window,
            sourceFrameForItem: { [weak self] url in self?.quickLookIconFrame(for: url) },
            onExtractAll: { [weak self] url, password in
                guard let self, let target = FileItem(url: url) else { return }
                self.presentArchiveSheet(for: .extract, items: [target], initialPassword: password)
            },
            onExtractSelected: { [weak self] url, selectedPaths, password in
                guard let self, let target = FileItem(url: url) else { return }
                self.presentArchiveSheet(for: .extract, items: [target], initialPassword: password, selectedEntryPaths: selectedPaths)
            },
            onStepPreview: { [weak self] delta in
                self?.stepPreviewSelection(delta: delta)
            },
            allowHorizontalStep: browsingMode == .thumbnails
        )
    }

    private func quickLookIconFrame(for url: URL) -> NSRect? {
        guard browsingMode == .list, let window = view.window, window.isVisible,
              !window.isMiniaturized,
              let nameColumn = outlineView.outlineTableColumn else { return nil }
        let visible = outlineView.visibleRect
        let rows = outlineView.rows(in: visible)
        guard rows.location != NSNotFound, rows.length > 0 else { return nil }
        let requested = url.standardizedFileURL
        // Only look at realized visible rows. A stale selection or offscreen
        // item should fade rather than collapse into an unrelated list row.
        let end = min(NSMaxRange(rows), outlineView.numberOfRows)
        guard rows.location < end,
              let row = (rows.location..<end).first(where: {
                  (outlineView.item(atRow: $0) as? FileNode)?.item.url.standardizedFileURL == requested
              }) else { return nil }
        let column = outlineView.column(withIdentifier: nameColumn.identifier)
        guard column >= 0,
              let cell = outlineView.view(atColumn: column, row: row, makeIfNecessary: false) as? NSTableCellView,
              let icon = cell.imageView, icon.window === window, !icon.isHiddenOrHasHiddenAncestor,
              let rect = QuickLookSourceAnchor.visibleIconFrame(icon.convert(icon.bounds, to: outlineView), in: visible) else {
            return nil
        }
        return window.convertToScreen(outlineView.convert(rect, to: nil))
    }

    private func stepPreviewSelection(delta: Int) -> [URL]? {
        guard !updatesPaused else { return nil }
        switch browsingMode {
        case .list:
            let total = outlineView.numberOfRows
            guard total > 0 else { return nil }
            let current = outlineView.selectedRow
            let target = current < 0 ? (delta > 0 ? 0 : total - 1) : (current + delta)
            guard target >= 0, target < total,
                  let node = outlineView.item(atRow: target) as? FileNode else {
                return nil
            }
            outlineView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
            outlineView.scrollRowToVisible(target)
            browsingSelectionChanged()
            return [node.item.url]
        case .thumbnails:
            let items = rootNodes.map(\.item)
            guard !items.isEmpty else { return nil }
            let currentURL = thumbnails?.selectedItems.first?.url.standardizedFileURL
            let currentIdx = currentURL.flatMap { url in
                items.firstIndex(where: { $0.url.standardizedFileURL == url })
            }
            let targetIdx = currentIdx.map { $0 + delta } ?? (delta > 0 ? 0 : items.count - 1)
            guard items.indices.contains(targetIdx) else { return nil }
            let nextURL = items[targetIdx].url
            thumbnails?.display(items, selection: [nextURL], scrollToSelection: true)
            browsingSelectionChanged()
            return [nextURL]
        case .space:
            return nil
        }
    }

    func cutItems(_ items: [FileItem]) {
        FileClipboard.shared.cut(urls: items.map { $0.url })
        let msg = L("已剪切 \(items.count) 项", "Cut \(items.count) item(s)")
        showStatusToast(msg)
        DynamicIslandHUD.shared.showStatus(
            symbol: "scissors",
            title: L("已剪切", "Cut"),
            detail: items.count == 1 ? items[0].name : L("共 \(items.count) 项", "\(items.count) items"),
            accentColor: .systemOrange
        )
    }

    func copyItems(_ items: [FileItem]) {
        FileClipboard.shared.copy(urls: items.map { $0.url })
        let msg = L("已复制 \(items.count) 项", "Copied \(items.count) item(s)")
        showStatusToast(msg)
        DynamicIslandHUD.shared.showStatus(
            symbol: "doc.on.doc.fill",
            title: L("已复制", "Copied"),
            detail: items.count == 1 ? items[0].name : L("共 \(items.count) 项", "\(items.count) items"),
            accentColor: .systemGreen
        )
    }

    func copyPaths(_ urls: [URL], namesOnly: Bool) {
        if let message = FileActions.copyPaths(urls, namesOnly: namesOnly) {
            showStatusToast(message)
            DynamicIslandHUD.shared.showStatus(
                symbol: "link",
                title: namesOnly ? L("已复制名称", "Copied Name") : L("已复制路径", "Copied Path"),
                detail: urls.count == 1 ? urls[0].lastPathComponent : L("共 \(urls.count) 项", "\(urls.count) items"),
                accentColor: .systemGreen
            )
        }
    }

    func pasteMoveIntoDirectory(_ directory: URL) {
        if let request = FileOperations.pasteRequest(into: directory, clipboard: .shared, forceMove: true) {
            startTransfer(request)
        }
    }

    func duplicateItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        let grouped = Dictionary(grouping: items, by: { $0.url.deletingLastPathComponent().standardizedFileURL })
        for (dir, group) in grouped {
            let request = FileTransferRequest(urls: group.map(\.url), destination: dir, copy: true)
            startTransfer(request, alwaysKeepBoth: true)
        }
    }

    func makeAliases(for items: [FileItem]) {
        guard !items.isEmpty else { return }
        do {
            let created = try FileOperations.createAliases(for: items.map(\.url))
            reloadFilesFromDisk(selecting: created)
            showStatusToast(L("已制作 \(created.count) 个替身", "Created \(created.count) alias(es)"))
        } catch {
            showErrorAlert(title: L("制作替身失败", "Couldn’t Make Alias"), error: error)
        }
    }

    func makeSymbolicLinks(for items: [FileItem]) {
        guard !items.isEmpty else { return }
        do {
            let created = try FileOperations.createSymbolicLinks(for: items.map(\.url))
            reloadFilesFromDisk(selecting: created)
            showStatusToast(L("已创建 \(created.count) 个软链接", "Created \(created.count) symlink(s)"))
        } catch {
            showErrorAlert(title: L("创建软链接失败", "Couldn’t Create Symlink"), error: error)
        }
    }

    func pasteIntoDirectory(_ directory: URL) {
        if let request = FileOperations.pasteRequest(into: directory, clipboard: .shared) {
            startTransfer(request)
            return
        }
        do {
            if let createdURL = try FileOperations.pasteImageFromClipboard(into: directory, clipboard: .shared) {
                if directory.standardizedFileURL == currentDirectory {
                    reloadFilesFromDisk(selecting: [createdURL])
                } else {
                    reloadFilesFromDisk()
                }
                showStatusToast(L("已粘贴图片：\(createdURL.lastPathComponent)", "Pasted Image: \(createdURL.lastPathComponent)"))
            }
        } catch {
            showErrorAlert(title: L("粘贴图片失败", "Couldn’t Paste Image"), error: error)
        }
    }

    @discardableResult
    func startTransfer(_ request: FileTransferRequest, alwaysKeepBoth: Bool = false) -> Bool {
        let center = TransferWindowController.shared
        let row = TransferWindowController.Row(request: request)
        let destination = request.destination
        let transferStartedAt = CACurrentMediaTime()
        let largeTransferThresholdBytes: Int64 = 10 * 1024 * 1024
        let started = FileOperations.runTransfer(request, control: row.control, resolveConflict: { conflict in
            alwaysKeepBoth ? .keepBoth : center.resolve(conflict, for: row)
        }, onProgress: { [weak self] progress in
            row.update(progress)
            let elapsed = CACurrentMediaTime() - transferStartedAt
            let isLargeOrOngoing = (progress.totalBytes ?? 0) >= largeTransferThresholdBytes || elapsed >= 0.25
            if isLargeOrOngoing {
                self?.showTransferProgressIntent(copy: request.copy, destination: destination, progress: progress)
            }
        }, completion: { [weak self] result in
            center.complete(row, result: result)
            self?.hideDragIntent()
            let report: FileTransferReport
            switch result {
            case .success(let completed):
                report = completed
            case .failure(let error):
                report = (error as? FileTransferFailure)?.report ?? FileTransferReport()
            }
            FileUndoHistory.shared.record(.move, changes: report.moves)
            self?.refreshAfterTransfer(report.destinations, in: destination)
            let outcome = TransferOutcome(requested: row.total, result: result)
            if outcome.kind == .complete {
                // 传输中心在最后一个任务结束时才收起进度胶囊；仍有任务进行时不打断它。
                if !TransferWindowController.hasActiveTransfers {
                    HUDFileResultPresenter.showTransfer(copy: request.copy, destination: destination,
                                                        destinations: report.destinations,
                                                        undoRecorded: !report.moves.isEmpty)
                }
                let count = outcome.completed
                self?.showStatusToast(request.copy
                    ? L("已复制 \(count) 项", "Copied \(count) item(s)")
                    : L("已移动 \(count) 项", "Moved \(count) item(s)"))
            } else {
                var parts = [L("已完成 \(outcome.completed)/\(outcome.requested) 项", "Completed \(outcome.completed)/\(outcome.requested) items")]
                if outcome.skipped > 0 { parts.append(L("跳过 \(outcome.skipped)", "\(outcome.skipped) skipped")) }
                if outcome.termination == .failed { parts.append(L("有失败", "Failed")) }
                if outcome.termination == .cancelled { parts.append(L("已取消", "Cancelled")) }
                if outcome.warningCount > 0 { parts.append(L("需检查", "Review needed")) }
                self?.showStatusToast(parts.joined(separator: " · "),
                                      color: outcome.kind == .failed ? .systemRed : .systemOrange)
            }
        })
        if started { center.add(row) }
        return started
    }

    private func refreshAfterTransfer(_ urls: [URL], in directory: URL) {
        guard !urls.isEmpty else { return }
        let path = directory.standardizedFileURL.path
        let currentPath = currentDirectory.path
        if path == currentPath {
            let displayedURLs = urls.map { currentDirectory.appendingPathComponent($0.lastPathComponent) }
            pendingArrivalDeadline = CACurrentMediaTime() + 2
            pendingArrivalHighlightURLs.formUnion(displayedURLs.map(\.standardizedFileURL))
            reloadFilesFromDisk(selecting: displayedURLs)
        } else if path.hasPrefix(currentPath.hasSuffix("/") ? currentPath : currentPath + "/") {
            // Dropping into a folder represented by a visible row/cell acknowledges the folder
            // only after real destinations were reported; never show a leaf that is not in view.
            let remaining = directory.standardizedFileURL.pathComponents.dropFirst(currentDirectory.pathComponents.count)
            if let first = remaining.first {
                pendingArrivalDeadline = CACurrentMediaTime() + 2
                pendingArrivalHighlightURLs.insert(currentDirectory.appendingPathComponent(first).standardizedFileURL)
            }
            reloadFilesFromDisk()
        }
    }

    func createNewItem(template: NewFileTemplate, in directory: URL) {
        do {
            let created = try FileOperations.createItem(template: template, in: directory)
            if directory.standardizedFileURL == currentDirectory {
                if browsingMode == .thumbnails {
                    setBrowsingMode(.list)
                }
                if !filterText.isEmpty,
                   !created.lastPathComponent.lowercased().contains(filterText.lowercased()) {
                    clearFilterField()
                }
                pendingRenameURL = created.standardizedFileURL
                reloadFilesFromDisk(selecting: [created])
            } else {
                reloadFilesFromDisk()
                showStatusToast(L("已创建：\(created.lastPathComponent)", "Created: \(created.lastPathComponent)"))
            }
        } catch {
            showErrorAlert(title: L("新建失败", "Couldn’t Create Item"), error: error)
        }
    }

    private func renameSelection(_ items: [FileItem]) {
        if items.count == 1, let item = items.first {
            renameItem(item)
        } else {
            batchRenameItems(items)
        }
    }

    func batchRenameItems(_ items: [FileItem]) {
        guard items.count > 1, batchRenameSheet == nil, let window = view.window, window.attachedSheet == nil else { return }
        let sheet = BatchRenameSheet(items: items)
        batchRenameSheet = sheet
        sheet.present(for: window) { [weak self] renamed in
            guard let self else { return }
            self.batchRenameSheet = nil
            if !renamed.isEmpty {
                HUDFileResultPresenter.showRename(to: renamed)
                if case .directory = self.paneMode {
                    self.reloadFilesFromDisk(selecting: renamed)
                } else {
                    self.refreshDirectory()
                }
            }
            self.focusTable()
        }
    }

    func renameItem(_ item: FileItem) {
        if browsingMode == .thumbnails { setBrowsingMode(.list) }
        if browsingMode == .space {
            renameSpaceItem(item)
            return
        }
        guard renameEditor == nil,
              let row = (0..<outlineView.numberOfRows).first(where: {
                  (outlineView.item(atRow: $0) as? FileNode)?.item.url == item.url
              }),
              let nameColumn = outlineView.outlineTableColumn else { return }

        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
        let column = outlineView.column(withIdentifier: nameColumn.identifier)
        guard column >= 0,
              let cell = outlineView.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
              let field = cell.textField else { return }

        let filename = item.url.lastPathComponent
        var ancestors: [URL] = []
        var current = outlineView.item(atRow: row)
        while let node = current, let parent = outlineView.parent(forItem: node) as? FileNode {
            ancestors.insert(parent.item.url, at: 0)
            current = parent
        }
        renameEditor = (item, field, ancestors)
        field.stringValue = filename
        field.delegate = self
        field.usesSingleLineMode = true
        (field.cell as? NSTextFieldCell)?.isScrollable = true
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = true
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.selectText(nil)
        if let editor = field.currentEditor() as? NSTextView {
            let stem = item.isDirectory ? filename : (filename as NSString).deletingPathExtension
            editor.setSelectedRange(NSRange(location: 0, length: (stem as NSString).length))
        }
    }

    private func renameSpaceItem(_ item: FileItem) {
        guard let window = view.window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = L("重命名“\(item.name)”", "Rename “\(item.name)”")
        alert.addButton(withTitle: L("重命名", "Rename"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 24))
        field.stringValue = item.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            do {
                let renamed = try FileOperations.rename(url: item.url, to: field.stringValue)
                if renamed.path != item.url.path, let identity = try? FileIdentity(renamed) {
                    FileUndoHistory.shared.record(.rename, changes: [.init(original: item.url, current: renamed, identity: identity)])
                    HUDFileResultPresenter.showRename(to: [renamed])
                }
                self.spaceAnalysis.scan(self.currentDirectory)
            } catch {
                self.showErrorAlert(title: L("重命名失败", "Couldn’t Rename"), error: error)
            }
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, renameEditor?.field === field else { return }
        finishRename(commit: true, focusList: false)
    }

    private func finishRename(commit: Bool, focusList: Bool) {
        guard let state = renameEditor else { return }
        let field = state.field
        let rawProposed = field.currentEditor()?.string ?? field.stringValue
        let trimmedProposed = rawProposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalName = state.item.url.lastPathComponent
        let refresh = refreshAfterEditing
        renameEditor = nil
        refreshAfterEditing = false
        field.delegate = nil
        if focusList { focusTable() }
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        (field.cell as? NSTextFieldCell)?.isScrollable = false
        field.lineBreakMode = .byTruncatingMiddle
        field.stringValue = state.item.name

        guard commit, !trimmedProposed.isEmpty, trimmedProposed != originalName else {
            if refresh { reloadFilesFromDisk() }
            return
        }
        performRename(
            item: state.item,
            ancestors: state.ancestors,
            to: trimmedProposed,
            selectRenamed: focusList,
            refreshOnFailure: refresh
        )
    }

    private func performRename(
        item: FileItem,
        ancestors: [URL],
        to proposed: String,
        selectRenamed: Bool,
        refreshOnFailure: Bool
    ) {
        do {
            let renamed = try FileOperations.rename(url: item.url, to: proposed)
            if renamed.path != item.url.path, let identity = try? FileIdentity(renamed) {
                FileUndoHistory.shared.record(.rename, changes: [
                    FileChange(original: item.url, current: renamed, identity: identity)
                ])
                HUDFileResultPresenter.showRename(to: [renamed])
            }
            if case .directory = paneMode {
                reloadFilesFromDisk(selecting: selectRenamed ? [renamed] : nil, expanding: ancestors)
            } else {
                refreshDirectory()
            }
        } catch {
            if refreshOnFailure { reloadFilesFromDisk() }
            DispatchQueue.main.async { [weak self] in
                self?.showErrorAlert(title: L("重命名失败", "Couldn’t Rename"), error: error)
            }
        }
    }

    func compressItems(_ items: [FileItem], immediately: Bool) {
        presentArchiveSheet(for: .compress, items: items, immediately: immediately)
    }

    func extractItems(_ items: [FileItem]) {
        presentArchiveSheet(for: .extract, items: items)
    }

    func previewArchive(_ item: FileItem) {
        ArchivePreviewPanel.shared.present(
            archiveURL: item.url,
            relativeTo: view.window,
            onExtractAll: { [weak self] url, password in
                guard let self, let target = FileItem(url: url) else { return }
                self.presentArchiveSheet(for: .extract, items: [target], initialPassword: password)
            },
            onExtractSelected: { [weak self] url, selectedPaths, password in
                guard let self, let target = FileItem(url: url) else { return }
                self.presentArchiveSheet(for: .extract, items: [target], initialPassword: password, selectedEntryPaths: selectedPaths)
            }
        )
    }

    func uninstallApp(_ item: FileItem) {
        onUninstallApp?(item.url)
    }

    func toggleFavoriteFolder(_ url: URL) {
        let added = SidebarViewController.toggleFavorite(url)
        showStatusToast(added
            ? L("已添加到个人收藏：\(url.lastPathComponent)", "Added to Favorites: \(url.lastPathComponent)")
            : L("已从个人收藏移除：\(url.lastPathComponent)", "Removed from Favorites: \(url.lastPathComponent)"))
    }

    private func presentArchiveSheet(
        for action: ArchiveAction,
        items: [FileItem],
        immediately: Bool = false,
        initialPassword: String? = nil,
        selectedEntryPaths: Set<String>? = nil
    ) {
        guard let first = items.first, let window = view.window,
              window.attachedSheet == nil, archiveSheet == nil else { return }
        let sourceParent = first.url.deletingLastPathComponent()
        let sameParent = items.allSatisfy { $0.url.deletingLastPathComponent() == sourceParent }
        let directory = sameParent && paneMode != .directory(currentDirectory) ? sourceParent : currentDirectory
        let sheet = ArchiveOperationSheet(
            action: action,
            items: items,
            directory: directory,
            initialPassword: initialPassword,
            selectedEntryPaths: selectedEntryPaths
        )
        archiveSheet = sheet
        sheet.begin(in: window, immediately: immediately) { [weak self] request, urls in
            guard let self, let first = urls.first else { return }
            let flags = request.settings.flags
            if flags.includes(.trashSource) {
                self.moveToTrashItems(items)
            }
            if request.action == .extract && flags.includes(.openResult) {
                self.navigate(to: urls.count == 1 ? first : request.directory)
                if urls.count > 1 { self.reloadFilesFromDisk(selecting: urls) }
                self.focusTable()
            } else if request.action == .compress, flags.includes(.selectResult),
                      self.paneMode == .directory(request.directory.standardizedFileURL) {
                self.reloadFilesFromDisk(selecting: urls)
            }
            let name = urls.count == 1 ? first.lastPathComponent : L("\(urls.count) 个结果", "\(urls.count) results")
            self.showStatusToast(request.action == .compress ? L("已创建 \(name)", "Created \(name)")
                                                            : L("已解压到 \(name)", "Extracted to \(name)"))
            HUDFileResultPresenter.showArchive(extract: request.action == .extract, results: urls)
        } didClose: { [weak self] in
            self?.archiveSheet = nil
        }
    }

    func moveToTrashItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        guard let targets = removalTargets(for: items) else { return }
        if items.count == 1,
           let single = items.first,
           single.url.pathExtension.lowercased() == "app",
           let onUninstallApp {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.icon = FileIconCache.shared.icon(forPath: single.url.path, pointSize: 64)
            alert.messageText = L("检测到正在删除应用“\(single.name)”", "Deleting App “\(single.name)”")
            alert.informativeText = L(
                "是否同时扫描并清理该应用在 ~/Library 及隐藏目录中的关联文件？",
                "Would you also like to scan and clean up its associated files in ~/Library and hidden folders?"
            )
            alert.addButton(withTitle: L("彻底卸载（含关联文件）", "Uninstall with Related Files"))
            alert.addButton(withTitle: L("仅移到废纸篓", "Move App Only to Trash"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                switch response {
                case .alertFirstButtonReturn:
                    do {
                        try targets[0].validate()
                        onUninstallApp(single.url)
                    } catch {
                        self?.showErrorAlert(title: L("项目已变化", "Item Changed"), error: error)
                    }
                case .alertSecondButtonReturn:
                    self?.performRemoval(targets, mode: .trash)
                default:
                    break
                }
            }
            AlertPresenter.present(alert, in: view.window, completion: handleResponse)
            return
        }
        let messageText = items.count == 1
            ? L("确定要将“\(items[0].name)”移到废纸篓吗？", "Move “\(items[0].name)” to Trash?")
            : L("确定要将这 \(items.count) 个项目移到废纸篓吗？", "Move \(items.count) items to Trash?")
        AlertPresenter.confirmTrash(
            messageText: messageText,
            informativeText: L("文件将移入系统废纸篓，可在废纸篓中还原。", "Items will be moved to Trash and can be restored from Trash."),
            in: view.window
        ) { [weak self] in
            self?.performRemoval(targets, mode: .trash)
        }
    }

    private func removalTargets(for items: [FileItem]) -> [FileRemovalTarget]? {
        do {
            return try items.map { try FileRemovalTarget(url: $0.url) }
        } catch {
            showErrorAlert(title: L("无法确认删除对象", "Couldn’t Verify Removal Targets"), error: error)
            return nil
        }
    }

    /// The selected objects are frozen before confirmation. File mutation uses
    /// the existing worker queue; undo records survive navigation or window
    /// closure and only successful targets update the space report.
    private func performRemoval(_ targets: [FileRemovalTarget], mode: FileRemovalMode) {
        let origin = paneMode
        let owner = view.window
        showStatusToast(mode == .trash ? L("正在移到废纸篓…", "Moving to Trash…") : L("正在删除…", "Deleting…"))
        FileOperations.performMutation({
            FileOperations.remove(targets, mode: mode)
        }, completion: { [weak self, weak owner] result in
            switch result {
            case .success(let report):
                if mode == .trash {
                    FileUndoHistory.shared.record(.trash, changes: report.trashChanges)
                    if !report.trashChanges.isEmpty {
                        HUDFileResultPresenter.showTrash(changes: report.trashChanges)
                    }
                }
                let feedback = report.isComplete
                    ? (mode == .trash ? L("已移到废纸篓：\(report.completed.count) 项", "Moved \(report.completed.count) items to Trash")
                                      : L("已删除：\(report.completed.count) 项", "Deleted \(report.completed.count) items"))
                    : report.countsText
                if let self, self.paneMode == origin {
                    if case .directory = origin {
                        self.reloadFilesFromDisk()
                    } else {
                        // The search index can lag actual deletion; never
                        // leave confirmed removed entry rows actionable.
                        self.allItems.removeAll { report.completed.contains($0.url.standardizedFileURL) }
                        self.applyFilterAndSort()
                    }
                    self.showStatusToast(feedback, color: report.needsReview ? .systemOrange : .controlAccentColor)
                    if (self.browsingMode == .space || self.spaceAnalysis.report != nil), !report.completed.isEmpty {
                        self.spaceAnalysis.recordTrashFeedback(feedback, preResolvedPaths: report.removedPaths)
                    }
                }
                if report.needsReview {
                    AlertPresenter.showWarning(title: L("检查删除结果", "Review Removal Results"), message: report.reviewText,
                                               in: owner?.isVisible == true ? owner : nil)
                }
            case .failure(let error):
                AlertPresenter.showError(title: L("删除失败", "Removal Failed"), error: error,
                                         in: owner?.isVisible == true ? owner : nil)
            }
        })
    }

    func deletePermanentlyItems(_ items: [FileItem]) {
        guard !items.isEmpty, let targets = removalTargets(for: items) else { return }
        let alert = AlertPresenter.permanentRemovalAlert(names: items.map(\.name))

        AlertPresenter.present(alert, in: view.window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.performRemoval(targets, mode: .permanent) }
        }
    }

    func toggleFinderTag(_ tagName: String, on items: [FileItem]) {
        do {
            try FinderTagStore.toggleTag(tagName, on: items.map { $0.url })
            reloadFilesFromDisk()
            showStatusToast(L("已更新访达标签「\(tagName)」", "Updated Finder tag “\(tagName)”"))
        } catch {
            showErrorAlert(title: L("更新标签失败", "Couldn’t Update Tags"), error: error)
        }
    }

    func showProperties(for urls: [URL]) {
        FileActions.showInfoInFinder(urls, relativeTo: view.window)
    }

    var sharingSourceWindow: NSWindow? { isViewLoaded ? view.window : nil }

    func shareItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        let picker = NSSharingServicePicker(items: items.map(\.url))
        sharingPicker = picker
        DispatchQueue.main.async { [weak self] in
            guard let self, self.outlineView.window != nil else { return }
            let list = self.outlineView
            let row = list.selectedRow
            let visible = list.visibleRect
            let y = row < 0 ? visible.midY : list.rect(ofRow: row).midY
            let anchor = NSRect(x: visible.minX + min(160, visible.width / 2), y: y, width: 1, height: 1)
            picker.show(relativeTo: anchor, of: list, preferredEdge: .maxY)
        }
    }

    func editFinderTags(on items: [FileItem]) {
        guard let window = view.window, window.attachedSheet == nil else { return }
        FinderTagEditor.present(for: items.map(\.url), in: window) { [weak self] error in
            if let error { self?.showErrorAlert(title: L("更新标签失败", "Couldn’t Update Tags"), error: error) }
        }
    }

    func refreshDirectory() {
        guard !updatesPaused else { return }
        switch paneMode {
        case .directory(let directory):
            folderSizes.invalidate(containing: directory, includingDescendants: true)
            reloadFilesFromDisk()
        case .recents:
            showRecents()
        case .tag(let name):
            let tag = FinderTagStore.allTags().first(where: { $0.name == name }) ?? FinderTag(name: name, colorIndex: 0)
            showFinderTag(tag)
        }
    }

    func setSort(column: FileSortColumn, ascending: Bool) {
        if sortColumn != column || sortAscending != ascending { sortedNodes = nil }
        sortColumn = column
        sortAscending = ascending
        if column != .size {
            sizeSortDebounceWork?.cancel()
            sizeSortDebounceWork = nil
        }
        AppStorage.filePaneSortColumnRaw = column.rawValue
        AppStorage.filePaneSortAscending = ascending
        let desired = NSSortDescriptor(key: column.rawValue, ascending: ascending)
        if outlineView.sortDescriptors.first != desired {
            outlineView.sortDescriptors = [desired]
            return
        }
        applyFilterAndSort()
        if column == .size {
            syncFolderSizeDemand()
        }
    }

    func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        reloadFilesFromDisk()
        DynamicIslandHUD.shared.showStatus(
            symbol: showHiddenFiles ? "eye.fill" : "eye.slash.fill",
            title: showHiddenFiles ? L("已显示隐藏文件", "Hidden Files Shown") : L("已隐藏隐藏文件", "Hidden Files Hidden"),
            accentColor: showHiddenFiles ? .controlAccentColor : .secondaryLabelColor
        )
    }

    func setShowHiddenFiles(_ show: Bool) {
        guard showHiddenFiles != show else { return }
        showHiddenFiles = show
        reloadFilesFromDisk()
    }

    private func selectURLs(_ urls: [URL], scroll: Bool) {
        guard !urls.isEmpty else { return }
        let set = Set(urls.map { $0.standardizedFileURL })
        var indices = IndexSet()
        for row in 0..<outlineView.numberOfRows {
            if let node = outlineView.item(atRow: row) as? FileNode,
               set.contains(node.item.url.standardizedFileURL) {
                indices.insert(row)
            }
        }
        if !indices.isEmpty {
            outlineView.selectRowIndexes(indices, byExtendingSelection: false)
            if scroll, let first = indices.first {
                outlineView.scrollRowToVisible(first)
            }
        }
    }

    private func showErrorAlert(title: String, error: Error) {
        AlertPresenter.showError(title: title, error: error, in: view.window)
    }

    // MARK: - NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSSearchField === filterField else { return }
        filterText = filterField.stringValue
        updateFilterButton()
        applyFilterAndSort()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if renameEditor?.field === control {
            switch commandSelector {
            case #selector(NSResponder.cancelOperation(_:)):
                finishRename(commit: false, focusList: true)
            case #selector(NSResponder.insertNewline(_:)):
                finishRename(commit: true, focusList: true)
            default:
                return false
            }
            return true
        }

        guard control === filterField else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            cancelFilter()
        case #selector(NSResponder.insertNewline(_:)):
            hideFilterField()
        default:
            return false
        }
        return true
    }

    // MARK: - NSOutlineViewDataSource

    private func readOutlineChildrenSynchronously(_ node: FileNode) {
        do {
            let items = try DirectoryReader.items(at: node.item.url).filter { showHiddenFiles || !$0.isHidden }
            let resolver: ((FileItem) -> Int64?)? = (sortColumn == .size) ? { [weak self] in self?.resolvedSizeForSort($0) } : nil
            node.children = FileItem.sort(items, by: sortColumn, ascending: sortAscending, foldersFirst: true, sizeResolver: resolver).map(FileNode.init(item:))
            node.childrenError = nil
        } catch {
            node.children = []
            node.childrenError = error
        }
    }

    /// Expanding one ordinary directory does not enumerate the filesystem on AppKit's
    /// data-source thread. The rare explicit recursive expansion / restoring a selected
    /// nested path keeps its deterministic synchronous semantics.
    private func requestOutlineChildren(_ node: FileNode) {
        guard node.children == nil, node.childrenLoadOperation == nil, node.item.isNavigableFolder else { return }
        let id = UUID(), url = node.item.url, directory = currentDirectory
        let hidden = showHiddenFiles, column = sortColumn, ascending = sortAscending
        let sizes = folderSizes
        let useFolderSizes = column == .size && folderSizesEnabled() && !isCurrentDirectoryRemote
        let operation = BlockOperation()
        node.childrenLoadID = id
        node.childrenLoadOperation = operation
        operation.addExecutionBlock { [weak self, weak node, weak operation] in
            guard operation?.isCancelled == false, node != nil else { return }
            let result = Result { () -> [FileItem] in
                let items = try DirectoryReader.items(at: url).filter { hidden || !$0.isHidden }
                let resolver: ((FileItem) -> Int64?)? = useFolderSizes ? { item in
                    if let direct = item.fileSize, !(item.isNavigableFolder || (item.isDirectory && item.isPackage)) { return direct }
                    if let cached = sizes.cachedMeasurement(for: item.url, modifiedAt: item.modificationDate), cached.state != .unavailable {
                        return cached.bytes
                    }
                    if let stale = sizes.lastMeasurement(for: item.url), stale.state != .unavailable {
                        return stale.bytes
                    }
                    return item.fileSize
                } : nil
                return FileItem.sort(items, by: column, ascending: ascending, foldersFirst: true, sizeResolver: resolver)
            }
            guard operation?.isCancelled == false else { return }
            DispatchQueue.main.async { [weak self, weak node] in
                guard let self, let node, node.childrenLoadID == id else { return }
                node.childrenLoadOperation = nil; node.childrenLoadID = nil
                guard self.currentDirectory == directory, !self.updatesPaused,
                      self.outlineView.row(forItem: node) >= 0 else { return }
                guard self.showHiddenFiles == hidden, self.sortColumn == column, self.sortAscending == ascending else {
                    if node.requestedExpanded { self.requestOutlineChildren(node) }
                    return
                }
                switch result {
                case .success(let items): node.children = items.map(FileNode.init(item:)); node.childrenError = nil
                case .failure(let error): node.children = []; node.childrenError = error
                }
                guard node.requestedExpanded else { return }
                self.outlineView.reloadItem(node, reloadChildren: true)
                if !self.outlineView.isItemExpanded(node) { self.outlineView.expandItem(node) }
                if let error = node.childrenError { self.showStatusToast(error.localizedDescription) }
                if self.isCurrentDirectoryCloud, let children = node.children {
                    self.scheduleCloudSyncStatusEnrichment(for: children.map(\.item), directory: directory, parentNode: node)
                }
            }
        }
        Self.childReadQueue.addOperation(operation)
    }

    private func scheduleCloudSyncStatusEnrichment(for items: [FileItem], directory: URL, parentNode: FileNode? = nil) {
        guard !items.isEmpty else { return }
        let generation = cloudEnrichmentGeneration
        CloudSyncStatusResolver.resolveAsync(items: items) { [weak self, weak parentNode] statuses in
            guard let self,
                  self.cloudEnrichmentGeneration == generation,
                  self.currentDirectory == directory,
                  !self.updatesPaused else { return }
            if let parentNode {
                guard let children = parentNode.children else { return }
                var changed = false
                for child in children {
                    if let status = statuses[child.item.url], child.item.cloudSyncStatus != status {
                        child.item.cloudSyncStatus = status
                        changed = true
                    }
                }
                if changed, self.browsingMode == .list, self.outlineView.row(forItem: parentNode) >= 0,
                   self.renameEditor == nil, self.outlineView.currentEditor() == nil {
                    let nameCol = self.outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.name.rawValue))
                    if nameCol >= 0 {
                        var rowsToReload = IndexSet()
                        for child in children {
                            let r = self.outlineView.row(forItem: child)
                            if r >= 0 { rowsToReload.insert(r) }
                        }
                        if !rowsToReload.isEmpty {
                            self.outlineView.reloadData(forRowIndexes: rowsToReload, columnIndexes: IndexSet(integer: nameCol))
                        }
                    }
                }
                return
            }

            var updatedAll = false
            for idx in self.allItems.indices {
                if let status = statuses[self.allItems[idx].url], self.allItems[idx].cloudSyncStatus != status {
                    self.allItems[idx].cloudSyncStatus = status
                    updatedAll = true
                }
            }
            // Root-array indices are not row indices once folders are expanded, so
            // resolve the real outline row for each node.
            var changedRows = IndexSet()
            for node in self.rootNodes {
                if let status = statuses[node.item.url], node.item.cloudSyncStatus != status {
                    node.item.cloudSyncStatus = status
                    let row = self.outlineView.row(forItem: node)
                    if row >= 0 { changedRows.insert(row) }
                }
            }
            guard updatedAll || !changedRows.isEmpty else { return }
            if self.browsingMode == .list, !changedRows.isEmpty,
               self.renameEditor == nil, self.outlineView.currentEditor() == nil {
                let nameCol = self.outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.name.rawValue))
                if nameCol >= 0 {
                    self.outlineView.reloadData(forRowIndexes: changedRows, columnIndexes: IndexSet(integer: nameCol))
                }
            } else if self.browsingMode == .thumbnails {
                self.thumbnails?.display(self.rootNodes.map(\.item), selection: self.selectedFileItems().map(\.url), scrollToSelection: false)
            }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? FileNode else { return rootNodes.count }
        if node.children == nil, node.item.isNavigableFolder {
            if isRestoringOutlineExpansion {
                node.childrenLoadOperation?.cancel(); node.childrenLoadOperation = nil; node.childrenLoadID = nil
                readOutlineChildrenSynchronously(node)
            } else if node.requestedExpanded || outlineView.isItemExpanded(node) {
                requestOutlineChildren(node)
            }
        }
        return node.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? FileNode else {
            guard index >= 0 && index < rootNodes.count else { return NSNull() }
            return rootNodes[index]
        }
        guard let children = node.children, index >= 0 && index < children.count else { return NSNull() }
        return children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? FileNode else { return false }
        return node.item.isNavigableFolder
    }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let desc = outlineView.sortDescriptors.first,
              let key = desc.key,
              let col = FileSortColumn(rawValue: key) else { return }
        setSort(column: col, ascending: desc.ascending)
    }

    // Drag & Drop Source (Full Cross-App Compatibility: SSH clients, Terminals, Browsers, Finder)
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? FileNode else { return nil }
        return node.item.url.standardizedFileURL as NSURL
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
        let paths = draggedItems.compactMap { ($0 as? FileNode)?.item.url.standardizedFileURL.path }
        guard !paths.isEmpty else { return }
        FileObjectMotion.configureDrag(session, count: paths.count)
        let legacyFilenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        session.draggingPasteboard.addTypes([legacyFilenamesType, .string], owner: nil)
        session.draggingPasteboard.setPropertyList(paths, forType: legacyFilenamesType)
        session.draggingPasteboard.setString(paths.joined(separator: "\n"), forType: .string)
        FileShelfController.shared.beginNativeFileDrag(session)
    }

    private func cancelSpringLoad() {
        springLoadWorkItem?.cancel()
        springLoadWorkItem = nil
        springLoadTarget = nil
    }

    private func scheduleSpringLoad(for node: FileNode) {
        if springLoadTarget === node { return }
        cancelSpringLoad()
        guard !outlineView.isItemExpanded(node) else { return }
        springLoadTarget = node
        let work = DispatchWorkItem { [weak self, weak node] in
            guard let self, let node, self.springLoadTarget === node else { return }
            self.springLoadWorkItem = nil
            self.springLoadTarget = nil
            if self.outlineView.row(forItem: node) >= 0, !self.outlineView.isItemExpanded(node) {
                self.setOutlineExpanded(node, expanded: true, recursive: false)
            }
        }
        springLoadWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    // Drag & Drop Destination
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let targetURL: URL
        if let node = item as? FileNode, node.item.isNavigableFolder {
            outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            scheduleSpringLoad(for: node)
            targetURL = node.item.url
        } else {
            cancelSpringLoad()
            outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
            targetURL = currentDirectory
        }
        let op = fileDropOperation(info)
        showDragIntent(operation: op, targetURL: targetURL)
        return op
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        FileShelfController.shared.endNativeFileDrag(session)
        cancelSpringLoad()
        hideDragIntent()
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        cancelSpringLoad()
        hideDragIntent()
        let node = item as? FileNode
        return acceptFileDrop(info, in: node?.item.isNavigableFolder == true ? node?.item.url : nil)
    }

    private static let promiseDropQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "FinderX.FilePromiseDrop"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private func acceptFileDrop(_ info: NSDraggingInfo, in target: URL?) -> Bool {
        let destination = target ?? currentDirectory
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
           !urls.isEmpty {
            let operation = fileDropOperation(info)
            guard !operation.isEmpty else { return false }
            return startTransfer(FileTransferRequest(urls: urls, destination: destination, copy: operation == .copy))
        }

        if let receivers = info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            let group = DispatchGroup()
            let lock = NSLock()
            var extractedURLs: [URL] = []
            var firstError: Error?
            for receiver in receivers {
                group.enter()
                receiver.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: Self.promiseDropQueue) { fileURL, error in
                    lock.lock()
                    if let error {
                        if firstError == nil { firstError = error }
                    } else {
                        extractedURLs.append(fileURL)
                    }
                    lock.unlock()
                    group.leave()
                }
            }
            group.notify(queue: .main) { [weak self] in
                guard let self else { return }
                if !extractedURLs.isEmpty {
                    self.refreshAfterTransfer(extractedURLs, in: destination)
                    self.showStatusToast(L("已提取 \(extractedURLs.count) 项", "Extracted \(extractedURLs.count) item(s)"))
                } else if let error = firstError {
                    self.showErrorAlert(title: L("提取文件失败", "Couldn’t Extract Files"), error: error)
                }
            }
            return true
        }

        return false
    }

    // MARK: - NSOutlineViewDelegate

    private func setOutlineExpanded(_ node: FileNode, expanded: Bool, recursive: Bool) {
        paneFluidMotion.cancel()
        if recursive && expanded {
            // Recursive expand is explicitly requested; preserve deep selection semantics.
            let previous = isRestoringOutlineExpansion
            isRestoringOutlineExpansion = true
            outlineView.expandItem(node, expandChildren: true)
            isRestoringOutlineExpansion = previous
            return
        }
        if expanded {
            node.requestedExpanded = true
            requestOutlineChildren(node)
        }
        guard !FinderMotion.shouldReduceMotion, outlineView.window != nil else {
            if expanded { outlineView.expandItem(node, expandChildren: recursive) }
            else { outlineView.collapseItem(node, collapseChildren: recursive) }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = FinderMotion.Duration.standard
            context.timingFunction = FinderMotion.Timing.easeOutExpo
            context.allowsImplicitAnimation = true
            // AppKit animates row insertion/removal and neighboring row movement, retaining
            // the native outline data source, row geometry, disclosure and keyboard behavior.
            if expanded { outlineView.animator().expandItem(node, expandChildren: recursive) }
            else { outlineView.animator().collapseItem(node, collapseChildren: recursive) }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        outlineView.reusableRowView(GlassListRowView())
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        if browsingMode == .list { browsingSelectionChanged() }
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? FileNode else { return }
        node.requestedExpanded = true
        if !isRestoringOutlineExpansion { requestOutlineChildren(node) }
    }

    func outlineViewItemWillCollapse(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? FileNode else { return }
        node.requestedExpanded = false
        node.childrenLoadOperation?.cancel(); node.childrenLoadOperation = nil; node.childrenLoadID = nil
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        scheduleFolderSizeDemandSync()
        guard let node = notification.userInfo?["NSObject"] as? FileNode else { return }
        if let error = node.childrenError { showStatusToast(error.localizedDescription) }
        guard !isRestoringOutlineExpansion, !FinderMotion.shouldReduceMotion, outlineView.window != nil else { return }
        let parentRow = outlineView.row(forItem: node)
        guard parentRow >= 0 else { return }
        // Native disclosure motion handles spatial layout. A tiny opacity-only reveal
        // emphasizes newly exposed child rows; their actual hit rectangles never move here.
        let limit = min(outlineView.numberOfRows, parentRow + 9)
        guard parentRow + 1 < limit else { return }
        for row in (parentRow + 1)..<limit {
            guard let item = outlineView.item(atRow: row), outlineView.parent(forItem: item) as? FileNode === node,
                  let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) else { continue }
            rowView.wantsLayer = true
            let reveal = CABasicAnimation(keyPath: "opacity")
            reveal.fromValue = 0.55
            reveal.toValue = 1.0
            reveal.duration = FinderMotion.Duration.quick
            reveal.timingFunction = FinderMotion.Timing.easeOut
            rowView.layer?.add(reveal, forKey: "navigation.childReveal")
        }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        scheduleFolderSizeDemandSync()
    }

    func outlineViewColumnDidResize(_ notification: Notification) {
        scheduleFolderSizeDemandSync()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let colID = tableColumn?.identifier.rawValue,
              let colType = FileSortColumn(rawValue: colID),
              let node = item as? FileNode else {
            return nil
        }

        let fileItem = node.item
        let isCut = FileClipboard.shared.isCut(fileItem.url)
        let alpha: CGFloat = isCut ? 0.45 : (fileItem.isHidden ? 0.65 : 1.0)

        if colType == .name {
            let id = NSUserInterfaceItemIdentifier("NameCell")
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let cloudBadge = NSImageView()
                cloudBadge.identifier = NSUserInterfaceItemIdentifier("CloudSyncBadge")
                cloudBadge.imageScaling = .scaleProportionallyUpOrDown
                cloudBadge.translatesAutoresizingMaskIntoConstraints = false
                cloudBadge.isHidden = true
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                let tagStack = NSStackView()
                tagStack.identifier = NSUserInterfaceItemIdentifier("TagDotStack")
                tagStack.orientation = .horizontal
                tagStack.spacing = -3
                tagStack.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(cloudBadge)
                v.addSubview(tf)
                v.addSubview(tagStack)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 8),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 17),
                    iv.heightAnchor.constraint(equalToConstant: 17),
                    cloudBadge.trailingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 2),
                    cloudBadge.bottomAnchor.constraint(equalTo: iv.bottomAnchor, constant: 1),
                    cloudBadge.widthAnchor.constraint(equalToConstant: 11),
                    cloudBadge.heightAnchor.constraint(equalToConstant: 11),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 8),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    tagStack.leadingAnchor.constraint(greaterThanOrEqualTo: tf.trailingAnchor, constant: 8),
                    tagStack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
                    tagStack.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                tagStack.setContentHuggingPriority(.required, for: .horizontal)
                return v
            }()
            if fileItem.isNavigableFolder, let primaryTagColor = FinderTagStore.primaryColor(for: fileItem.tagNames) {
                cell.imageView?.image = FinderTagStore.tintedFolderIcon(color: primaryTagColor)
            } else {
                cell.imageView?.image = fileItem.icon
            }
            if let badgeView = cell.subviews.first(where: { $0.identifier?.rawValue == "CloudSyncBadge" }) as? NSImageView {
                let status = fileItem.cloudSyncStatus
                if !status.showsBadge {
                    badgeView.isHidden = true
                    badgeView.image = nil
                } else {
                    badgeView.image = status.badgeImage(pointSize: 11, isDark: outlineView.isDarkAppearance)
                    badgeView.toolTip = status.tooltipText
                    badgeView.isHidden = false
                }
            }
            cell.textField?.font = AppSettings.shared.listFont()
            cell.textField?.stringValue = fileItem.name
            if fileItem.cloudSyncStatus.showsBadge, let statusTip = fileItem.cloudSyncStatus.tooltipText {
                cell.textField?.toolTip = "\(fileItem.name) · \(statusTip)"
            } else {
                cell.textField?.toolTip = fileItem.name
            }
            cell.alphaValue = alpha

            if let tagStack = cell.subviews.first(where: { $0.identifier?.rawValue == "TagDotStack" }) as? NSStackView {
                tagStack.arrangedSubviews.forEach {
                    tagStack.removeArrangedSubview($0)
                    $0.removeFromSuperview()
                }
                let isDark = outlineView.isDarkAppearance
                let ringColor = isDark
                    ? NSColor.black.withAlphaComponent(0.45)
                    : NSColor.white.withAlphaComponent(0.85)
                for tagName in fileItem.tagNames.prefix(3) {
                    if let color = FinderTagStore.color(forTagName: tagName) {
                        let dot = NSView()
                        dot.wantsLayer = true
                        dot.layer?.backgroundColor = color.cgColor
                        dot.layer?.cornerRadius = 5.5
                        dot.layer?.borderWidth = 1.0
                        dot.layer?.borderColor = ringColor.cgColor
                        dot.translatesAutoresizingMaskIntoConstraints = false
                        dot.widthAnchor.constraint(equalToConstant: 11).isActive = true
                        dot.heightAnchor.constraint(equalToConstant: 11).isActive = true
                        dot.toolTip = tagName
                        tagStack.addArrangedSubview(dot)
                    }
                }
            }
            return cell
        } else {
            let id = NSUserInterfaceItemIdentifier("TextCell_\(colID)")
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let tf = NSTextField(labelWithString: "")
                tf.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                tf.lineBreakMode = .byTruncatingTail
                tf.alignment = (colType == .size) ? .right : .left
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(tf)
                v.textField = tf
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()

            cell.textField?.textColor = .secondaryLabelColor
            cell.textField?.font = AppSettings.shared.listFont(sizeDelta: -1, monospacedDigits: true)
            // A recycled table cell must never carry a prior row's tooltip.
            cell.toolTip = nil
            cell.textField?.toolTip = nil
            switch colType {
            case .dateModified:
                cell.textField?.stringValue = FileItem.formattedDate(fileItem.modificationDate)
            case .size:
                let shouldCalculateDirectorySize = sizeEligible(fileItem) && canShowFolderSizes
                if shouldCalculateDirectorySize {
                    let sizes = folderSizes
                    if let cached = sizes.cachedMeasurement(for: fileItem.url, modifiedAt: fileItem.modificationDate) {
                        cell.textField?.stringValue = Self.folderSizeText(cached)
                    } else {
                        if let stale = sizes.lastMeasurement(for: fileItem.url), stale.state != .unavailable {
                            cell.textField?.stringValue = Self.folderSizeText(stale, stale: true)
                        } else if let partial = sizes.inFlightProgress(for: fileItem.url) {
                            cell.textField?.stringValue = FileItem.formattedSize(partial) + "…"
                        } else {
                            cell.textField?.stringValue = L("计算中…", "Calculating…")
                        }
                        if hasVisibleFolderSizeDemand(for: node) {
                            sizes.calculateSize(
                                for: fileItem.url,
                                modifiedAt: fileItem.modificationDate,
                                subscriber: folderSizeSubscriber,
                                onProgress: { [weak self, weak node] url, partialBytes in
                                    guard let self, let node, url.standardizedFileURL.path == node.item.url.standardizedFileURL.path,
                                          self.hasVisibleFolderSizeDemand(for: node) else { return }
                                    let row = self.outlineView.row(forItem: node)
                                    let column = self.outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
                                    guard row >= 0, column >= 0 else { return }
                                    if let sizeCell = self.outlineView.view(atColumn: column, row: row, makeIfNecessary: false) as? NSTableCellView {
                                        if let stale = self.folderSizes.lastMeasurement(for: node.item.url), stale.state != .unavailable {
                                            sizeCell.textField?.stringValue = Self.folderSizeText(stale, stale: true)
                                        } else {
                                            sizeCell.textField?.stringValue = FileItem.formattedSize(partialBytes) + "…"
                                        }
                                    }
                                },
                                completion: { [weak self, weak node] url, _ in
                                    guard let self, let node, url.standardizedFileURL.path == node.item.url.standardizedFileURL.path,
                                          self.hasVisibleFolderSizeDemand(for: node) else { return }
                                    let row = self.outlineView.row(forItem: node)
                                    let column = self.outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
                                    guard row >= 0, column >= 0 else { return }
                                    if let sizeCell = self.outlineView.view(atColumn: column, row: row, makeIfNecessary: false) as? NSTableCellView {
                                        if let result = self.folderSizes.cachedMeasurement(for: node.item.url) {
                                            sizeCell.textField?.stringValue = Self.folderSizeText(result)
                                        } else if let stale = self.folderSizes.lastMeasurement(for: node.item.url) {
                                            sizeCell.textField?.stringValue = Self.folderSizeText(stale, stale: true)
                                        }
                                    }
                                    if self.outlineView.selectedRowIndexes.contains(row) {
                                        self.updateStatusBar()
                                        self.onInspectionChanged?(self)
                                    }
                                    if self.sortColumn == .size {
                                        self.scheduleSizeSortReapply()
                                    }
                                }
                            )
                        }
                    }
                } else {
                    cell.textField?.stringValue = FileItem.formattedSize(fileItem.fileSize)
                }
            case .kind:
                let kind = fileItem.kindDescription
                cell.textField?.stringValue = kind
                // Kind names are localized by the OS and can exceed the
                // available column width even at ordinary text scaling.
                cell.toolTip = kind
            case .name:
                break
            }
            cell.alphaValue = alpha
            return cell
        }
    }
}

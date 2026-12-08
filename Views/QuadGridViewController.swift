import AppKit
import Foundation

enum WorkspaceLayout: Int, CaseIterable {
    case two = 2
    case three
    case four

    var title: String {
        switch self {
        case .two: return L("二分区", "Two Panes")
        case .three: return L("三分区", "Three Panes")
        case .four: return L("四分区", "Four Panes")
        }
    }

    func image() -> NSImage? {
        switch self {
        case .two:
            return NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: title)
        case .three:
            let image = NSImage(size: NSSize(width: 17, height: 15), flipped: false) { rect in
                let border = rect.insetBy(dx: 1.2, dy: 1.8)
                let lines = NSBezierPath(roundedRect: border, xRadius: 2, yRadius: 2)
                lines.move(to: NSPoint(x: border.minX, y: border.midY))
                lines.line(to: NSPoint(x: border.maxX, y: border.midY))
                lines.move(to: NSPoint(x: border.midX, y: border.midY))
                lines.line(to: NSPoint(x: border.midX, y: border.maxY))
                lines.lineWidth = 1.3
                NSColor.black.setStroke()
                lines.stroke()
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = title
            return image
        case .four:
            return NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: title)
        }
    }

    var paneTitles: [String] {
        if self == .two { return [L("左分区", "Left Pane"), L("右分区", "Right Pane")] }
        return [L("左上分区", "Top Left"), L("右上分区", "Top Right")]
            + (self == .three ? [L("下分区", "Bottom Pane")] : [L("左下分区", "Bottom Left"), L("右下分区", "Bottom Right")])
    }
}

final class QuadGridViewController: NSViewController {
    private(set) var layout: WorkspaceLayout
    private let initialPanePaths: [String]?
    private let initialActivePaneIndex: Int
    private let syncToGlobalStorage: Bool
    private var isTabActive = true

    private let backdrop = GlassSurfaceView()
    private let verticalSplit = NSSplitView()
    private let topRowSplit = NSSplitView()
    private let bottomRowSplit = NSSplitView()

    private(set) var panes: [FilePaneViewController] = []
    private(set) var activePaneIndex: Int = 0

    var activePane: FilePaneViewController {
        if panes.isEmpty { _ = self.view }
        return panes[activePaneIndex]
    }

    var currentPanePaths: [String] {
        panes.map { $0.currentDirectory.path }
    }

    var visiblePanes: ArraySlice<FilePaneViewController> { panes.prefix(layout.rawValue) }
    var onLayoutChanged: ((WorkspaceLayout) -> Void)?
    var onInspectionChanged: ((FilePaneViewController) -> Void)?
    var onActivePaneChanged: ((FilePaneViewController) -> Void)?
    var onOpenSpaceTab: ((URL) -> Void)?
    var onUninstallApp: ((URL) -> Void)?
    var onStateChanged: (() -> Void)?

    init(
        initialLayout: WorkspaceLayout? = nil,
        initialPanePaths: [String]? = nil,
        initialActivePaneIndex: Int = 0,
        syncToGlobalStorage: Bool = false
    ) {
        self.layout = initialLayout ?? WorkspaceLayout(rawValue: AppStorage.workspaceLayoutRaw) ?? .four
        self.initialPanePaths = initialPanePaths
        self.initialActivePaneIndex = initialActivePaneIndex
        self.syncToGlobalStorage = syncToGlobalStorage
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        self.view = backdrop
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupPanes()
        setupSplits()
        updateVisiblePanes()
        let clampedActive = min(max(0, initialActivePaneIndex), layout.rawValue - 1)
        setActivePane(index: clampedActive, focus: true)
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange() {
        backdrop.applyCurrentSettings()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        DispatchQueue.main.async { [weak self] in
            self?.resetEqualSplits()
        }
    }

    private func defaultInitialURLs() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaults = [
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Desktop"),
            home,
            home.appendingPathComponent("Downloads")
        ]

        let candidatePaths = initialPanePaths ?? (syncToGlobalStorage ? AppStorage.savedPanePaths : nil)
        if let saved = candidatePaths, saved.count == 4 {
            return saved.enumerated().map { idx, path in
                let url = URL(fileURLWithPath: path)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    return url
                }
                return defaults[idx]
            }
        }
        return defaults
    }

    private func savePanePaths() {
        if syncToGlobalStorage {
            AppStorage.savedPanePaths = panes.map { $0.currentDirectory.path }
        }
        onStateChanged?()
    }

    private func setupPanes() {
        let urls = defaultInitialURLs()
        for idx in 0..<4 {
            let pane = FilePaneViewController(paneIndex: idx, initialURL: urls[idx])
            pane.setUpdatesPaused(idx >= layout.rawValue)
            pane.onActivate = { [weak self] activated in
                self?.setActivePane(index: activated.paneIndex, focus: false)
            }
            pane.onInspectionChanged = { [weak self] changedPane in
                guard let self, changedPane.paneIndex == self.activePaneIndex else { return }
                self.onInspectionChanged?(changedPane)
            }
            pane.onOpenSpaceTab = { [weak self] url in
                self?.onOpenSpaceTab?(url)
            }
            pane.onUninstallApp = { [weak self] url in
                self?.onUninstallApp?(url)
            }
            pane.onDirectoryChanged = { [weak self] changedPane, _ in
                self?.savePanePaths()
                if changedPane.paneIndex == self?.activePaneIndex {
                    self?.onActivePaneChanged?(changedPane)
                }
            }
            pane.onCycleNextPane = { [weak self] current in
                guard let self = self else { return }
                let next = (current.paneIndex + 1) % self.layout.rawValue
                self.setActivePane(index: next, focus: true)
            }
            addChild(pane)
            panes.append(pane)
        }
    }

    private func setupSplits() {
        topRowSplit.isVertical = true
        topRowSplit.dividerStyle = .thin
        topRowSplit.addArrangedSubview(panes[0].view)
        topRowSplit.addArrangedSubview(panes[1].view)

        bottomRowSplit.isVertical = true
        bottomRowSplit.dividerStyle = .thin
        bottomRowSplit.addArrangedSubview(panes[2].view)
        bottomRowSplit.addArrangedSubview(panes[3].view)

        verticalSplit.isVertical = false
        verticalSplit.dividerStyle = .thin
        verticalSplit.addArrangedSubview(topRowSplit)
        verticalSplit.addArrangedSubview(bottomRowSplit)
        verticalSplit.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(verticalSplit)
        NSLayoutConstraint.activate([
            verticalSplit.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            verticalSplit.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            verticalSplit.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            verticalSplit.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    func setFullScreenBackdrop(_ fullScreen: Bool) {
        backdrop.setFullScreen(fullScreen)
    }

    func setBackdropHidden(_ hidden: Bool) {
        backdrop.setEffectHidden(hidden)
    }

    func setLayout(_ layout: WorkspaceLayout) {
        guard self.layout != layout else { return }
        self.layout = layout
        if syncToGlobalStorage {
            AppStorage.workspaceLayoutRaw = layout.rawValue
        }
        updateVisiblePanes()
        setActivePane(index: min(activePaneIndex, layout.rawValue - 1), focus: true)
        resetEqualSplits()
        onLayoutChanged?(layout)
        onStateChanged?()
    }

    func setTabActive(_ active: Bool) {
        guard isTabActive != active else { return }
        isTabActive = active
        updateVisiblePanes()
    }

    private func updateVisiblePanes() {
        panes[3].view.isHidden = layout != .four
        bottomRowSplit.isHidden = layout == .two
        for pane in panes {
            pane.setUpdatesPaused(!isTabActive || pane.paneIndex >= layout.rawValue)
        }
        bottomRowSplit.adjustSubviews()
        verticalSplit.adjustSubviews()
    }

    func setActivePane(index: Int, focus: Bool) {
        guard index >= 0 && index < layout.rawValue else { return }
        let changed = (activePaneIndex != index)
        activePaneIndex = index
        for (i, pane) in panes.enumerated() {
            pane.isActivePane = (i == index)
        }
        if focus {
            panes[index].focusTable()
        }
        onActivePaneChanged?(panes[index])
        if changed {
            onStateChanged?()
        }
    }

    func resetEqualSplits() {
        let totalHeight = verticalSplit.bounds.height
        let totalWidth = verticalSplit.bounds.width
        guard totalHeight > 100, totalWidth > 100 else { return }

        if layout != .two { verticalSplit.setPosition(totalHeight / 2, ofDividerAt: 0) }
        topRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0)
        if layout == .four { bottomRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0) }
    }

    func refreshAllPanes() {
        panes.forEach { $0.refreshDirectory() }
    }

    func setAllPanesShowHiddenFiles(_ show: Bool) {
        panes.forEach { $0.setShowHiddenFiles(show) }
    }
}

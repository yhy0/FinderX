import AppKit
import Foundation

enum WorkspaceLayout: Int, CaseIterable {
    case one = 1
    case two = 2
    case three
    case four

    var title: String {
        switch self {
        case .one: return L("一分区", "One Pane")
        case .two: return L("二分区", "Two Panes")
        case .three: return L("三分区", "Three Panes")
        case .four: return L("四分区", "Four Panes")
        }
    }

    func image() -> NSImage? {
        switch self {
        case .one:
            return NSImage(systemSymbolName: "rectangle", accessibilityDescription: title)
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
        if self == .one { return [L("主分区", "Main Pane")] }
        if self == .two { return [L("左分区", "Left Pane"), L("右分区", "Right Pane")] }
        return [L("左上分区", "Top Left"), L("右上分区", "Top Right")]
            + (self == .three ? [L("下分区", "Bottom Pane")] : [L("左下分区", "Bottom Left"), L("右下分区", "Bottom Right")])
    }
}

/// 多分区工作区容器：按当前布局数量懒实例化 `FilePaneViewController`（二分区仅创建 2 个面板而非固定 4 个，立省一半面板视图树内存）。
final class QuadGridViewController: NSViewController {
    private(set) var layout: WorkspaceLayout
    private var savedPaneURLs: [URL] = []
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
        let safeIdx = min(max(0, activePaneIndex), max(0, panes.count - 1))
        return panes[safeIdx]
    }

    var currentPanePaths: [String] {
        var result: [String] = []
        for idx in 0..<4 {
            if idx < panes.count {
                result.append(panes[idx].currentDirectory.path)
            } else if idx < savedPaneURLs.count {
                result.append(savedPaneURLs[idx].path)
            }
        }
        return result
    }

    var visiblePanes: ArraySlice<FilePaneViewController> {
        panes.prefix(min(layout.rawValue, panes.count))
    }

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
        savedPaneURLs = defaultInitialURLs()
        setupSplitsContainer()
        ensurePanesLoaded(upTo: layout.rawValue)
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
        if let saved = candidatePaths, !saved.isEmpty {
            return (0..<4).map { idx in
                if idx < saved.count {
                    let url = URL(fileURLWithPath: saved[idx])
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        return url
                    }
                }
                return defaults[idx]
            }
        }
        return defaults
    }

    private func savePanePaths() {
        for (idx, pane) in panes.enumerated() where idx < savedPaneURLs.count {
            savedPaneURLs[idx] = pane.currentDirectory
        }
        if syncToGlobalStorage {
            AppStorage.savedPanePaths = currentPanePaths
        }
        onStateChanged?()
    }

    private func setupSplitsContainer() {
        topRowSplit.isVertical = true
        topRowSplit.dividerStyle = .thin

        bottomRowSplit.isVertical = true
        bottomRowSplit.dividerStyle = .thin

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

    /// 仅按需实例化当前布局所需的面板数量（1 / 2 / 3 / 4），避免创建从未显示的隐藏面板。
    private func ensurePanesLoaded(upTo requiredCount: Int) {
        let target = min(4, max(1, requiredCount))
        while panes.count < target {
            let idx = panes.count
            let initialURL = idx < savedPaneURLs.count
                ? savedPaneURLs[idx]
                : FileManager.default.homeDirectoryForCurrentUser
            let pane = FilePaneViewController(paneIndex: idx, initialURL: initialURL)
            pane.setUpdatesPaused(!isTabActive || idx >= layout.rawValue)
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
            if idx < 2 {
                topRowSplit.addArrangedSubview(pane.view)
            } else {
                bottomRowSplit.addArrangedSubview(pane.view)
            }
        }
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
        if isViewLoaded {
            ensurePanesLoaded(upTo: layout.rawValue)
            updateVisiblePanes()
            setActivePane(index: min(activePaneIndex, layout.rawValue - 1), focus: true)
            resetEqualSplits()
        }
        onLayoutChanged?(layout)
        onStateChanged?()
    }

    func setTabActive(_ active: Bool) {
        guard isTabActive != active else { return }
        isTabActive = active
        if isViewLoaded {
            updateVisiblePanes()
        }
    }

    private func updateVisiblePanes() {
        if panes.count > 1 {
            panes[1].view.isHidden = layout == .one
        }
        if panes.count > 3 {
            panes[3].view.isHidden = layout != .four
        }
        bottomRowSplit.isHidden = layout.rawValue <= 2
        for pane in panes {
            pane.setUpdatesPaused(!isTabActive || pane.paneIndex >= layout.rawValue)
        }
        topRowSplit.adjustSubviews()
        bottomRowSplit.adjustSubviews()
        verticalSplit.adjustSubviews()
    }

    func setActivePane(index: Int, focus: Bool) {
        guard index >= 0 && index < min(layout.rawValue, panes.count) else { return }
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

        if layout.rawValue >= 3 { verticalSplit.setPosition(totalHeight / 2, ofDividerAt: 0) }
        if layout.rawValue >= 2 && panes.count > 1 { topRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0) }
        if layout == .four && panes.count > 3 { bottomRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0) }
    }

    func refreshAllPanes() {
        visiblePanes.forEach { $0.refreshDirectory() }
    }

    func setAllPanesShowHiddenFiles(_ show: Bool) {
        panes.forEach { $0.setShowHiddenFiles(show) }
    }
}

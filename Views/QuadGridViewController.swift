import AppKit
import Foundation

final class QuadGridViewController: NSViewController {
    private static let savedPathsKey = "FinderX.SavedPanePaths"

    private let toolbarGlassBackground = GlassSurfaceView(cornerRadius: 0, isSidebar: false)
    private let verticalSplit = NSSplitView()
    private let topRowSplit = NSSplitView()
    private let bottomRowSplit = NSSplitView()

    private(set) var panes: [FilePaneViewController] = []
    private(set) var activePaneIndex: Int = 0

    var activePane: FilePaneViewController {
        panes[activePaneIndex]
    }

    var onActivePaneChanged: ((FilePaneViewController) -> Void)?

    override func loadView() {
        self.view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupPanes()
        setupSplits()
        setActivePane(index: 0, focus: true)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: .appSettingsDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange() {
        toolbarGlassBackground.applyCurrentSettings()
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

        if let saved = UserDefaults.standard.stringArray(forKey: Self.savedPathsKey), saved.count == 4 {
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
        let paths = panes.map { $0.currentDirectory.path }
        UserDefaults.standard.set(paths, forKey: Self.savedPathsKey)
    }

    private func setupPanes() {
        let urls = defaultInitialURLs()
        for idx in 0..<4 {
            let pane = FilePaneViewController(paneIndex: idx, initialURL: urls[idx])
            pane.onActivate = { [weak self] activated in
                self?.setActivePane(index: activated.paneIndex, focus: false)
            }
            pane.onDirectoryChanged = { [weak self] changedPane, _ in
                self?.savePanePaths()
                if changedPane.paneIndex == self?.activePaneIndex {
                    self?.onActivePaneChanged?(changedPane)
                }
            }
            pane.onCycleNextPane = { [weak self] current in
                guard let self = self else { return }
                let next = (current.paneIndex + 1) % self.panes.count
                self.setActivePane(index: next, focus: true)
            }
            addChild(pane)
            panes.append(pane)
        }
    }

    private func setupSplits() {
        // Unified glass background behind the top toolbar strip (matches sidebar & all 4 panes)
        toolbarGlassBackground.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toolbarGlassBackground)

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
            toolbarGlassBackground.topAnchor.constraint(equalTo: view.topAnchor),
            toolbarGlassBackground.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            toolbarGlassBackground.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbarGlassBackground.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            verticalSplit.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            verticalSplit.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            verticalSplit.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            verticalSplit.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2)
        ])
    }

    func setActivePane(index: Int, focus: Bool) {
        guard index >= 0 && index < panes.count else { return }
        activePaneIndex = index
        for (i, pane) in panes.enumerated() {
            pane.isActivePane = (i == index)
        }
        if focus {
            panes[index].focusTable()
        }
        onActivePaneChanged?(panes[index])
    }

    func resetEqualSplits() {
        let totalHeight = verticalSplit.bounds.height
        let totalWidth = verticalSplit.bounds.width
        guard totalHeight > 100, totalWidth > 100 else { return }

        verticalSplit.setPosition(totalHeight / 2, ofDividerAt: 0)
        topRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0)
        bottomRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0)
    }

    func refreshAllPanes() {
        panes.forEach { $0.refreshDirectory() }
    }

    func setAllPanesShowHiddenFiles(_ show: Bool) {
        panes.forEach { $0.setShowHiddenFiles(show) }
    }
}

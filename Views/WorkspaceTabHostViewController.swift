import AppKit
import Foundation

private final class TabHostRootView: NSView {
    var onAppearanceChanged: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

@MainActor
final class WorkspaceTabHostViewController: NSViewController {
    let quadGridVC: QuadGridViewController
    private(set) var spaceTabVC: SpaceCleanupTabViewController?
    private(set) var isSpaceTabActive = false

    var onTabChanged: (() -> Void)?
    var onSpaceSelectionChanged: (() -> Void)?
    var onSpaceDirectoryChanged: ((URL) -> Void)?
    var onOpenInWorkspace: ((URL, [URL]) -> Void)?

    private let backdrop = GlassSurfaceView()
    private let tabBar = NSView()
    private let tabBarSeparator = NSBox()
    private var tabBarHeightConstraint: NSLayoutConstraint?
    private var tabBarSeparatorHeightConstraint: NSLayoutConstraint?

    private let workspaceTabButton = NSButton()
    private let spaceTabPill = NSView()
    private let spaceTabButton = NSButton()
    private let spaceCloseButton = NSButton()

    private let contentContainer = NSView()

    init(quadGridVC: QuadGridViewController) {
        self.quadGridVC = quadGridVC
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = TabHostRootView()
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in
            self?.updateTabPresentation()
        }
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        quadGridVC.setBackdropHidden(true)
        setupUI()
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setFullScreenBackdrop(_ fullScreen: Bool) {
        backdrop.setFullScreen(fullScreen)
        quadGridVC.setFullScreenBackdrop(fullScreen)
    }

    func showSpaceTab(for url: URL) {
        let target = url.standardizedFileURL
        if let existing = spaceTabVC {
            existing.openDirectory(target)
        } else {
            let vc = SpaceCleanupTabViewController(initialURL: target)
            vc.onDirectoryChanged = { [weak self] dir in
                self?.updateSpaceTabTitle(for: dir)
                self?.onSpaceDirectoryChanged?(dir)
            }
            vc.onSelectionChanged = { [weak self] in
                self?.onSpaceSelectionChanged?()
            }
            vc.onOpenInWorkspace = { [weak self] dir, selection in
                self?.switchToWorkspace()
                self?.onOpenInWorkspace?(dir, selection)
            }
            addChild(vc)
            vc.view.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(vc.view)
            NSLayoutConstraint.activate([
                vc.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                vc.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
                vc.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                vc.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
            ])
            spaceTabVC = vc
        }
        updateSpaceTabTitle(for: target)
        isSpaceTabActive = true
        updateTabPresentation()
        onTabChanged?()
    }

    func switchToWorkspace() {
        guard isSpaceTabActive else { return }
        isSpaceTabActive = false
        updateTabPresentation()
        onTabChanged?()
    }

    func closeSpaceTab() {
        if let vc = spaceTabVC {
            vc.spaceAnalysis.stop()
            vc.view.removeFromSuperview()
            vc.removeFromParent()
            spaceTabVC = nil
        }
        isSpaceTabActive = false
        updateTabPresentation()
        onTabChanged?()
    }

    // MARK: - UI Setup

    private func setupUI() {
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        tabBarSeparator.boxType = .separator
        tabBarSeparator.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(backdrop)
        view.addSubview(tabBar)
        view.addSubview(tabBarSeparator)
        view.addSubview(contentContainer)

        // Attach QuadGridViewController inside contentContainer
        addChild(quadGridVC)
        quadGridVC.view.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(quadGridVC.view)

        // Configure Tab Buttons (Spacedrive-inspired pill tabs)
        workspaceTabButton.title = L("工作区", "Workspace")
        workspaceTabButton.image = NSImage(systemSymbolName: "rectangle.split.2x2", accessibilityDescription: nil)
        workspaceTabButton.imagePosition = .imageLeading
        workspaceTabButton.bezelStyle = .inline
        workspaceTabButton.isBordered = false
        workspaceTabButton.font = .systemFont(ofSize: 12, weight: .medium)
        workspaceTabButton.target = self
        workspaceTabButton.action = #selector(selectWorkspaceTab)
        workspaceTabButton.wantsLayer = true
        workspaceTabButton.layer?.cornerRadius = 6
        workspaceTabButton.translatesAutoresizingMaskIntoConstraints = false

        spaceTabPill.wantsLayer = true
        spaceTabPill.layer?.cornerRadius = 6
        spaceTabPill.translatesAutoresizingMaskIntoConstraints = false

        spaceTabButton.title = L("空间与清理", "Space & Cleanup")
        spaceTabButton.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: nil)
        spaceTabButton.imagePosition = .imageLeading
        spaceTabButton.bezelStyle = .inline
        spaceTabButton.isBordered = false
        spaceTabButton.font = .systemFont(ofSize: 12, weight: .medium)
        spaceTabButton.target = self
        spaceTabButton.action = #selector(selectSpaceTab)
        spaceTabButton.translatesAutoresizingMaskIntoConstraints = false

        spaceCloseButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("关闭标签页", "Close Tab"))
        spaceCloseButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        spaceCloseButton.bezelStyle = .inline
        spaceCloseButton.isBordered = false
        spaceCloseButton.contentTintColor = .secondaryLabelColor
        spaceCloseButton.toolTip = L("关闭空间与清理标签页", "Close Space & Cleanup Tab")
        spaceCloseButton.target = self
        spaceCloseButton.action = #selector(closeSpaceTabAction)
        spaceCloseButton.translatesAutoresizingMaskIntoConstraints = false

        spaceTabPill.addSubview(spaceTabButton)
        spaceTabPill.addSubview(spaceCloseButton)
        tabBar.addSubview(workspaceTabButton)
        tabBar.addSubview(spaceTabPill)

        let heightConstraint = tabBar.heightAnchor.constraint(equalToConstant: 0)
        tabBarHeightConstraint = heightConstraint
        let sepHeightConstraint = tabBarSeparator.heightAnchor.constraint(equalToConstant: 0)
        tabBarSeparatorHeightConstraint = sepHeightConstraint

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tabBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            heightConstraint,

            tabBarSeparator.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            tabBarSeparator.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tabBarSeparator.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            sepHeightConstraint,

            contentContainer.topAnchor.constraint(equalTo: tabBarSeparator.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            quadGridVC.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            quadGridVC.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            quadGridVC.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            quadGridVC.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),

            workspaceTabButton.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor, constant: 12),
            workspaceTabButton.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),
            workspaceTabButton.heightAnchor.constraint(equalToConstant: 24),
            workspaceTabButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 82),

            spaceTabPill.leadingAnchor.constraint(equalTo: workspaceTabButton.trailingAnchor, constant: 8),
            spaceTabPill.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),
            spaceTabPill.heightAnchor.constraint(equalToConstant: 24),

            spaceTabButton.leadingAnchor.constraint(equalTo: spaceTabPill.leadingAnchor, constant: 8),
            spaceTabButton.centerYAnchor.constraint(equalTo: spaceTabPill.centerYAnchor),

            spaceCloseButton.leadingAnchor.constraint(equalTo: spaceTabButton.trailingAnchor, constant: 4),
            spaceCloseButton.trailingAnchor.constraint(equalTo: spaceTabPill.trailingAnchor, constant: -6),
            spaceCloseButton.centerYAnchor.constraint(equalTo: spaceTabPill.centerYAnchor),
            spaceCloseButton.widthAnchor.constraint(equalToConstant: 16),
            spaceCloseButton.heightAnchor.constraint(equalToConstant: 16)
        ])

        updateTabPresentation()
    }

    private func updateSpaceTabTitle(for url: URL) {
        let name = url.path == "/" ? "Macintosh HD" : url.lastPathComponent
        spaceTabButton.title = L("空间与清理 · \(name)", "Space & Cleanup · \(name)")
    }

    private func updateTabPresentation() {
        let hasSpaceTab = (spaceTabVC != nil)
        tabBar.isHidden = !hasSpaceTab
        tabBarSeparator.isHidden = !hasSpaceTab
        tabBarHeightConstraint?.constant = hasSpaceTab ? 34 : 0
        tabBarSeparatorHeightConstraint?.constant = hasSpaceTab ? 1 : 0

        quadGridVC.view.isHidden = isSpaceTabActive
        spaceTabVC?.view.isHidden = !isSpaceTabActive

        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let activeBg = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.28 : 0.18).cgColor
        let inactiveBg = NSColor.labelColor.withAlphaComponent(isDark ? 0.06 : 0.04).cgColor

        workspaceTabButton.layer?.backgroundColor = isSpaceTabActive ? inactiveBg : activeBg
        workspaceTabButton.contentTintColor = isSpaceTabActive ? .secondaryLabelColor : .controlAccentColor

        spaceTabPill.layer?.backgroundColor = isSpaceTabActive ? activeBg : inactiveBg
        spaceTabButton.contentTintColor = isSpaceTabActive ? .controlAccentColor : .secondaryLabelColor
    }

    @objc private func selectWorkspaceTab() {
        switchToWorkspace()
    }

    @objc private func selectSpaceTab() {
        guard spaceTabVC != nil else { return }
        isSpaceTabActive = true
        updateTabPresentation()
        onTabChanged?()
    }

    @objc private func closeSpaceTabAction() {
        closeSpaceTab()
    }

    @objc private func settingsDidChange() {
        backdrop.applyCurrentSettings()
        workspaceTabButton.title = L("工作区", "Workspace")
        if let dir = spaceTabVC?.currentDirectory {
            updateSpaceTabTitle(for: dir)
        }
        updateTabPresentation()
    }
}

import AppKit
import Foundation
import QuartzCore

private final class TabHostRootView: NSView {
    var onAppearanceChanged: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

/// Interactive pill tab item with hover feedback and optional close button.
@MainActor
private final class WorkspaceTabPillView: NSView {
    let titleButton = NSButton()
    let closeButton = NSButton()
    private let hasCloseButton: Bool
    private var isActive = false
    private var isHovered = false {
        didSet { if oldValue != isHovered { updateColors(animated: true) } }
    }
    private var trackingRef: NSTrackingArea?

    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?

    init(title: String, symbol: String, closable: Bool) {
        self.hasCloseButton = closable
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 0.75
        translatesAutoresizingMaskIntoConstraints = false

        titleButton.title = title
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        titleButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        titleButton.imagePosition = .imageLeading
        titleButton.imageHugsTitle = true
        titleButton.bezelStyle = .inline
        titleButton.isBordered = false
        titleButton.font = .systemFont(ofSize: 12, weight: .medium)
        titleButton.lineBreakMode = .byTruncatingTail
        titleButton.target = self
        titleButton.action = #selector(selectClicked)
        titleButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleButton)

        if closable {
            closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("关闭标签页", "Close Tab"))
            closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
            closeButton.bezelStyle = .inline
            closeButton.isBordered = false
            closeButton.contentTintColor = .secondaryLabelColor
            closeButton.toolTip = L("关闭标签页", "Close Tab")
            closeButton.target = self
            closeButton.action = #selector(closeClicked)
            closeButton.translatesAutoresizingMaskIntoConstraints = false
            addSubview(closeButton)

            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: 26),
                titleButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
                titleButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                closeButton.leadingAnchor.constraint(equalTo: titleButton.trailingAnchor, constant: 5),
                closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                closeButton.widthAnchor.constraint(equalToConstant: 16),
                closeButton.heightAnchor.constraint(equalToConstant: 16)
            ])
        } else {
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: 26),
                titleButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                titleButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                titleButton.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        updateColors(animated: false)
    }

    required init?(coder: NSCoder) { nil }

    func setTitle(_ title: String) {
        titleButton.title = title
    }

    func setActive(_ active: Bool, animated: Bool) {
        isActive = active
        updateColors(animated: animated)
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
        updateColors(animated: false)
    }

    private func updateColors(animated: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let bg: CGColor
            let border: CGColor
            let fg: NSColor

            if isActive {
                // Active background is rendered by the sliding indicator pill behind this view
                bg = NSColor.clear.cgColor
                border = NSColor.clear.cgColor
                fg = isDark ? .white : .controlAccentColor
            } else if isHovered {
                bg = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.065).cgColor
                border = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
                fg = .labelColor
            } else {
                bg = NSColor.clear.cgColor
                border = NSColor.clear.cgColor
                fg = .secondaryLabelColor
            }

            CATransaction.begin()
            CATransaction.setAnimationDuration(animated ? 0.16 : 0.0)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer?.backgroundColor = bg
            layer?.borderColor = border
            CATransaction.commit()

            titleButton.contentTintColor = fg
            let weight: NSFont.Weight = isActive ? .semibold : .medium
            titleButton.attributedTitle = NSAttributedString(string: titleButton.title, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: weight),
                .foregroundColor: fg
            ])
            if hasCloseButton {
                closeButton.alphaValue = (isActive || isHovered) ? 0.90 : 0.45
                closeButton.contentTintColor = isActive ? fg : .secondaryLabelColor
            }
        }
    }

    @objc private func selectClicked() { onSelect?() }
    @objc private func closeClicked() { onClose?() }
}

@MainActor
final class WorkspaceTabHostViewController: NSViewController {
    enum ActiveTab: Equatable {
        case workspace
        case space
        case folder(UUID)
    }

    private struct FolderTabEntry {
        let id: UUID
        let pane: FilePaneViewController
        let pill: WorkspaceTabPillView
    }

    let quadGridVC: QuadGridViewController
    private(set) var spaceTabVC: SpaceCleanupTabViewController?
    private var folderTabs: [FolderTabEntry] = []
    private(set) var activeTab: ActiveTab = .workspace

    var isSpaceTabActive: Bool { activeTab == .space }

    var activeFolderTabPane: FilePaneViewController? {
        guard case .folder(let id) = activeTab else { return nil }
        return folderTabs.first(where: { $0.id == id })?.pane
    }

    /// Returns the currently visible FilePaneViewController (either the active single-pane folder tab or the active quad pane).
    var activeFilePane: FilePaneViewController {
        activeFolderTabPane ?? quadGridVC.activePane
    }

    var onTabChanged: (() -> Void)?
    var onSpaceSelectionChanged: (() -> Void)?
    var onSpaceDirectoryChanged: ((URL) -> Void)?
    var onFolderPaneChanged: ((FilePaneViewController) -> Void)?
    var onOpenInWorkspace: ((URL, [URL]) -> Void)?

    private let backdrop = GlassSurfaceView()
    private let tabBar = NSView()
    private let tabStripScroll = NSScrollView()
    private let tabStripContent = NSView()
    private let activeIndicator = NSView()
    private let tabStack = NSStackView()
    private let tabBarSeparator = NSBox()
    private var tabBarHeightConstraint: NSLayoutConstraint?
    private var tabBarSeparatorHeightConstraint: NSLayoutConstraint?

    private let workspacePill = WorkspaceTabPillView(title: L("工作区", "Workspace"), symbol: "rectangle.split.2x2", closable: false)
    private var spacePill: WorkspaceTabPillView?

    private let contentContainer = NSView()
    private var nextFolderPaneIndex = 100

    init(quadGridVC: QuadGridViewController) {
        self.quadGridVC = quadGridVC
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = TabHostRootView()
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in
            self?.updateIndicatorAppearance()
            self?.updateTabPresentation(animated: false)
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

    override func viewDidLayout() {
        super.viewDidLayout()
        positionActiveIndicator(animated: false)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setFullScreenBackdrop(_ fullScreen: Bool) {
        backdrop.setFullScreen(fullScreen)
        quadGridVC.setFullScreenBackdrop(fullScreen)
    }

    // MARK: - Tab Management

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
                self?.openFolderTab(for: dir, selecting: selection)
            }
            addChild(vc)
            vc.view.translatesAutoresizingMaskIntoConstraints = false
            vc.view.wantsLayer = true
            contentContainer.addSubview(vc.view)
            NSLayoutConstraint.activate([
                vc.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                vc.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
                vc.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                vc.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
            ])
            spaceTabVC = vc

            let pill = WorkspaceTabPillView(title: L("空间与清理", "Space & Cleanup"), symbol: "chart.bar.xaxis", closable: true)
            pill.onSelect = { [weak self] in self?.switchTo(.space) }
            pill.onClose = { [weak self] in self?.closeSpaceTab() }
            spacePill = pill
            tabStack.insertArrangedSubview(pill, at: min(1, tabStack.arrangedSubviews.count))
        }
        updateSpaceTabTitle(for: target)
        switchTo(.space)
    }

    /// Opens the Space & Cleanup tab directly into the App Uninstaller mode and focuses the target .app.
    func showAppUninstaller(for appURL: URL) {
        let root = spaceTabVC?.currentDirectory ?? URL(fileURLWithPath: "/Applications")
        showSpaceTab(for: root)
        spaceTabVC?.openAppUninstaller(selecting: appURL)
    }

    /// Opens a standalone single-pane folder tab (or switches to an existing one for the same folder)
    /// without disrupting the user's 4-pane Workspace layout.
    func openFolderTab(for directory: URL, selecting selection: [URL] = []) {
        let target = directory.standardizedFileURL
        if let existing = folderTabs.first(where: { $0.pane.currentDirectory == target }) {
            if !selection.isEmpty {
                existing.pane.navigate(to: target, selecting: selection)
            }
            switchTo(.folder(existing.id))
            existing.pane.focusTable()
            return
        }

        let id = UUID()
        let paneIndex = nextFolderPaneIndex
        nextFolderPaneIndex += 1
        let pane = FilePaneViewController(paneIndex: paneIndex, initialURL: target, initialSelection: selection)
        pane.showsFocusBorder = false
        pane.isActivePane = true
        pane.onOpenSpaceTab = { [weak self] url in
            self?.showSpaceTab(for: url)
        }
        pane.onUninstallApp = { [weak self] url in
            self?.showAppUninstaller(for: url)
        }
        pane.onDirectoryChanged = { [weak self] changedPane, url in
            guard let self else { return }
            if let entry = self.folderTabs.first(where: { $0.id == id }) {
                let name = url.path == "/" ? "Macintosh HD" : url.lastPathComponent
                entry.pill.setTitle(name)
                self.view.layoutSubtreeIfNeeded()
                self.positionActiveIndicator(animated: true)
            }
            if self.activeTab == .folder(id) {
                self.onFolderPaneChanged?(changedPane)
            }
        }
        pane.onInspectionChanged = { [weak self] changedPane in
            guard let self, self.activeTab == .folder(id) else { return }
            self.onFolderPaneChanged?(changedPane)
        }

        addChild(pane)
        pane.view.translatesAutoresizingMaskIntoConstraints = false
        pane.view.wantsLayer = true
        contentContainer.addSubview(pane.view)
        NSLayoutConstraint.activate([
            pane.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            pane.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            pane.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            pane.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ])

        let tabName = target.path == "/" ? "Macintosh HD" : target.lastPathComponent
        let pill = WorkspaceTabPillView(title: tabName, symbol: "folder.fill", closable: true)
        pill.onSelect = { [weak self] in self?.switchTo(.folder(id)) }
        pill.onClose = { [weak self] in self?.closeFolderTab(id) }
        tabStack.addArrangedSubview(pill)

        folderTabs.append(FolderTabEntry(id: id, pane: pane, pill: pill))
        switchTo(.folder(id))
        pane.focusTable()
    }

    func switchToWorkspace() {
        switchTo(.workspace)
    }

    func closeSpaceTab() {
        if let vc = spaceTabVC {
            vc.stopAllScans()
            vc.view.removeFromSuperview()
            vc.removeFromParent()
            spaceTabVC = nil
        }
        if let pill = spacePill {
            tabStack.removeArrangedSubview(pill)
            pill.removeFromSuperview()
            spacePill = nil
        }
        if activeTab == .space {
            if let lastFolder = folderTabs.last {
                activeTab = .folder(lastFolder.id)
            } else {
                activeTab = .workspace
            }
        }
        updateTabPresentation(animated: true)
        onTabChanged?()
    }

    func closeFolderTab(_ id: UUID) {
        guard let idx = folderTabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = folderTabs.remove(at: idx)
        removed.pane.setUpdatesPaused(true)
        removed.pane.view.removeFromSuperview()
        removed.pane.removeFromParent()
        tabStack.removeArrangedSubview(removed.pill)
        removed.pill.removeFromSuperview()

        if activeTab == .folder(id) {
            if !folderTabs.isEmpty {
                let nextIdx = min(idx, folderTabs.count - 1)
                activeTab = .folder(folderTabs[nextIdx].id)
            } else if spaceTabVC != nil {
                activeTab = .space
            } else {
                activeTab = .workspace
            }
        }
        updateTabPresentation(animated: true)
        onTabChanged?()
    }

    func closeAllExtraTabs() {
        for entry in folderTabs {
            entry.pane.setUpdatesPaused(true)
            entry.pane.view.removeFromSuperview()
            entry.pane.removeFromParent()
            tabStack.removeArrangedSubview(entry.pill)
            entry.pill.removeFromSuperview()
        }
        folderTabs.removeAll()
        closeSpaceTab()
    }

    private func switchTo(_ newTab: ActiveTab) {
        let previous = activeTab
        activeTab = newTab
        let shouldAnimateContent = (previous != newTab)
        updateTabPresentation(animated: true, animateContentTransition: shouldAnimateContent)
        onTabChanged?()
    }

    // MARK: - UI Setup

    private func setupUI() {
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        tabBar.wantsLayer = true
        tabBarSeparator.boxType = .separator
        tabBarSeparator.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true

        view.addSubview(backdrop)
        view.addSubview(tabBar)
        view.addSubview(tabBarSeparator)
        view.addSubview(contentContainer)

        // Attach QuadGridViewController inside contentContainer
        addChild(quadGridVC)
        quadGridVC.view.translatesAutoresizingMaskIntoConstraints = false
        quadGridVC.view.wantsLayer = true
        contentContainer.addSubview(quadGridVC.view)

        // Active sliding pill indicator inside tabStripContent
        activeIndicator.wantsLayer = true
        activeIndicator.layer?.cornerRadius = 7
        activeIndicator.layer?.borderWidth = 1
        activeIndicator.frame = .zero

        tabStack.orientation = .horizontal
        tabStack.alignment = .centerY
        tabStack.spacing = 6
        tabStack.translatesAutoresizingMaskIntoConstraints = false

        workspacePill.onSelect = { [weak self] in self?.switchToWorkspace() }
        tabStack.addArrangedSubview(workspacePill)

        tabStripContent.translatesAutoresizingMaskIntoConstraints = false
        tabStripContent.addSubview(activeIndicator)
        tabStripContent.addSubview(tabStack)

        tabStripScroll.documentView = tabStripContent
        tabStripScroll.drawsBackground = false
        tabStripScroll.hasHorizontalScroller = false
        tabStripScroll.hasVerticalScroller = false
        tabStripScroll.borderType = .noBorder
        tabStripScroll.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(tabStripScroll)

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

            tabStripScroll.topAnchor.constraint(equalTo: tabBar.topAnchor),
            tabStripScroll.bottomAnchor.constraint(equalTo: tabBar.bottomAnchor),
            tabStripScroll.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor),
            tabStripScroll.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor),

            tabStripContent.topAnchor.constraint(equalTo: tabStripScroll.contentView.topAnchor),
            tabStripContent.bottomAnchor.constraint(equalTo: tabStripScroll.contentView.bottomAnchor),
            tabStripContent.leadingAnchor.constraint(equalTo: tabStripScroll.contentView.leadingAnchor),
            tabStripContent.heightAnchor.constraint(equalTo: tabBar.heightAnchor),

            tabStack.leadingAnchor.constraint(equalTo: tabStripContent.leadingAnchor, constant: 12),
            tabStack.trailingAnchor.constraint(equalTo: tabStripContent.trailingAnchor, constant: -12),
            tabStack.centerYAnchor.constraint(equalTo: tabStripContent.centerYAnchor),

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
            quadGridVC.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ])

        updateIndicatorAppearance()
        updateTabPresentation(animated: false)
    }

    private func updateSpaceTabTitle(for url: URL) {
        let name = url.path == "/" ? "Macintosh HD" : url.lastPathComponent
        spacePill?.setTitle(L("空间与清理 · \(name)", "Space & Cleanup · \(name)"))
        view.layoutSubtreeIfNeeded()
        positionActiveIndicator(animated: true)
    }

    private func updateIndicatorAppearance() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            activeIndicator.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.30 : 0.16).cgColor
            activeIndicator.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.55 : 0.36).cgColor
        }
    }

    private func activePillView() -> WorkspaceTabPillView {
        switch activeTab {
        case .workspace:
            return workspacePill
        case .space:
            return spacePill ?? workspacePill
        case .folder(let id):
            return folderTabs.first(where: { $0.id == id })?.pill ?? workspacePill
        }
    }

    private func positionActiveIndicator(animated: Bool) {
        guard !tabBar.isHidden else { return }
        tabStripContent.layoutSubtreeIfNeeded()
        let targetPill = activePillView()
        let targetFrame = tabStack.convert(targetPill.frame, to: tabStripContent)
        guard targetFrame.width > 0 else { return }

        if animated && activeIndicator.frame.width > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                activeIndicator.animator().frame = targetFrame
            }
        } else {
            activeIndicator.frame = targetFrame
        }
    }

    private func updateTabPresentation(animated: Bool, animateContentTransition: Bool = false) {
        let hasExtraTabs = (spaceTabVC != nil) || !folderTabs.isEmpty
        let targetBarHeight: CGFloat = hasExtraTabs ? 36 : 0
        let targetSepHeight: CGFloat = hasExtraTabs ? 1 : 0

        if hasExtraTabs {
            tabBar.isHidden = false
            tabBarSeparator.isHidden = false
        }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                tabBarHeightConstraint?.animator().constant = targetBarHeight
                tabBarSeparatorHeightConstraint?.animator().constant = targetSepHeight
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    if !hasExtraTabs {
                        self.tabBar.isHidden = true
                        self.tabBarSeparator.isHidden = true
                    }
                    self.positionActiveIndicator(animated: false)
                }
            })
        } else {
            tabBarHeightConstraint?.constant = targetBarHeight
            tabBarSeparatorHeightConstraint?.constant = targetSepHeight
            tabBar.isHidden = !hasExtraTabs
            tabBarSeparator.isHidden = !hasExtraTabs
        }

        // Update active/inactive states of pills
        workspacePill.setActive(activeTab == .workspace, animated: animated)
        spacePill?.setActive(activeTab == .space, animated: animated)
        for entry in folderTabs {
            entry.pill.setActive(activeTab == .folder(entry.id), animated: animated)
        }

        // Show incoming view and hide others
        let incomingView: NSView
        switch activeTab {
        case .workspace:
            incomingView = quadGridVC.view
        case .space:
            incomingView = spaceTabVC?.view ?? quadGridVC.view
        case .folder(let id):
            incomingView = folderTabs.first(where: { $0.id == id })?.pane.view ?? quadGridVC.view
        }

        quadGridVC.view.isHidden = (incomingView !== quadGridVC.view)
        spaceTabVC?.view.isHidden = (incomingView !== spaceTabVC?.view)
        for entry in folderTabs {
            entry.pane.view.isHidden = (incomingView !== entry.pane.view)
        }

        if animateContentTransition {
            incomingView.alphaValue = 0.0
            incomingView.layer?.removeAllAnimations()
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = -4.0
            slide.toValue = 0.0
            slide.duration = 0.20
            slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            incomingView.layer?.add(slide, forKey: "tabSlide")

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                incomingView.animator().alphaValue = 1.0
            }
        } else {
            incomingView.alphaValue = 1.0
        }

        DispatchQueue.main.async { [weak self] in
            self?.positionActiveIndicator(animated: animated)
        }
    }

    @objc private func settingsDidChange() {
        backdrop.applyCurrentSettings()
        workspacePill.setTitle(L("工作区", "Workspace"))
        if let dir = spaceTabVC?.currentDirectory {
            updateSpaceTabTitle(for: dir)
        }
        updateIndicatorAppearance()
        updateTabPresentation(animated: false)
    }
}

import AppKit
import Foundation
import QuartzCore

private extension WorkspaceTabColorTag {
    var nsColor: NSColor? {
        switch self {
        case .none: return nil
        case .blue: return .systemBlue
        case .green: return .systemGreen
        case .orange: return .systemOrange
        case .red: return .systemRed
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .teal: return .systemTeal
        }
    }

    func menuSwatchImage() -> NSImage? {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size, flipped: false) { rect in
            let circleRect = rect.insetBy(dx: 1.5, dy: 1.5)
            let path = NSBezierPath(ovalIn: circleRect)
            if let color = self.nsColor {
                color.setFill()
                path.fill()
            } else {
                NSColor.tertiaryLabelColor.setStroke()
                path.lineWidth = 1.2
                path.stroke()
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

/// Hover-aware tab bar host so focus-receded chrome restores smoothly when the pointer enters.
private final class WorkspaceTabBarView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingRef)
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

/// Interactive pill tab item with color tag dot, pin badge, hover feedback, double-click inline rename, and context menu.
@MainActor
final class WorkspaceTabPillView: NSView, NSTextFieldDelegate {
    override var mouseDownCanMoveWindow: Bool { false }

    private let contentStack = NSStackView()
    private let colorDot = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let renameField = NSTextField(string: "")
    private let pinBadge = NSImageView()
    private let closeButton = NSButton()

    private var canClose = false
    private var isPinned = false
    private var colorTag: WorkspaceTabColorTag = .none
    private var isActive = false
    private var isRenaming = false
    private var isStartingRename = false
    private var renameCommitHandler: ((String) -> Void)?
    private var isHovered = false {
        didSet { if oldValue != isHovered { updateColors(animated: true) } }
    }
    private var trackingRef: NSTrackingArea?

    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onRename: (() -> Void)?
    var onLayoutChange: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    init(title: String, symbol: String, colorTag: WorkspaceTabColorTag, isPinned: Bool, canClose: Bool) {
        self.colorTag = colorTag
        self.isPinned = isPinned
        self.canClose = canClose
        super.init(frame: .zero)
        focusRingType = .default
        wantsLayer = true
        layer?.cornerRadius = LiquidGlassTokens.Radius.small
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.85
        translatesAutoresizingMaskIntoConstraints = false

        colorDot.wantsLayer = true
        colorDot.layer?.cornerRadius = 4
        colorDot.translatesAutoresizingMaskIntoConstraints = false
        colorDot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        colorDot.heightAnchor.constraint(equalToConstant: 8).isActive = true

        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 14).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 14).isActive = true

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        renameField.font = .systemFont(ofSize: 12, weight: .medium)
        renameField.controlSize = .small
        renameField.isEditable = true
        renameField.isSelectable = true
        renameField.isBezeled = true
        renameField.bezelStyle = .roundedBezel
        renameField.drawsBackground = true
        renameField.backgroundColor = .textBackgroundColor
        renameField.focusRingType = .default
        renameField.lineBreakMode = .byClipping
        renameField.usesSingleLineMode = true
        renameField.cell?.isScrollable = true
        renameField.delegate = self
        renameField.isHidden = true
        renameField.translatesAutoresizingMaskIntoConstraints = false
        renameField.widthAnchor.constraint(equalToConstant: 132).isActive = true

        let pinCfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
        pinBadge.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: L("已固定", "Pinned"))?.withSymbolConfiguration(pinCfg)
        pinBadge.contentTintColor = .secondaryLabelColor
        pinBadge.toolTip = L("已固定标签页", "Pinned Tab")
        pinBadge.translatesAutoresizingMaskIntoConstraints = false
        pinBadge.widthAnchor.constraint(equalToConstant: 12).isActive = true
        pinBadge.heightAnchor.constraint(equalToConstant: 12).isActive = true

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("关闭标签页", "Close Tab"))
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = L("关闭标签页", "Close Tab")
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.widthAnchor.constraint(equalToConstant: 15).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 15).isActive = true

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 5
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(colorDot)
        contentStack.addArrangedSubview(iconView)
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(renameField)
        contentStack.addArrangedSubview(pinBadge)
        contentStack.addArrangedSubview(closeButton)
        addSubview(contentStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            widthAnchor.constraint(lessThanOrEqualToConstant: 230),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            contentStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyState(title: title, colorTag: colorTag, isPinned: isPinned, canClose: canClose)
        updateColors(animated: false)
    }

    required init?(coder: NSCoder) { nil }

    func applyState(title: String? = nil, colorTag: WorkspaceTabColorTag? = nil, isPinned: Bool? = nil, canClose: Bool? = nil) {
        if let title { titleLabel.stringValue = title }
        if let colorTag { self.colorTag = colorTag }
        if let isPinned { self.isPinned = isPinned }
        if let canClose { self.canClose = canClose }

        colorDot.isHidden = (self.colorTag == .none)
        colorDot.layer?.backgroundColor = self.colorTag.nsColor?.cgColor
        pinBadge.isHidden = !self.isPinned || isRenaming
        closeButton.isHidden = !self.canClose || self.isPinned || isRenaming
        refreshTabAccessibility()
        updateColors(animated: false)
    }

    func setActive(_ active: Bool, animated: Bool) {
        let changed = isActive != active
        isActive = active
        setAccessibilitySelected(active)
        setAccessibilityValue(NSNumber(value: active))
        if changed, window != nil { NSAccessibility.post(element: self, notification: .valueChanged) }
        updateColors(animated: animated)
    }

    private func refreshTabAccessibility() {
        // While renaming, expose the native text field rather than a tab
        // element that might intercept VoiceOver editing/navigation.
        setAccessibilityElement(!isRenaming)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(titleLabel.stringValue)
        setAccessibilityHelp(isPinned ? L("已固定标签页", "Pinned Tab") : nil)
        setAccessibilitySelected(isActive)
        setAccessibilityValue(NSNumber(value: isActive))
        closeButton.setAccessibilityLabel(L("关闭标签页：", "Close Tab: ") + titleLabel.stringValue)
        guard !isRenaming else {
            setAccessibilityCustomActions(nil)
            return
        }
        var actions = [NSAccessibilityCustomAction(name: L("重命名标签页", "Rename Tab"), handler: { [weak self] in
            guard let self, !self.isRenaming, let rename = self.onRename else { return false }
            rename()
            return true
        })]
        if canClose && !isPinned {
            actions.append(NSAccessibilityCustomAction(name: L("关闭标签页", "Close Tab"), handler: { [weak self] in
                guard let self, !self.isRenaming, self.canClose, !self.isPinned, let close = self.onClose else { return false }
                close()
                return true
            }))
        }
        setAccessibilityCustomActions(actions)
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isRenaming, let select = onSelect else { return false }
        select()
        return true
    }

    override var acceptsFirstResponder: Bool { !isRenaming }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: LiquidGlassTokens.Radius.small,
                     yRadius: LiquidGlassTokens.Radius.small).fill()
    }
    override func keyDown(with event: NSEvent) {
        if !isRenaming, [36, 49, 76].contains(event.keyCode), accessibilityPerformPress() { return }
        super.keyDown(with: event)
    }

    func beginInlineRename(currentText: String, placeholder: String, onCommit: @escaping (String) -> Void) {
        guard !isRenaming else {
            window?.makeFirstResponder(renameField)
            renameField.currentEditor()?.selectAll(nil)
            return
        }
        isRenaming = true
        isStartingRename = true
        renameCommitHandler = onCommit
        renameField.stringValue = currentText
        renameField.placeholderString = placeholder
        renameField.setAccessibilityLabel(L("重命名标签页", "Rename Tab"))
        titleLabel.isHidden = true
        pinBadge.isHidden = true
        closeButton.isHidden = true
        renameField.isHidden = false
        refreshTabAccessibility()
        onLayoutChange?()
        if let window {
            window.makeFirstResponder(renameField)
            renameField.currentEditor()?.selectAll(nil)
        }
        isStartingRename = false
    }

    private func finishInlineRename(commit: Bool) {
        guard isRenaming else { return }
        let text = (renameField.currentEditor()?.string ?? renameField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let handler = renameCommitHandler
        renameCommitHandler = nil
        isRenaming = false
        isStartingRename = false
        renameField.isHidden = true
        titleLabel.isHidden = false
        pinBadge.isHidden = !isPinned
        closeButton.isHidden = !canClose || isPinned
        if commit {
            handler?(text)
        }
        refreshTabAccessibility()
        onLayoutChange?()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !isStartingRename, (obj.object as? NSTextField) === renameField else { return }
        finishInlineRename(commit: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === renameField else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            finishInlineRename(commit: true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finishInlineRename(commit: false)
            return true
        default:
            return false
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if isRenaming {
            return super.hitTest(point)
        }
        if !closeButton.isHidden {
            let ptInStack = convert(local, to: contentStack)
            if closeButton.frame.contains(ptInStack) {
                return closeButton
            }
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard !isRenaming else {
            super.mouseDown(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if !closeButton.isHidden && closeButton.frame.contains(convert(pt, to: contentStack)) {
            super.mouseDown(with: event)
            return
        }
        if event.clickCount == 2 {
            onSelect?()
            DispatchQueue.main.async { [weak self] in
                self?.onRename?()
            }
        } else {
            FinderMotion.animateTapPop(self, scale: 0.96)
            onSelect?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingRef)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors(animated: false)
    }

    private func updateColors(animated: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let tagColor = colorTag.nsColor
            let bg: CGColor
            let border: CGColor
            let fg: NSColor

            if isActive {
                bg = NSColor.clear.cgColor
                border = NSColor.clear.cgColor
                if let tagColor {
                    fg = isDark ? .white : tagColor.blended(withFraction: 0.25, of: .labelColor) ?? tagColor
                } else {
                    fg = isDark ? .white : .controlAccentColor
                }
            } else if isHovered {
                bg = (tagColor ?? .labelColor).withAlphaComponent(isDark ? (tagColor != nil ? 0.14 : 0.10) : (tagColor != nil ? 0.10 : 0.065)).cgColor
                border = (tagColor ?? .separatorColor).withAlphaComponent(tagColor != nil ? 0.45 : 0.35).cgColor
                fg = .labelColor
            } else {
                bg = tagColor?.withAlphaComponent(isDark ? 0.08 : 0.055).cgColor ?? NSColor.clear.cgColor
                border = tagColor?.withAlphaComponent(isDark ? 0.28 : 0.22).cgColor ?? NSColor.clear.cgColor
                fg = .secondaryLabelColor
            }

            CATransaction.begin()
            CATransaction.setAnimationDuration(animated ? 0.16 : 0.0)
            CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOut)
            layer?.backgroundColor = bg
            layer?.borderColor = border
            CATransaction.commit()

            iconView.contentTintColor = fg
            titleLabel.textColor = fg
            titleLabel.font = .systemFont(ofSize: 12, weight: isActive ? .semibold : .medium)
            pinBadge.contentTintColor = tagColor ?? (isActive ? fg : .secondaryLabelColor)
            if !closeButton.isHidden {
                closeButton.alphaValue = (isActive || isHovered) ? 0.90 : 0.45
                closeButton.contentTintColor = isActive ? fg : .secondaryLabelColor
            }
        }
    }

    @objc private func closeClicked() { onClose?() }
}

@MainActor
final class WorkspaceTabHostViewController: NSViewController {
    @MainActor
    private enum TabKind {
        case space(SpaceCleanupTabViewController)
        case workspace(QuadGridViewController)
        case folder(FilePaneViewController)
        case diff(DirectoryDiffTabViewController)

        var symbol: String {
            switch self {
            case .space: return "sparkles"
            case .workspace: return "rectangle.split.2x2"
            case .folder: return "folder.fill"
            case .diff: return "arrow.left.arrow.right.square"
            }
        }

        var viewController: NSViewController {
            switch self {
            case .space(let vc): return vc
            case .workspace(let vc): return vc
            case .folder(let vc): return vc
            case .diff(let vc): return vc
            }
        }
    }

    @MainActor
    private final class TabEntry {
        let id: UUID
        let kind: TabKind
        var defaultNumber: Int
        var customTitle: String?
        var colorTag: WorkspaceTabColorTag
        var isPinned: Bool
        var pill: WorkspaceTabPillView!

        init(
            id: UUID = UUID(),
            kind: TabKind,
            defaultNumber: Int = 1,
            customTitle: String? = nil,
            colorTag: WorkspaceTabColorTag = .none,
            isPinned: Bool = false
        ) {
            self.id = id
            self.kind = kind
            self.defaultNumber = defaultNumber
            self.customTitle = customTitle
            self.colorTag = colorTag
            self.isPinned = isPinned
        }

        var displayTitle: String {
            if let custom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return custom
            }
            switch kind {
            case .space:
                return L("Finder X", "Tools")
            case .workspace:
                return defaultNumber <= 1
                    ? L("工作区", "Workspace")
                    : L("工作区 \(defaultNumber)", "Workspace \(defaultNumber)")
            case .folder(let pane):
                let url = pane.currentDirectory
                return url.path == "/" ? "Macintosh HD" : url.lastPathComponent
            case .diff(let vc):
                return "\(vc.leftURL.lastPathComponent) ⇄ \(vc.rightURL.lastPathComponent)"
            }
        }

        var isWorkspace: Bool {
            if case .workspace = kind { return true }
            return false
        }

        var isSpace: Bool {
            if case .space = kind { return true }
            return false
        }

        var isFolder: Bool {
            if case .folder = kind { return true }
            return false
        }

        var isDiff: Bool {
            if case .diff = kind { return true }
            return false
        }
    }

    private let sessionDefaults: UserDefaults
    private let sessionHomeDirectory: URL
    private var tabs: [TabEntry] = []
    private var activeTabID: UUID!
    private var lastActiveWorkspaceID: UUID?
    private var nextFolderPaneIndex = 100
    private var nextWorkspaceNumber = 1
    private var isRestoring = false
    private var isFullScreen = false
    private var windowPresentationActive = true
    private var pendingSessionPersistence: DispatchWorkItem?
    private var tabMotionGeneration = 0
    private weak var tabMotionLayer: CALayer?
    private var tabMotionShield: MotionTransitionShieldView?
    private var tabMotionKeyMonitor: Any?

    private var activeEntry: TabEntry {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    var activeWorkspaceGrid: QuadGridViewController {
        if case .workspace(let grid) = activeEntry.kind {
            return grid
        }
        if let lastID = lastActiveWorkspaceID,
           let entry = tabs.first(where: { $0.id == lastID }),
           case .workspace(let grid) = entry.kind {
            return grid
        }
        for entry in tabs {
            if case .workspace(let grid) = entry.kind {
                return grid
            }
        }
        fatalError("WorkspaceTabHostViewController must always have at least one workspace tab")
    }

    var spaceTabVC: SpaceCleanupTabViewController? {
        for entry in tabs {
            if case .space(let vc) = entry.kind { return vc }
        }
        return nil
    }

    var isSpaceTabActive: Bool {
        activeEntry.isSpace
    }

    var isDiffTabActive: Bool {
        activeEntry.isDiff
    }

    var activeFolderTabPane: FilePaneViewController? {
        if case .folder(let pane) = activeEntry.kind { return pane }
        return nil
    }

    /// Returns the currently visible FilePaneViewController (either the active single-pane folder tab or the active workspace pane).
    var activeFilePane: FilePaneViewController {
        activeFolderTabPane ?? activeWorkspaceGrid.activePane
    }

    var activeTabDisplayTitle: String {
        activeEntry.displayTitle
    }

    /// Returns all currently open directory URLs across the active pane, active workspace, and other tabs (deduplicated, active first).
    func allOpenDirectoryURLs() -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        func append(_ url: URL) {
            let std = url.standardizedFileURL
            if seen.insert(std.path).inserted {
                result.append(std)
            }
        }
        append(activeFilePane.currentDirectory)
        for pane in activeWorkspaceGrid.panes {
            append(pane.currentDirectory)
        }
        for entry in tabs {
            switch entry.kind {
            case .workspace(let grid):
                for pane in grid.panes {
                    append(pane.currentDirectory)
                }
            case .folder(let pane):
                append(pane.currentDirectory)
            case .space, .diff:
                break
            }
        }
        return result
    }

    var onTabChanged: (() -> Void)?
    var onSpaceSelectionChanged: (() -> Void)?
    var onSpaceDirectoryChanged: ((URL) -> Void)?
    var onFolderPaneChanged: ((FilePaneViewController) -> Void)?
    var onWorkspaceActivePaneChanged: ((FilePaneViewController) -> Void)?
    var onWorkspaceLayoutChanged: ((WorkspaceLayout) -> Void)?
    var onWorkspaceInspectionChanged: ((FilePaneViewController) -> Void)?
    var onFocusModeChanged: ((Bool) -> Void)?

    private var isChromeReceded = false
    private var isPointerInsideTabBar = false

    private let backdrop = GlassSurfaceView()
    private let tabBar = WorkspaceTabBarView()
    private let tabStripScroll = GlassScrollView()
    private let tabStripContent = NSView()
    private let activeIndicator = GlassSelectionCapsuleView(cornerRadius: LiquidGlassTokens.Radius.small)
    private let tabStack = NSStackView()
    private let trailingControls = NSStackView()
    private let addWorkspaceButton = NSButton()
    private let tabManagerButton = NSButton()

    private let contentContainer = NSView()

    /// Session storage is instance-scoped so a native workspace can be restored
    /// and exercised against disposable data without replacing the live session.
    init(sessionDefaults: UserDefaults = .standard,
         sessionHomeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.sessionDefaults = sessionDefaults
        self.sessionHomeDirectory = sessionHomeDirectory
        super.init(nibName: nil, bundle: nil)
        restoreOrInitializeSession()
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = AppearanceAwareView()
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in
            self?.updateIndicatorAppearance()
            self?.updateTabPresentation(animated: false)
        }
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        positionActiveIndicator(animated: false, forceStripLayout: false)
    }

    deinit {
        pendingSessionPersistence?.cancel()
        if let tabMotionKeyMonitor { NSEvent.removeMonitor(tabMotionKeyMonitor) }
        NotificationCenter.default.removeObserver(self)
    }

    func setFullScreenBackdrop(_ fullScreen: Bool) {
        isFullScreen = fullScreen
        backdrop.setFullScreen(fullScreen)
        for entry in tabs {
            if case .workspace(let grid) = entry.kind {
                grid.setFullScreenBackdrop(fullScreen)
            }
        }
    }

    // MARK: - Session Restoration & Persistence

    private func restoreOrInitializeSession() {
        isRestoring = true
        defer { isRestoring = false }

        if let data = sessionDefaults.data(forKey: AppStorageKeys.workspaceTabSession),
           let session = try? JSONDecoder().decode(PersistedTabSession.self, from: data),
           !session.tabs.isEmpty {
            var wsCounter = 1
            for item in session.tabs where !tabs.contains(where: { $0.id == item.id }) {
                switch item.kind {
                case .space:
                    if spaceTabVC != nil { continue }
                    let dir = validatedDirectory(path: item.directoryPath, fallback: sessionHomeDirectory)
                    let vc = makeSpaceViewController(initialURL: dir)
                    let entry = TabEntry(
                        id: item.id,
                        kind: .space(vc),
                        customTitle: item.customTitle,
                        colorTag: item.colorTag,
                        isPinned: item.isPinned
                    )
                    entry.pill = makePill(for: entry)
                    tabs.append(entry)

                case .workspace:
                    let layout = item.layoutRaw.flatMap(WorkspaceLayout.init(rawValue:)) ?? .four
                    let grid = makeWorkspaceGrid(
                        initialLayout: layout,
                        initialPanePaths: item.panePaths,
                        initialActivePaneIndex: item.activePaneIndex ?? 0
                    )
                    let entry = TabEntry(
                        id: item.id,
                        kind: .workspace(grid),
                        defaultNumber: wsCounter,
                        customTitle: item.customTitle,
                        colorTag: item.colorTag,
                        isPinned: item.isPinned
                    )
                    wsCounter += 1
                    entry.pill = makePill(for: entry)
                    tabs.append(entry)

                case .folder:
                    let dir = validatedDirectory(path: item.directoryPath, fallback: sessionHomeDirectory)
                    let pane = makeFolderPane(initialURL: dir, initialSelection: [], tabID: item.id)
                    let entry = TabEntry(
                        id: item.id,
                        kind: .folder(pane),
                        customTitle: item.customTitle,
                        colorTag: item.colorTag,
                        isPinned: item.isPinned
                    )
                    entry.pill = makePill(for: entry)
                    tabs.append(entry)

                case .diff:
                    let home = sessionHomeDirectory
                    let left = validatedDirectory(path: item.diffLeftPath, fallback: home)
                    let right = validatedDirectory(path: item.diffRightPath, fallback: home.appendingPathComponent("Desktop"))
                    let vc = makeDiffViewController(leftURL: left, rightURL: right)
                    let entry = TabEntry(
                        id: item.id,
                        kind: .diff(vc),
                        customTitle: item.customTitle,
                        colorTag: item.colorTag,
                        isPinned: item.isPinned
                    )
                    entry.pill = makePill(for: entry)
                    tabs.append(entry)
                }
            }
            nextWorkspaceNumber = wsCounter

            if !tabs.contains(where: \.isWorkspace) {
                let grid = makeWorkspaceGrid(initialLayout: WorkspaceLayout(rawValue: sessionDefaults.integer(forKey: AppStorageKeys.workspaceLayout)) ?? .four, initialPanePaths: nil, initialActivePaneIndex: 0)
                let entry = TabEntry(kind: .workspace(grid), defaultNumber: nextWorkspaceNumber)
                nextWorkspaceNumber += 1
                entry.pill = makePill(for: entry)
                tabs.append(entry)
            }

            if let savedActive = session.activeTabID, tabs.contains(where: { $0.id == savedActive }) {
                activeTabID = savedActive
            } else {
                activeTabID = tabs.first(where: \.isWorkspace)?.id ?? tabs[0].id
            }
            if let ws = tabs.first(where: { $0.id == activeTabID && $0.isWorkspace }) ?? tabs.first(where: \.isWorkspace) {
                lastActiveWorkspaceID = ws.id
            }
        } else {
            // Default first-launch configuration: [Space & Cleanup, Workspace], with Workspace active
            let home = sessionHomeDirectory
            let spaceVC = makeSpaceViewController(initialURL: home)
            let spaceEntry = TabEntry(kind: .space(spaceVC))
            spaceEntry.pill = makePill(for: spaceEntry)

            let grid = makeWorkspaceGrid(
                initialLayout: WorkspaceLayout(rawValue: sessionDefaults.integer(forKey: AppStorageKeys.workspaceLayout)) ?? .four,
                initialPanePaths: sessionDefaults.stringArray(forKey: AppStorageKeys.savedPanePaths),
                initialActivePaneIndex: 0
            )
            let wsEntry = TabEntry(kind: .workspace(grid), defaultNumber: 1)
            wsEntry.pill = makePill(for: wsEntry)
            nextWorkspaceNumber = 2

            tabs = [spaceEntry, wsEntry]
            activeTabID = wsEntry.id
            lastActiveWorkspaceID = wsEntry.id
            isRestoring = false
            persistSession()
        }
    }

    private func validatedDirectory(path: String?, fallback: URL) -> URL {
        guard let path, !path.isEmpty else { return fallback }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url
        }
        return fallback
    }

    private func scheduleSessionPersistence() {
        guard !isRestoring else { return }
        pendingSessionPersistence?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persistSession() }
        pendingSessionPersistence = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func persistSession() {
        pendingSessionPersistence?.cancel(); pendingSessionPersistence = nil
        guard !isRestoring, !tabs.isEmpty else { return }
        let items: [PersistedTabItem] = tabs.map { entry in
            switch entry.kind {
            case .space(let vc):
                return PersistedTabItem(
                    id: entry.id,
                    kind: .space,
                    customTitle: entry.customTitle,
                    colorTag: entry.colorTag,
                    isPinned: entry.isPinned,
                    directoryPath: vc.currentDirectory.path
                )
            case .workspace(let grid):
                let paths = grid.currentPanePaths
                return PersistedTabItem(
                    id: entry.id,
                    kind: .workspace,
                    customTitle: entry.customTitle,
                    colorTag: entry.colorTag,
                    isPinned: entry.isPinned,
                    layoutRaw: grid.layout.rawValue,
                    panePaths: paths,
                    activePaneIndex: grid.sessionActivePaneIndex
                )
            case .folder(let pane):
                return PersistedTabItem(
                    id: entry.id,
                    kind: .folder,
                    customTitle: entry.customTitle,
                    colorTag: entry.colorTag,
                    isPinned: entry.isPinned,
                    directoryPath: pane.currentDirectory.path
                )
            case .diff(let vc):
                return PersistedTabItem(
                    id: entry.id,
                    kind: .diff,
                    customTitle: entry.customTitle,
                    colorTag: entry.colorTag,
                    isPinned: entry.isPinned,
                    diffLeftPath: vc.leftURL.path,
                    diffRightPath: vc.rightURL.path
                )
            }
        }
        if let data = try? JSONEncoder().encode(PersistedTabSession(tabs: items, activeTabID: activeTabID)) {
            sessionDefaults.set(data, forKey: AppStorageKeys.workspaceTabSession)
        }

        if !activeWorkspaceGrid.panes.isEmpty {
            sessionDefaults.set(activeWorkspaceGrid.layout.rawValue, forKey: AppStorageKeys.workspaceLayout)
            sessionDefaults.set(activeWorkspaceGrid.currentPanePaths, forKey: AppStorageKeys.savedPanePaths)
        }
    }

    func stopBackgroundTasks() {
        cancelTabMotion()
        spaceTabVC?.stopAllScans()
        for entry in tabs where entry.kind.viewController.isViewLoaded {
            switch entry.kind {
            case .workspace(let grid):
                grid.setTabActive(false)
            case .folder(let pane):
                pane.setUpdatesPaused(true)
            case .space(let vc):
                vc.setTabActive(false)
            case .diff(let vc):
                vc.stopComparison()
            }
        }
    }

    // MARK: - Factory Helpers

    private func makeWorkspaceGrid(
        initialLayout: WorkspaceLayout?,
        initialPanePaths: [String]?,
        initialActivePaneIndex: Int
    ) -> QuadGridViewController {
        let grid = QuadGridViewController(
            initialLayout: initialLayout,
            initialPanePaths: initialPanePaths,
            initialActivePaneIndex: initialActivePaneIndex,
            syncToGlobalStorage: false,
            fallbackHomeDirectory: sessionHomeDirectory
        )
        grid.setBackdropHidden(true)
        grid.setFullScreenBackdrop(isFullScreen)
        grid.onOpenSpaceTab = { [weak self] url in
            self?.showSpaceTab(for: url)
        }
        grid.onUninstallApp = { [weak self] url in
            self?.showAppUninstaller(for: url)
        }
        grid.onActivePaneChanged = { [weak self, weak grid] pane in
            guard let self, let grid, grid === self.activeWorkspaceGrid, !self.isSpaceTabActive, self.activeFolderTabPane == nil else { return }
            self.onWorkspaceActivePaneChanged?(pane)
        }
        grid.onLayoutChanged = { [weak self, weak grid] layout in
            guard let self, let grid, grid === self.activeWorkspaceGrid else { return }
            self.onWorkspaceLayoutChanged?(layout)
        }
        grid.onInspectionChanged = { [weak self, weak grid] pane in
            guard let self, let grid, grid === self.activeWorkspaceGrid, !self.isSpaceTabActive, self.activeFolderTabPane == nil else { return }
            self.onWorkspaceInspectionChanged?(pane)
        }
        grid.onStateChanged = { [weak self] in
            self?.scheduleSessionPersistence()
        }
        grid.onFocusZoomChanged = { [weak self, weak grid] focused in
            guard let self, let grid, case .workspace(let activeGrid) = self.activeEntry.kind, grid === activeGrid else { return }
            self.onFocusModeChanged?(focused)
        }
        return grid
    }

    private func makeSpaceViewController(initialURL: URL) -> SpaceCleanupTabViewController {
        let vc = SpaceCleanupTabViewController(initialURL: initialURL)
        vc.onDirectoryChanged = { [weak self] _ in
            guard let self else { return }
            self.refreshTabPills()
            self.onSpaceDirectoryChanged?(vc.currentDirectory)
            self.scheduleSessionPersistence()
        }
        vc.onSelectionChanged = { [weak self] in
            self?.onSpaceSelectionChanged?()
        }
        vc.onOpenInWorkspace = { [weak self] dir, selection in
            self?.openFolderTab(for: dir, selecting: selection)
        }
        return vc
    }

    private func makeFolderPane(initialURL: URL, initialSelection: [URL], tabID: UUID) -> FilePaneViewController {
        let paneIndex = nextFolderPaneIndex
        nextFolderPaneIndex += 1
        let pane = FilePaneViewController(paneIndex: paneIndex, initialURL: initialURL, initialSelection: initialSelection)
        pane.showsFocusBorder = false
        pane.isActivePane = true
        pane.onOpenSpaceTab = { [weak self] url in
            self?.showSpaceTab(for: url)
        }
        pane.onUninstallApp = { [weak self] url in
            self?.showAppUninstaller(for: url)
        }
        pane.onDirectoryChanged = { [weak self] changedPane, _ in
            guard let self else { return }
            self.refreshTabPills()
            if self.activeTabID == tabID {
                self.onFolderPaneChanged?(changedPane)
            }
            self.scheduleSessionPersistence()
        }
        pane.onInspectionChanged = { [weak self] changedPane in
            guard let self, self.activeTabID == tabID else { return }
            self.onFolderPaneChanged?(changedPane)
        }
        return pane
    }

    private func makePill(for entry: TabEntry) -> WorkspaceTabPillView {
        let pill = WorkspaceTabPillView(
            title: entry.displayTitle,
            symbol: entry.kind.symbol,
            colorTag: entry.colorTag,
            isPinned: entry.isPinned,
            canClose: canCloseTab(entry)
        )
        let id = entry.id
        pill.onSelect = { [weak self] in self?.switchTo(id) }
        pill.onClose = { [weak self] in _ = self?.closeTab(id) }
        pill.onRename = { [weak self] in self?.promptRenameTab(id) }
        pill.onLayoutChange = { [weak self] in
            guard let self, self.hasUsableTabLayout else { return }
            self.view.layoutSubtreeIfNeeded()
            self.positionActiveIndicator(animated: false)
        }
        pill.menuProvider = { [weak self] in self?.buildContextMenu(for: id) }
        return pill
    }

    private func attachTabViewIfNeeded(_ entry: TabEntry) {
        let childVC = entry.kind.viewController
        if childVC.parent !== self {
            addChild(childVC)
            childVC.view.translatesAutoresizingMaskIntoConstraints = false
            childVC.view.wantsLayer = true
            contentContainer.addSubview(childVC.view)
            NSLayoutConstraint.activate([
                childVC.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                childVC.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
                childVC.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                childVC.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
            ])
        }
    }

    private func rebuildTabStackOrder() {
        for view in tabStack.arrangedSubviews {
            tabStack.removeArrangedSubview(view)
        }
        for entry in tabs {
            tabStack.addArrangedSubview(entry.pill)
        }
    }

    private func insertionIndexForUnpinnedTab() -> Int {
        // Place after all pinned tabs (at the end of the tab strip)
        return tabs.count
    }

    private func canCloseTab(_ entry: TabEntry) -> Bool {
        if entry.isPinned { return false }
        if entry.isWorkspace {
            return tabs.filter(\.isWorkspace).count > 1
        }
        return true
    }

    private func renumberWorkspaceTabs() {
        var number = 1
        for entry in tabs where entry.isWorkspace {
            entry.defaultNumber = number
            number += 1
        }
        nextWorkspaceNumber = number
    }

    // loadView starts at .zero before the split view/window assigns its size.
    // Forcing the tab bar to lay out at that point conflicts with its required
    // height and trailing controls. The first real viewDidLayout will position
    // the indicator after the host receives a viewport.
    private var hasUsableTabLayout: Bool {
        isViewLoaded && view.bounds.width > 0 && view.bounds.height > 36
    }

    private func refreshTabPills() {
        renumberWorkspaceTabs()
        for entry in tabs {
            entry.pill.applyState(
                title: entry.displayTitle,
                colorTag: entry.colorTag,
                isPinned: entry.isPinned,
                canClose: canCloseTab(entry)
            )
        }
        guard hasUsableTabLayout else { return }
        view.layoutSubtreeIfNeeded()
        positionActiveIndicator(animated: true)
    }

    // MARK: - Public Tab Actions

    @objc func createNewWorkspaceTab() {
        FinderMotion.triggerSymbolFeedback(on: addWorkspaceButton, kind: .bounce)
        let basePaths = activeWorkspaceGrid.currentPanePaths
        let grid = makeWorkspaceGrid(
            initialLayout: activeWorkspaceGrid.layout,
            initialPanePaths: basePaths,
            initialActivePaneIndex: 0
        )
        let entry = TabEntry(kind: .workspace(grid), defaultNumber: nextWorkspaceNumber)
        nextWorkspaceNumber += 1
        entry.pill = makePill(for: entry)
        tabs.insert(entry, at: insertionIndexForUnpinnedTab())
        if isViewLoaded {
            attachTabViewIfNeeded(entry)
            rebuildTabStackOrder()
            refreshTabPills()
        }
        switchTo(entry.id)
        persistSession()
    }

    func duplicateWorkspaceTab(_ id: UUID) {
        guard let source = tabs.first(where: { $0.id == id }),
              case .workspace(let sourceGrid) = source.kind else { return }
        let paths = sourceGrid.currentPanePaths
        let grid = makeWorkspaceGrid(
            initialLayout: sourceGrid.layout,
            initialPanePaths: paths,
            initialActivePaneIndex: sourceGrid.sessionActivePaneIndex
        )
        let customCopyTitle: String? = source.customTitle.map { "\($0) \(L("副本", "Copy"))" }
        let entry = TabEntry(
            kind: .workspace(grid),
            defaultNumber: nextWorkspaceNumber,
            customTitle: customCopyTitle,
            colorTag: source.colorTag,
            isPinned: false
        )
        nextWorkspaceNumber += 1
        entry.pill = makePill(for: entry)

        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            let insertAt = min(idx + 1, tabs.count)
            tabs.insert(entry, at: max(insertAt, firstUnpinnedIndex()))
        } else {
            tabs.append(entry)
        }
        if isViewLoaded {
            attachTabViewIfNeeded(entry)
            rebuildTabStackOrder()
            refreshTabPills()
        }
        switchTo(entry.id)
        persistSession()
    }

    func showSpaceTab(for url: URL, activate: Bool = true) {
        let target = url.standardizedFileURL
        if let existing = tabs.first(where: \.isSpace), case .space(let vc) = existing.kind {
            vc.openDirectory(target)
            refreshTabPills()
            if activate {
                switchTo(existing.id)
            }
            persistSession()
            return
        }

        let vc = makeSpaceViewController(initialURL: target)
        let entry = TabEntry(kind: .space(vc))
        entry.pill = makePill(for: entry)

        let insertIdx = firstUnpinnedIndex()
        tabs.insert(entry, at: insertIdx)
        if isViewLoaded {
            attachTabViewIfNeeded(entry)
            rebuildTabStackOrder()
            refreshTabPills()
        }
        if activate {
            switchTo(entry.id)
        } else {
            updateTabPresentation(animated: false)
        }
        persistSession()
    }

    func showSettingsMaintenance(_ destination: SettingsMaintenanceDestination) {
        if let existing = tabs.first(where: \.isSpace), case .space(let vc) = existing.kind {
            switchTo(existing.id)
            vc.openSettingsMaintenance(destination)
            persistSession()
        } else {
            showSpaceTab(for: FileManager.default.homeDirectoryForCurrentUser)
            spaceTabVC?.openSettingsMaintenance(destination)
        }
    }

    func showSpotlightMaintenance(uninstaller: Bool, filter: String, selectingApp appURL: URL? = nil) {
        if let existing = tabs.first(where: \.isSpace), case .space(let vc) = existing.kind {
            switchTo(existing.id)
            vc.openSpotlightMaintenance(uninstaller: uninstaller, filter: filter, selectingApp: appURL)
            persistSession()
        } else {
            showSpaceTab(for: FileManager.default.homeDirectoryForCurrentUser)
            spaceTabVC?.openSpotlightMaintenance(uninstaller: uninstaller, filter: filter, selectingApp: appURL)
        }
    }

    func showAppUninstaller(for appURL: URL) {
        let root = spaceTabVC?.currentDirectory ?? URL(fileURLWithPath: "/Applications")
        showSpaceTab(for: root)
        spaceTabVC?.openAppUninstaller(selecting: appURL)
    }

    private func makeDiffViewController(leftURL: URL, rightURL: URL) -> DirectoryDiffTabViewController {
        let vc = DirectoryDiffTabViewController(leftURL: leftURL, rightURL: rightURL)
        vc.openWorkspaceDirectoriesProvider = { [weak self] in
            self?.allOpenDirectoryURLs() ?? []
        }
        vc.onDirectoriesChanged = { [weak self] _, _ in
            self?.refreshTabPills()
            self?.onTabChanged?()
            self?.scheduleSessionPersistence()
        }
        vc.onRevealInFinderX = { [weak self] dir, sel in
            self?.openFolderTab(for: dir, selecting: sel)
        }
        return vc
    }

    func openDiffTab(leftURL: URL, rightURL: URL) {
        let l = leftURL.standardizedFileURL
        let r = rightURL.standardizedFileURL
        if let existing = tabs.first(where: { entry in
            if case .diff(let vc) = entry.kind {
                return vc.leftURL == l && vc.rightURL == r
            }
            return false
        }) {
            switchTo(existing.id)
            return
        }

        let vc = makeDiffViewController(leftURL: l, rightURL: r)
        let entry = TabEntry(kind: .diff(vc))
        entry.pill = makePill(for: entry)
        tabs.append(entry)
        if isViewLoaded {
            attachTabViewIfNeeded(entry)
            rebuildTabStackOrder()
            refreshTabPills()
        }
        switchTo(entry.id)
        persistSession()
    }

    func openDiffTabFromWorkspacePanes(preferredLeft: URL? = nil) {
        let openDirs = allOpenDirectoryURLs()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let left = preferredLeft?.standardizedFileURL ?? openDirs.first ?? home
        let right = openDirs.first(where: { $0 != left }) ?? (left == home ? home.appendingPathComponent("Desktop") : home)
        openDiffTab(leftURL: left, rightURL: right)
    }

    func openFolderTab(for directory: URL, selecting selection: [URL] = []) {
        let target = directory.standardizedFileURL
        if let existing = tabs.first(where: { entry in
            if case .folder(let pane) = entry.kind { return pane.currentDirectory == target }
            return false
        }), case .folder(let pane) = existing.kind {
            if !selection.isEmpty {
                pane.navigate(to: target, selecting: selection)
            }
            switchTo(existing.id)
            pane.focusTable()
            return
        }

        let id = UUID()
        let pane = makeFolderPane(initialURL: target, initialSelection: selection, tabID: id)
        let entry = TabEntry(id: id, kind: .folder(pane))
        entry.pill = makePill(for: entry)
        tabs.append(entry)
        if isViewLoaded {
            attachTabViewIfNeeded(entry)
            rebuildTabStackOrder()
            refreshTabPills()
        }
        switchTo(id)
        pane.focusTable()
        persistSession()
    }

    func switchToWorkspace() {
        if activeEntry.isWorkspace { return }
        if let lastID = lastActiveWorkspaceID, tabs.contains(where: { $0.id == lastID }) {
            switchTo(lastID)
        } else if let firstWS = tabs.first(where: \.isWorkspace) {
            switchTo(firstWS.id)
        }
    }

    var canCloseActiveTab: Bool {
        canCloseTab(activeEntry)
    }

    @discardableResult
    func closeActiveTabIfPossible() -> Bool {
        guard canCloseTab(activeEntry) else {
            NSSound.beep()
            return false
        }
        return closeTab(activeTabID)
    }

    @discardableResult
    func closeTab(_ id: UUID) -> Bool {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return false }
        let entry = tabs[idx]
        guard canCloseTab(entry) else {
            NSSound.beep()
            return false
        }
        if case .space(let vc) = entry.kind, !vc.prepareForClose() { return false }
        guard let currentIndex = tabs.firstIndex(where: { $0.id == id }) else { return false }

        removeTabEntry(entry, at: currentIndex)

        if activeTabID == id {
            let nextIdx = min(currentIndex, tabs.count - 1)
            activeTabID = tabs[nextIdx].id
            if tabs[nextIdx].isWorkspace {
                lastActiveWorkspaceID = tabs[nextIdx].id
            }
        }
        refreshTabPills()
        updateTabPresentation(animated: true)
        onTabChanged?()
        persistSession()
        return true
    }

    /// Check before closing any tab so a canceled draft decision cannot
    /// partially complete the Close Other Tabs command.
    func prepareForWindowClose() -> Bool {
        spaceTabVC?.prepareForClose() ?? true
    }

    private func tabsClosingOthers(keeping keepID: UUID) -> [(Int, TabEntry)] {
        var toRemove: [(Int, TabEntry)] = []
        let workspaceTotal = tabs.filter(\.isWorkspace).count
        var remainingWorkspaces = workspaceTotal

        for (idx, entry) in tabs.enumerated() where entry.id != keepID {
            if entry.isPinned { continue }
            if entry.isWorkspace {
                if remainingWorkspaces <= 1 { continue }
                remainingWorkspaces -= 1
            }
            toRemove.append((idx, entry))
        }
        return toRemove
    }

    func closeOtherTabs(keeping keepID: UUID) {
        let toRemove = tabsClosingOthers(keeping: keepID)
        guard !toRemove.isEmpty else { return }

        for (_, entry) in toRemove {
            if case .space(let vc) = entry.kind, !vc.prepareForClose() { return }
        }
        for (_, entry) in toRemove.reversed() {
            if let idx = tabs.firstIndex(where: { $0.id == entry.id }) {
                removeTabEntry(entry, at: idx)
            }
        }
        if !tabs.contains(where: { $0.id == activeTabID }) {
            activeTabID = keepID
        }
        refreshTabPills()
        updateTabPresentation(animated: true)
        onTabChanged?()
        persistSession()
    }

    private func removeTabEntry(_ entry: TabEntry, at index: Int) {
        switch entry.kind {
        case .space(let vc):
            vc.stopAllScans()
        case .workspace(let grid):
            grid.setTabActive(false)
        case .folder(let pane):
            pane.setUpdatesPaused(true)
        case .diff(let vc):
            vc.stopComparison()
        }
        let childVC = entry.kind.viewController
        if childVC.isViewLoaded {
            childVC.view.removeFromSuperview()
        }
        if childVC.parent === self {
            childVC.removeFromParent()
        }
        tabStack.removeArrangedSubview(entry.pill)
        entry.pill.removeFromSuperview()
        tabs.remove(at: index)
    }

    private func firstUnpinnedIndex() -> Int {
        tabs.firstIndex(where: { !$0.isPinned }) ?? tabs.count
    }

    private func switchTo(_ newID: UUID) {
        guard tabs.contains(where: { $0.id == newID }) else { return }
        let previous = activeTabID
        if previous == newID { return }
        activeTabID = newID
        if let current = tabs.first(where: { $0.id == newID }), current.isWorkspace {
            lastActiveWorkspaceID = newID
        }
        let shouldAnimateContent = (previous != newID)
        updateTabPresentation(animated: true, animateContentTransition: shouldAnimateContent)
        onTabChanged?()
        persistSession()
    }

    // MARK: - Tab Customization (Rename / Pin / Color / Reorder)

    func promptRenameTab(_ id: UUID) {
        guard let entry = tabs.first(where: { $0.id == id }) else { return }
        if activeTabID != id {
            switchTo(id)
        }
        let savedCustom = entry.customTitle
        entry.customTitle = nil
        let defaultPlaceholder = entry.displayTitle
        entry.customTitle = savedCustom

        entry.pill.beginInlineRename(
            currentText: savedCustom ?? defaultPlaceholder,
            placeholder: defaultPlaceholder
        ) { [weak self] trimmed in
            guard let self else { return }
            entry.customTitle = (trimmed.isEmpty || trimmed == defaultPlaceholder) ? nil : trimmed
            self.refreshTabPills()
            if self.activeTabID == id {
                self.onTabChanged?()
            }
            self.persistSession()
        }
    }

    func resetTabTitle(_ id: UUID) {
        guard let entry = tabs.first(where: { $0.id == id }) else { return }
        entry.customTitle = nil
        refreshTabPills()
        if activeTabID == id { onTabChanged?() }
        persistSession()
    }

    func togglePinTab(_ id: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let entry = tabs.remove(at: idx)
        entry.isPinned.toggle()
        if entry.isPinned {
            // Move to end of pinned group
            let targetIdx = tabs.firstIndex(where: { !$0.isPinned }) ?? tabs.count
            tabs.insert(entry, at: targetIdx)
        } else {
            // Move to start of unpinned group
            let targetIdx = tabs.firstIndex(where: { !$0.isPinned }) ?? tabs.count
            tabs.insert(entry, at: targetIdx)
        }
        rebuildTabStackOrder()
        refreshTabPills()
        persistSession()
    }

    func setColorTag(_ tag: WorkspaceTabColorTag, for id: UUID) {
        guard let entry = tabs.first(where: { $0.id == id }) else { return }
        entry.colorTag = tag
        refreshTabPills()
        updateIndicatorAppearance()
        persistSession()
    }

    func moveTab(_ id: UUID, offset: Int) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard tabs.indices.contains(target), tabs[target].isPinned == tabs[idx].isPinned else { return }
        tabs.swapAt(idx, target)
        rebuildTabStackOrder()
        refreshTabPills()
        persistSession()
    }

    // MARK: - Context Menu & Tab Manager Menu

    private func buildContextMenu(for id: UUID) -> NSMenu? {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let entry = tabs[idx]
        let menu = NSMenu()

        let newWS = NSMenuItem(title: L("新建工作区标签页", "New Workspace Tab"), action: #selector(menuNewWorkspaceAction), keyEquivalent: "")
        newWS.target = self
        menu.addItem(newWS)

        if entry.isWorkspace {
            let dup = NSMenuItem(title: L("复制工作区标签页", "Duplicate Workspace Tab"), action: #selector(menuDuplicateTabAction(_:)), keyEquivalent: "")
            dup.target = self
            dup.representedObject = id
            menu.addItem(dup)
        }

        menu.addItem(.separator())

        let rename = NSMenuItem(title: L("重命名标签页…", "Rename Tab…"), action: #selector(menuRenameTabAction(_:)), keyEquivalent: "")
        rename.target = self
        rename.representedObject = id
        menu.addItem(rename)

        if entry.customTitle != nil {
            let reset = NSMenuItem(title: L("恢复默认名称", "Reset Default Name"), action: #selector(menuResetTabTitleAction(_:)), keyEquivalent: "")
            reset.target = self
            reset.representedObject = id
            menu.addItem(reset)
        }

        let pinTitle = entry.isPinned ? L("取消固定标签页", "Unpin Tab") : L("固定标签页", "Pin Tab")
        let pin = NSMenuItem(title: pinTitle, action: #selector(menuTogglePinAction(_:)), keyEquivalent: "")
        pin.target = self
        pin.representedObject = id
        menu.addItem(pin)

        let colorItem = NSMenuItem(title: L("标记标签颜色", "Tab Color"), action: nil, keyEquivalent: "")
        let colorMenu = NSMenu()
        for tag in WorkspaceTabColorTag.allCases {
            let item = NSMenuItem(title: tag.title, action: #selector(menuSetColorTagAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = (id, tag)
            item.image = tag.menuSwatchImage()
            item.state = (entry.colorTag == tag) ? .on : .off
            colorMenu.addItem(item)
        }
        colorItem.submenu = colorMenu
        menu.addItem(colorItem)

        let canMoveLeft = idx > 0 && tabs[idx - 1].isPinned == entry.isPinned
        let canMoveRight = idx + 1 < tabs.count && tabs[idx + 1].isPinned == entry.isPinned
        if canMoveLeft || canMoveRight {
            menu.addItem(.separator())
            if canMoveLeft {
                let left = NSMenuItem(title: L("向左移动", "Move Left"), action: #selector(menuMoveLeftAction(_:)), keyEquivalent: "")
                left.target = self
                left.representedObject = id
                menu.addItem(left)
            }
            if canMoveRight {
                let right = NSMenuItem(title: L("向右移动", "Move Right"), action: #selector(menuMoveRightAction(_:)), keyEquivalent: "")
                right.target = self
                right.representedObject = id
                menu.addItem(right)
            }
        }

        menu.addItem(.separator())
        if canCloseTab(entry) {
            let close = NSMenuItem(title: L("关闭标签页", "Close Tab"), action: #selector(menuCloseTabAction(_:)), keyEquivalent: "")
            close.target = self
            close.representedObject = id
            menu.addItem(close)
        }

        let closeOthers = NSMenuItem(title: L("关闭其他未固定标签页", "Close Other Unpinned Tabs"), action: #selector(menuCloseOtherTabsAction(_:)), keyEquivalent: "")
        closeOthers.target = self
        closeOthers.representedObject = id
        menu.addItem(closeOthers)

        return menu
    }

    @objc private func showTabManagerMenu(_ sender: NSButton) {
        FinderMotion.triggerSymbolFeedback(on: sender, kind: .bounce)
        var items: [GlassMorphMenuItem] = [
            .action(
                title: L("新建工作区标签页", "New Workspace Tab"),
                symbol: "plus.rectangle.on.rectangle",
                trailingHint: activeWorkspaceGrid.layout.title
            ) { [weak self] in
                self?.createNewWorkspaceTab()
            },
            .action(
                title: L("新建目录对比与同步标签页", "New Folder Diff & Sync Tab"),
                symbol: "arrow.left.arrow.right.square"
            ) { [weak self] in
                self?.openDiffTabFromWorkspacePanes()
            }
        ]

        if spaceTabVC == nil {
            items.append(.action(
                title: L("打开「Finder X」标签页", "Open “Tools” Tab"),
                symbol: "sparkles"
            ) { [weak self] in
                self?.showSpaceTab(for: FileManager.default.homeDirectoryForCurrentUser, activate: true)
            })
        }

        items.append(.separator())
        items.append(.sectionHeader(L("已打开的标签页 (\(tabs.count))", "Open Tabs (\(tabs.count))")))

        for entry in tabs {
            let id = entry.id
            let pinPrefix = entry.isPinned ? L("[固定] ", "[Pinned] ") : ""
            let swatch = entry.colorTag != .none ? entry.colorTag.menuSwatchImage() : nil
            items.append(.action(
                title: "\(pinPrefix)\(entry.displayTitle)",
                symbol: swatch == nil ? entry.kind.symbol : nil,
                image: swatch,
                isSelected: entry.id == activeTabID
            ) { [weak self] in
                self?.switchTo(id)
            })
        }

        if tabs.count > 1 {
            let keepID = activeTabID!
            let closingCount = tabsClosingOthers(keeping: keepID).count
            items.append(.separator())
            items.append(.action(
                title: L("仅保留当前与固定标签页", "Close Other Unpinned Tabs"),
                symbol: "xmark.rectangle",
                trailingHint: L("关闭 \(closingCount) 个", "Close \(closingCount)")
            ) { [weak self] in
                self?.closeOtherTabs(keeping: keepID)
            })
        }

        GlassMorphMenu.present(items: items, from: sender, preferredWidth: 288, alignment: .trailing)
    }

    @objc private func menuNewWorkspaceAction() { createNewWorkspaceTab() }
    @objc private func menuOpenDiffTabAction() { openDiffTabFromWorkspacePanes() }
    @objc private func menuOpenSpaceTabAction() { showSpaceTab(for: FileManager.default.homeDirectoryForCurrentUser, activate: true) }
    @objc private func menuSelectTabAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        switchTo(id)
    }
    @objc private func menuDuplicateTabAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        duplicateWorkspaceTab(id)
    }
    @objc private func menuRenameTabAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        // 等右键菜单完全收起后再将焦点切入原地输入框，避免菜单关闭时打断首响应者
        DispatchQueue.main.async { [weak self] in
            self?.promptRenameTab(id)
        }
    }
    @objc private func menuResetTabTitleAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        resetTabTitle(id)
    }
    @objc private func menuTogglePinAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        togglePinTab(id)
    }
    @objc private func menuSetColorTagAction(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (UUID, WorkspaceTabColorTag) else { return }
        setColorTag(pair.1, for: pair.0)
    }
    @objc private func menuMoveLeftAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        moveTab(id, offset: -1)
    }
    @objc private func menuMoveRightAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        moveTab(id, offset: 1)
    }
    @objc private func menuCloseTabAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        closeTab(id)
    }
    @objc private func menuCloseOtherTabsAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        closeOtherTabs(keeping: id)
    }

    // MARK: - UI Setup

    private func setupUI() {
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        tabBar.wantsLayer = true
        tabBar.onHoverChanged = { [weak self] inside in
            guard let self else { return }
            self.isPointerInsideTabBar = inside
            self.applyChromeRecession(animated: true)
        }
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true

        view.addSubview(backdrop)
        view.addSubview(tabBar)
        view.addSubview(contentContainer)

        attachTabViewIfNeeded(activeEntry)

        activeIndicator.frame = .zero

        tabStack.orientation = .horizontal
        tabStack.alignment = .centerY
        tabStack.spacing = 6
        tabStack.setAccessibilityElement(true)
        tabStack.setAccessibilityRole(.tabGroup)
        tabStack.setAccessibilityLabel(L("工作区标签页", "Workspace Tabs"))
        tabStack.wantsLayer = true
        tabStack.layer?.zPosition = 1
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        rebuildTabStackOrder()

        activeIndicator.layer?.zPosition = 0
        tabStripContent.wantsLayer = true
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

        // Trailing "+" and "..." tab management controls
        let btnCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        addWorkspaceButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: L("新建工作区标签页", "New Workspace Tab"))?.withSymbolConfiguration(btnCfg)
        addWorkspaceButton.bezelStyle = .inline
        addWorkspaceButton.isBordered = false
        addWorkspaceButton.contentTintColor = .secondaryLabelColor
        addWorkspaceButton.toolTip = L("新建工作区标签页", "New Workspace Tab")
        addWorkspaceButton.target = self
        addWorkspaceButton.action = #selector(createNewWorkspaceTab)
        addWorkspaceButton.translatesAutoresizingMaskIntoConstraints = false
        addWorkspaceButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        addWorkspaceButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        tabManagerButton.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: L("管理标签页", "Manage Tabs"))?.withSymbolConfiguration(btnCfg)
        tabManagerButton.bezelStyle = .inline
        tabManagerButton.isBordered = false
        tabManagerButton.contentTintColor = .secondaryLabelColor
        tabManagerButton.toolTip = L("管理标签页（切换、重命名、固定与颜色标记）", "Manage Tabs (Switch, Rename, Pin & Color Tags)")
        tabManagerButton.target = self
        tabManagerButton.action = #selector(showTabManagerMenu(_:))
        tabManagerButton.translatesAutoresizingMaskIntoConstraints = false
        tabManagerButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        tabManagerButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        trailingControls.orientation = .horizontal
        trailingControls.alignment = .centerY
        trailingControls.spacing = 4
        trailingControls.translatesAutoresizingMaskIntoConstraints = false
        trailingControls.addArrangedSubview(addWorkspaceButton)
        trailingControls.addArrangedSubview(tabManagerButton)
        tabBar.addSubview(trailingControls)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tabBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 36),

            trailingControls.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor, constant: -10),
            trailingControls.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),

            tabStripScroll.topAnchor.constraint(equalTo: tabBar.topAnchor),
            tabStripScroll.bottomAnchor.constraint(equalTo: tabBar.bottomAnchor),
            tabStripScroll.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor),
            tabStripScroll.trailingAnchor.constraint(equalTo: trailingControls.leadingAnchor, constant: -6),

            tabStripContent.topAnchor.constraint(equalTo: tabStripScroll.contentView.topAnchor),
            tabStripContent.bottomAnchor.constraint(equalTo: tabStripScroll.contentView.bottomAnchor),
            tabStripContent.leadingAnchor.constraint(equalTo: tabStripScroll.contentView.leadingAnchor),
            tabStripContent.heightAnchor.constraint(equalTo: tabBar.heightAnchor),

            tabStack.leadingAnchor.constraint(equalTo: tabStripContent.leadingAnchor, constant: LiquidGlassTokens.SplitPane.outerMargin),
            tabStack.trailingAnchor.constraint(equalTo: tabStripContent.trailingAnchor, constant: -8),
            tabStack.centerYAnchor.constraint(equalTo: tabStripContent.centerYAnchor),

            contentContainer.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        updateIndicatorAppearance()
        refreshTabPills()
        updateTabPresentation(animated: false)
    }

    func setChromeReceded(_ receded: Bool, animated: Bool = true) {
        guard isChromeReceded != receded else { return }
        isChromeReceded = receded
        applyChromeRecession(animated: animated)
    }

    private func applyChromeRecession(animated: Bool) {
        let targetAlpha: CGFloat = (isChromeReceded && !isPointerInsideTabBar) ? 0.66 : 1.0
        guard isViewLoaded else { return }
        if animated && !FinderMotion.shouldReduceMotion && view.window?.isVisible == true {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FinderMotion.Duration.fast
                ctx.timingFunction = FinderMotion.Timing.easeOut
                tabBar.animator().alphaValue = targetAlpha
            }
        } else {
            tabBar.alphaValue = targetAlpha
        }
    }

    private func updateIndicatorAppearance() {
        let tint = activeEntry.colorTag.nsColor ?? .controlAccentColor
        activeIndicator.setTintColor(tint)
    }

    private func positionActiveIndicator(animated: Bool, forceStripLayout: Bool = true) {
        guard hasUsableTabLayout else { return }
        if forceStripLayout {
            tabStripContent.layoutSubtreeIfNeeded()
        }
        let targetPill = activeEntry.pill!
        let targetFrame = tabStack.convert(targetPill.frame, to: tabStripContent).integral
        guard targetFrame.width > 0 else { return }

        let frameUnchanged = abs(activeIndicator.frame.origin.x - targetFrame.origin.x) < 0.5
            && abs(activeIndicator.frame.origin.y - targetFrame.origin.y) < 0.5
            && abs(activeIndicator.frame.size.width - targetFrame.size.width) < 0.5
            && abs(activeIndicator.frame.size.height - targetFrame.size.height) < 0.5

        let updateSpecular: () -> Void = { [weak self] in
            self?.activeIndicator.layoutSpecular()
        }

        if !frameUnchanged {
            let oldFrame = activeIndicator.frame
            if animated && oldFrame.width > 0 {
                FinderMotion.animateIndicatorFrame(
                    activeIndicator,
                    from: oldFrame,
                    to: targetFrame,
                    preset: .indicator,
                    onLayout: updateSpecular
                )
            } else {
                activeIndicator.frame = targetFrame
                updateSpecular()
            }
        } else {
            updateSpecular()
        }

        // Scroll active pill into visible area if needed (only on explicit selection/layout changes)
        if forceStripLayout {
            let visibleRect = tabStripScroll.contentView.documentVisibleRect
            if !visibleRect.contains(targetFrame) {
                tabStripContent.scrollToVisible(targetFrame.insetBy(dx: -12, dy: 0))
            }
        }
    }

    /// Window occlusion/minimization is separate from tab inactivity: do not discard the
    /// user's live selection on a merely obscured window; defer render-only work.
    func setWindowPresentationActive(_ active: Bool) {
        guard windowPresentationActive != active else { return }
        windowPresentationActive = active
        if !active { cancelTabMotion() }
        guard isViewLoaded else { return }
        for entry in tabs where entry.kind.viewController.isViewLoaded {
            let show = active && entry.id == activeTabID
            switch entry.kind {
            case .space(let vc): vc.setTabActive(show)
            case .workspace(let grid): grid.setPresentationActive(show)
            case .folder(let pane): pane.setPresentationActive(show)
            case .diff(let vc): vc.setPresentationActive(show)
            }
        }
    }

    private func cancelTabMotion() {
        tabMotionGeneration &+= 1
        tabMotionLayer?.removeAnimation(forKey: "finderx.tab.liveSlide")
        tabMotionLayer?.removeAnimation(forKey: "finderx.tab.liveFade")
        tabMotionLayer = nil
        tabMotionShield?.onInterrupt = nil
        tabMotionShield?.removeFromSuperview(); tabMotionShield = nil
        if let tabMotionKeyMonitor { NSEvent.removeMonitor(tabMotionKeyMonitor); self.tabMotionKeyMonitor = nil }
    }

    private weak var maintenanceInitialResponder: NSView?
    private weak var maintenanceFocusWindow: NSWindow?

    // Called both on initial attachment (restored session) and on actual tab
    // changes. Set an explicit initial target rather than allow AppKit's
    // default first valid key view to be the maintenance search field.
    func syncMaintenanceNavigationFocus() {
        guard let window = view.window else { return }
        if case .space(let page) = activeEntry.kind,
           let responder = page.defaultNavigationResponder {
            let changed = maintenanceInitialResponder !== responder || maintenanceFocusWindow !== window
            if changed {
                maintenanceInitialResponder = responder
                maintenanceFocusWindow = window
                window.initialFirstResponder = responder
                page.focusForTabNavigation()
            }
        } else if let responder = maintenanceInitialResponder {
            if maintenanceFocusWindow === window && window.initialFirstResponder === responder {
                window.initialFirstResponder = nil
            }
            maintenanceInitialResponder = nil
            maintenanceFocusWindow = nil
        }
    }

    private func updateTabPresentation(animated: Bool, animateContentTransition: Bool = false) {
        cancelTabMotion()
        updateIndicatorAppearance()
        attachTabViewIfNeeded(activeEntry)
        for entry in tabs {
            let isCurrent = (entry.id == activeTabID)
            let show = isCurrent && windowPresentationActive
            entry.pill.setActive(isCurrent, animated: animated && windowPresentationActive)
            let childVC = entry.kind.viewController
            guard childVC.parent === self, childVC.isViewLoaded else { continue }
            childVC.view.isHidden = !isCurrent
            switch entry.kind {
            case .space(let vc): vc.setTabActive(show)
            case .workspace(let grid):
                grid.setPresentationActive(show)
                grid.setTabActive(isCurrent)
            case .folder(let pane):
                pane.setPresentationActive(show)
                pane.setUpdatesPaused(!isCurrent)
            case .diff(let vc): vc.setPresentationActive(show)
            }
        }

        tabStack.setAccessibilitySelectedChildren([activeEntry.pill as Any])
        let incomingView = activeEntry.kind.viewController.view
        syncMaintenanceNavigationFocus()
        incomingView.alphaValue = 1
        if animateContentTransition, windowPresentationActive, !FinderMotion.shouldReduceMotion,
           let layer = incomingView.layer, view.window?.isVisible == true {
            let shield = MotionTransitionShieldView(frame: contentContainer.bounds)
            shield.autoresizingMask = [.width, .height]
            shield.setAccessibilityElement(false)
            contentContainer.addSubview(shield, positioned: .above, relativeTo: incomingView)
            tabMotionShield = shield
            tabMotionLayer = layer
            shield.onInterrupt = { [weak self] in self?.cancelTabMotion() }
            tabMotionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if let self, event.window === self.view.window { self.cancelTabMotion() }
                return event
            }
            let token = tabMotionGeneration
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                guard let self, self.tabMotionGeneration == token else { return }
                self.cancelTabMotion()
            }
            let slide = FinderMotion.makeSpring(keyPath: "transform.translation.y", preset: .snappy, from: -5.0, to: 0.0)
            layer.add(slide, forKey: "finderx.tab.liveSlide")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.80; fade.toValue = 1.0; fade.duration = 0.16; fade.timingFunction = FinderMotion.Timing.easeOut
            layer.add(fade, forKey: "finderx.tab.liveFade")
            CATransaction.commit()
        }
        let isFocusedWorkspace: Bool = {
            if case .workspace(let grid) = activeEntry.kind {
                return grid.focusedPaneIndex != nil
            }
            return false
        }()
        onFocusModeChanged?(isFocusedWorkspace)
        DispatchQueue.main.async { [weak self] in self?.positionActiveIndicator(animated: animated && (self?.windowPresentationActive ?? false)) }
    }

    @objc private func settingsDidChange(_ note: Notification) {
        // GlassSurfaceView independently applies appearance. Do not restart tabs on sliders.
        guard note.affectsSettingsDomain(.language) else { return }
        tabStack.setAccessibilityLabel(L("工作区标签页", "Workspace Tabs"))
        addWorkspaceButton.toolTip = L("新建工作区标签页", "New Workspace Tab")
        tabManagerButton.toolTip = L("管理标签页（切换、重命名、固定与颜色标记）", "Manage Tabs (Switch, Rename, Pin & Color Tags)")
        refreshTabPills()
        updateIndicatorAppearance()
        positionActiveIndicator(animated: false)
    }
}

import AppKit
import Foundation

/// Floating companion bar docked above (or below) macOS Open/Save dialogs, providing
/// a permanent path input field, one-click Finder X workspace quick-jumps, Favorites, and Recents.
@MainActor
final class FileDialogCompanionPanel: NSPanel, NSTextFieldDelegate {
    var onSubmitPath: ((String) -> Void)?
    var onCancelFocus: (() -> Void)?

    private let glassBackdrop = GlassSurfaceView(role: .floatingPanel, cornerRadius: 12)
    private let containerStack = NSStackView()

    // Row 1: Path Input & Quick Dropdowns
    private let iconView = NSImageView()
    private let pathField = NSTextField(string: "")
    private let goButton = NSButton()
    private let pasteGoButton = NSButton()
    private let shelfButton = NSButton()
    private let favoritesButton = NSButton()
    private let recentsButton = NSButton()

    // Row 2: Open Finder X Directories
    private let openDirsHeaderLabel = NSTextField(labelWithString: "Finder X:")
    private let openDirsStack = NSStackView()
    private let emptyDirsLabel = NSTextField(labelWithString: "")
    private let overflowDirsButton = NSButton()

    private var overflowDirectories: [URL] = []
    private var lastRenderedDirPaths: [String] = []
    private(set) var isPresentingMenu = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 74),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = FinderOverlayLevel.fileDialogCompanion
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        worksWhenModal = true

        setupUI()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let ptInPath = pathField.convert(event.locationInWindow, from: nil)
            if pathField.bounds.insetBy(dx: -4, dy: -4).contains(ptInPath) {
                // Keep Finder X inactive (no NSRunningApplication.current.activate) so macOS never
                // switches Spaces or brings Finder X's main window in front of the host app's dialog.
                if !isKeyWindow {
                    makeKeyAndOrderFront(nil)
                }
                if firstResponder !== pathField.currentEditor() {
                    makeFirstResponder(pathField)
                }
            }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let editor = pathField.currentEditor() as? NSTextView
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "v":
                if let editor { editor.paste(nil); return true }
                if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
            case "c":
                if let editor { editor.copy(nil); return true }
                if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
            case "x":
                if let editor { editor.cut(nil); return true }
                if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
            case "a":
                if let editor { editor.selectAll(nil); return true }
                if NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: self) { return true }
            case "z":
                if let undo = editor?.undoManager, undo.canUndo { undo.undo(); return true }
                if NSApp.sendAction(Selector(("undo:")), to: nil, from: self) { return true }
            default:
                break
            }
        } else if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            if let undo = editor?.undoManager, undo.canRedo { undo.redo(); return true }
            if NSApp.sendAction(Selector(("redo:")), to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func setupUI() {
        glassBackdrop.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        root.wantsLayer = true
        contentView = root
        root.addSubview(glassBackdrop)

        // 挂载到 GlassSurfaceView.contentContainer，使 macOS 26+ 原生浮层液态玻璃与深浅色/降低透明度完全统一。
        containerStack.orientation = .vertical
        containerStack.alignment = .leading
        containerStack.spacing = 6
        containerStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        containerStack.translatesAutoresizingMaskIntoConstraints = false
        glassBackdrop.contentContainer.addSubview(containerStack)

        // Row 1
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "folder.badge.gearshape", accessibilityDescription: "Finder X")?
            .withSymbolConfiguration(iconCfg)
        iconView.contentTintColor = .controlAccentColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 18).isActive = true

        pathField.placeholderString = L("输入或粘贴路径（支持 ~），回车直达…", "Type or paste path (~ supported), press Return…")
        pathField.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
        pathField.controlSize = .regular
        pathField.bezelStyle = .roundedBezel
        pathField.focusRingType = .default
        pathField.usesSingleLineMode = true
        pathField.lineBreakMode = .byTruncatingHead
        pathField.delegate = self
        pathField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        goButton.image = NSImage(systemSymbolName: "arrow.right.circle.fill", accessibilityDescription: L("前往", "Go"))
        goButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        goButton.bezelStyle = .inline
        goButton.isBordered = false
        goButton.contentTintColor = .controlAccentColor
        goButton.toolTip = L("前往输入路径 (Return)", "Go to Path (Return)")
        goButton.target = self
        goButton.action = #selector(goClicked)

        pasteGoButton.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: L("粘贴并前往", "Paste & Go"))
        pasteGoButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        pasteGoButton.bezelStyle = .inline
        pasteGoButton.isBordered = false
        pasteGoButton.contentTintColor = .secondaryLabelColor
        pasteGoButton.toolTip = L("粘贴剪贴板路径并前往", "Paste Clipboard Path & Go")
        pasteGoButton.target = self
        pasteGoButton.action = #selector(pasteAndGoClicked)

        favoritesButton.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: L("个人收藏", "Favorites"))
        favoritesButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        favoritesButton.bezelStyle = .inline
        favoritesButton.isBordered = false
        favoritesButton.contentTintColor = .systemYellow
        favoritesButton.toolTip = L("个人收藏目录", "Favorites")
        favoritesButton.target = self
        favoritesButton.action = #selector(showFavoritesMenu(_:))

        shelfButton.image = NSImage(systemSymbolName: "tray.and.arrow.down.fill", accessibilityDescription: L("文件暂存架", "File Shelf"))
        shelfButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        shelfButton.bezelStyle = .inline
        shelfButton.isBordered = false
        shelfButton.contentTintColor = .controlAccentColor
        shelfButton.toolTip = L("从文件暂存架快速填入路径或文件", "Jump to staged File Shelf items")
        shelfButton.target = self
        shelfButton.action = #selector(showShelfMenu(_:))

        recentsButton.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: L("最近路径", "Recent Paths"))
        recentsButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        recentsButton.bezelStyle = .inline
        recentsButton.isBordered = false
        recentsButton.contentTintColor = .secondaryLabelColor
        recentsButton.toolTip = L("最近跳转路径", "Recent Paths")
        recentsButton.target = self
        recentsButton.action = #selector(showRecentsMenu(_:))

        for btn in [goButton, pasteGoButton, shelfButton, favoritesButton, recentsButton] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.widthAnchor.constraint(equalToConstant: 24).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }

        let row1 = NSStackView(views: [iconView, pathField, goButton, pasteGoButton, shelfButton, favoritesButton, recentsButton])
        row1.orientation = .horizontal
        row1.alignment = .centerY
        row1.spacing = 6
        row1.translatesAutoresizingMaskIntoConstraints = false

        // Row 2
        openDirsHeaderLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        openDirsHeaderLabel.textColor = .secondaryLabelColor
        openDirsHeaderLabel.setContentHuggingPriority(.required, for: .horizontal)

        openDirsStack.orientation = .horizontal
        openDirsStack.alignment = .centerY
        openDirsStack.spacing = 5
        openDirsStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        emptyDirsLabel.stringValue = L("当前无已打开的 Finder X 目录（可使用收藏或输入路径）", "No open Finder X directories (use Favorites or type a path)")
        emptyDirsLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        emptyDirsLabel.textColor = LiquidGlassTokens.readableSecondaryText
        emptyDirsLabel.isHidden = true

        overflowDirsButton.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: L("更多目录", "More Folders"))
        overflowDirsButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        overflowDirsButton.bezelStyle = .inline
        overflowDirsButton.isBordered = false
        overflowDirsButton.contentTintColor = .secondaryLabelColor
        overflowDirsButton.toolTip = L("更多已打开的工作区目录", "More Open Workspace Folders")
        overflowDirsButton.target = self
        overflowDirsButton.action = #selector(showOverflowDirsMenu(_:))
        overflowDirsButton.isHidden = true
        overflowDirsButton.translatesAutoresizingMaskIntoConstraints = false
        overflowDirsButton.widthAnchor.constraint(equalToConstant: 20).isActive = true
        overflowDirsButton.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let row2 = NSStackView(views: [openDirsHeaderLabel, openDirsStack, emptyDirsLabel, NSView(), overflowDirsButton])
        row2.orientation = .horizontal
        row2.alignment = .centerY
        row2.spacing = 6
        row2.translatesAutoresizingMaskIntoConstraints = false

        containerStack.addArrangedSubview(row1)
        containerStack.addArrangedSubview(row2)

        let contentHost = glassBackdrop.contentContainer
        NSLayoutConstraint.activate([
            glassBackdrop.topAnchor.constraint(equalTo: root.topAnchor),
            glassBackdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            glassBackdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glassBackdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            containerStack.topAnchor.constraint(equalTo: contentHost.topAnchor),
            containerStack.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
            containerStack.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            containerStack.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),

            row1.widthAnchor.constraint(equalTo: containerStack.widthAnchor, constant: -20),
            row2.widthAnchor.constraint(equalTo: containerStack.widthAnchor, constant: -20),
            row2.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    func update(axDialogFrame: CGRect, openDirectories: [URL]) {
        glassBackdrop.applyCurrentSettings()
        updateOpenDirectories(openDirectories)
        position(relativeTo: axDialogFrame)
        if !isVisible {
            orderFrontRegardless()
        }
    }

    func update(cocoaDialogFrame: NSRect, openDirectories: [URL]) {
        glassBackdrop.applyCurrentSettings()
        updateOpenDirectories(openDirectories)
        position(cocoaDialogFrame: cocoaDialogFrame)
        if !isVisible {
            orderFrontRegardless()
        }
    }

    func showInvalidPathFeedback() {
        NSSound.beep()
        glassBackdrop.layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.75).cgColor
        glassBackdrop.layer?.borderWidth = 1.25
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.glassBackdrop.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.38).cgColor
            self?.glassBackdrop.layer?.borderWidth = 0.75
        }
    }

    private func updateOpenDirectories(_ urls: [URL]) {
        let paths = urls.map(\.path)
        guard paths != lastRenderedDirPaths else { return }
        lastRenderedDirPaths = paths

        for view in openDirsStack.arrangedSubviews {
            openDirsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if urls.isEmpty {
            emptyDirsLabel.isHidden = false
            overflowDirsButton.isHidden = true
            overflowDirectories = []
            return
        }

        emptyDirsLabel.isHidden = true
        let visibleLimit = 4
        let visibleURLs = Array(urls.prefix(visibleLimit))
        overflowDirectories = Array(urls.dropFirst(visibleLimit))
        overflowDirsButton.isHidden = overflowDirectories.isEmpty

        for url in visibleURLs {
            let pill = makeDirectoryPill(for: url)
            openDirsStack.addArrangedSubview(pill)
        }
    }

    private func makeDirectoryPill(for url: URL) -> NSButton {
        let title = url.path == "/" ? "Macintosh HD" : url.lastPathComponent
        let btn = NSButton(title: title, target: self, action: #selector(dirPillClicked(_:)))
        btn.bezelStyle = .rounded
        btn.controlSize = .small
        btn.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        let icon = FileIconCache.shared.icon(forPath: url.path, pointSize: 13)
        btn.image = icon
        btn.imagePosition = .imageLeading
        btn.lineBreakMode = .byTruncatingTail
        btn.toolTip = url.path
        btn.identifier = NSUserInterfaceItemIdentifier(url.path)
        btn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        btn.widthAnchor.constraint(lessThanOrEqualToConstant: 128).isActive = true
        return btn
    }

    private func position(relativeTo axDialogFrame: CGRect) {
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 900
        let dialogBottom = primaryMaxY - axDialogFrame.origin.y - axDialogFrame.size.height
        let dialogTop = primaryMaxY - axDialogFrame.origin.y
        position(
            dialogBottom: dialogBottom,
            dialogTop: dialogTop,
            dialogCenterX: axDialogFrame.midX,
            dialogWidth: axDialogFrame.width
        )
    }

    private func position(cocoaDialogFrame: NSRect) {
        position(
            dialogBottom: cocoaDialogFrame.minY,
            dialogTop: cocoaDialogFrame.maxY,
            dialogCenterX: cocoaDialogFrame.midX,
            dialogWidth: cocoaDialogFrame.width
        )
    }

    private func position(dialogBottom: CGFloat, dialogTop: CGFloat, dialogCenterX: CGFloat, dialogWidth: CGFloat) {
        let dialogCenterY = (dialogBottom + dialogTop) * 0.5

        let targetScreen = NSScreen.screens.first(where: {
            $0.frame.contains(NSPoint(x: dialogCenterX, y: dialogCenterY))
        }) ?? NSScreen.main ?? NSScreen.screens.first

        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let barWidth = min(max(dialogWidth - 20, 440), min(640, visible.width - 24))
        let barHeight: CGFloat = 74
        let dockGap: CGFloat = 6

        var x = dialogCenterX - barWidth * 0.5
        x = max(visible.minX + 12, min(x, visible.maxX - barWidth - 12))

        var y = dialogTop + dockGap
        if y + barHeight > visible.maxY - 4 {
            let belowY = dialogBottom - barHeight - dockGap
            if belowY >= visible.minY + 4 {
                y = belowY
            } else {
                y = visible.maxY - barHeight - 4
            }
        }

        let targetFrame = NSRect(x: round(x), y: round(y), width: round(barWidth), height: barHeight)
        if frame != targetFrame {
            setFrame(targetFrame, display: true)
        }
    }

    func prepareForTargetFocus() {
        if firstResponder != nil {
            makeFirstResponder(nil)
        }
        if isKeyWindow {
            resignKey()
        }
    }

    // MARK: - Actions

    @objc private func goClicked() {
        submitCurrentPath()
    }

    @objc private func pasteAndGoClicked() {
        let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !raw.isEmpty {
            pathField.stringValue = raw
            onSubmitPath?(raw)
        } else {
            makeKeyAndOrderFront(nil)
            makeFirstResponder(pathField)
        }
    }

    @objc private func dirPillClicked(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue, !path.isEmpty else { return }
        pathField.stringValue = path
        onSubmitPath?(path)
    }

    @objc private func showOverflowDirsMenu(_ sender: NSButton) {
        guard !overflowDirectories.isEmpty else { return }
        let menu = NSMenu()
        for url in overflowDirectories {
            let title = url.path == "/" ? "Macintosh HD" : "\(url.lastPathComponent) — \(url.path)"
            let item = NSMenuItem(title: title, action: #selector(menuPathSelected(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url.path
            let icon = FileIconCache.shared.icon(forPath: url.path, pointSize: 15)
            item.image = icon
            menu.addItem(item)
        }
        presentMenu(menu, relativeTo: sender)
    }

    @objc private func showShelfMenu(_ sender: NSButton) {
        let shelfItems = FileShelfService.shared.items
        var menuItems: [GlassMorphMenuItem] = []
        menuItems.append(.sectionHeader(L("文件暂存架 · 点击直达", "File Shelf · Jump to Item")))
        if shelfItems.isEmpty {
            menuItems.append(.action(
                title: L("暂存架当前为空", "File Shelf is empty"),
                symbol: "tray",
                isEnabled: false
            ) {})
        } else {
            for item in shelfItems.prefix(12) {
                let targetPath = item.url.path
                let parentName = item.url.deletingLastPathComponent().lastPathComponent
                menuItems.append(.action(
                    title: item.url.lastPathComponent,
                    subtitle: parentName.isEmpty ? targetPath : parentName,
                    symbol: item.url.hasDirectoryPath ? "folder.fill" : "doc.fill",
                    trailingHint: item.cachedIsDirectory == false
                        ? item.cachedFileSize.map { FileItem.formattedSize($0) }
                        : nil
                ) { [weak self] in
                    FinderHaptics.tap()
                    self?.pathField.stringValue = targetPath
                    self?.onSubmitPath?(targetPath)
                })
            }
        }
        isPresentingMenu = true
        GlassMorphMenu.present(items: menuItems, from: sender, preferredWidth: 268, alignment: .trailing) { [weak self] in
            self?.isPresentingMenu = false
        }
    }

    @objc private func showFavoritesMenu(_ sender: NSButton) {
        let entries = SidebarViewController.resolvedFavoriteEntries()
        let menu = NSMenu()
        if entries.isEmpty {
            let empty = NSMenuItem(title: L("暂无收藏目录", "No Favorites"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for fav in entries {
                let item = NSMenuItem(title: "\(fav.title)  (\(fav.url.path))", action: #selector(menuPathSelected(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = fav.url.path
                let icon = FileIconCache.shared.icon(forPath: fav.url.path, pointSize: 15)
                item.image = icon
                menu.addItem(item)
            }
        }
        presentMenu(menu, relativeTo: sender)
    }

    @objc private func showRecentsMenu(_ sender: NSButton) {
        let recents = AppStorage.fileDialogRecentPaths
        let menu = NSMenu()
        if recents.isEmpty {
            let empty = NSMenuItem(title: L("暂无最近跳转路径", "No Recent Paths"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for path in recents {
                let name = URL(fileURLWithPath: path).lastPathComponent
                let item = NSMenuItem(title: "\(name)  (\(path))", action: #selector(menuPathSelected(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = path
                let icon = FileIconCache.shared.icon(forPath: path, pointSize: 15)
                item.image = icon
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let clear = NSMenuItem(title: L("清空最近路径", "Clear Recent Paths"), action: #selector(clearRecentsClicked), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        presentMenu(menu, relativeTo: sender)
    }

    private func presentMenu(_ menu: NSMenu, relativeTo sender: NSButton) {
        isPresentingMenu = true
        defer { isPresentingMenu = false }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    @objc private func menuPathSelected(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String, !path.isEmpty else { return }
        pathField.stringValue = path
        onSubmitPath?(path)
    }

    @objc private func clearRecentsClicked() {
        AppStorage.fileDialogRecentPaths = []
    }

    private func submitCurrentPath() {
        let raw = (pathField.currentEditor()?.string ?? pathField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        onSubmitPath?(raw)
    }

    // MARK: - NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === pathField else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            submitCurrentPath()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            makeFirstResponder(nil)
            onCancelFocus?()
            return true
        default:
            return false
        }
    }
}

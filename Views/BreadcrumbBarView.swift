import AppKit
import Foundation

final class BreadcrumbBarView: NSView, NSTextFieldDelegate {
    var onNavigate: ((URL) -> Void)?
    var onActivatePane: (() -> Void)?

    private var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var virtualTitle: String?
    private var isActivePane: Bool = false

    private let emptySpaceButton = NSButton()
    private let componentStrip = NSView()
    private var components: [NSView] = []
    private let pathInputField = NSTextField()
    private var isEditingPath = false
    private var editingGeneration: UInt64 = 0
    private var editorHasFocus = false
    private var outsideClickMonitor: Any?
    private struct LayoutPlan: Equatable {
        let capacity: Int
        let leadingDisclosure: Bool
        let trailingDisclosure: Bool
    }
    private var lastPlan: LayoutPlan?
    private var widthHint: CGFloat?
    private static let targetSide: CGFloat = 24
    private static let blankWidth: CGFloat = 28
    private static let componentSpacing: CGFloat = 3

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    deinit {
        removeOutsideClickMonitor()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 28)
    }

    private func setupUI() {
        wantsLayer = true
        layer?.masksToBounds = true

        emptySpaceButton.title = ""
        emptySpaceButton.isBordered = false
        emptySpaceButton.refusesFirstResponder = true
        emptySpaceButton.wantsLayer = true
        emptySpaceButton.layer?.cornerRadius = LiquidGlassTokens.Radius.small
        emptySpaceButton.layer?.cornerCurve = .continuous
        emptySpaceButton.layer?.borderWidth = 0
        emptySpaceButton.target = self
        emptySpaceButton.action = #selector(emptySpaceClicked)
        emptySpaceButton.toolTip = L("单击此处输入或修改路径 (⌘L)", "Click here to edit path (⌘L)")
        emptySpaceButton.setAccessibilityIdentifier("breadcrumb.editPath")
        emptySpaceButton.setAccessibilityLabel(L("编辑路径", "Edit Path"))
        emptySpaceButton.translatesAutoresizingMaskIntoConstraints = false

        componentStrip.wantsLayer = true
        componentStrip.layer?.masksToBounds = true

        pathInputField.isHidden = true
        pathInputField.isEditable = true
        pathInputField.isSelectable = true
        pathInputField.isEnabled = true
        pathInputField.drawsBackground = true
        pathInputField.backgroundColor = .textBackgroundColor
        pathInputField.textColor = .labelColor
        pathInputField.font = .systemFont(ofSize: 12)
        pathInputField.bezelStyle = .roundedBezel
        pathInputField.focusRingType = .default
        pathInputField.usesSingleLineMode = true
        (pathInputField.cell as? NSTextFieldCell)?.isScrollable = true
        pathInputField.delegate = self
        pathInputField.placeholderString = L("输入或粘贴路径后按回车 (例如 ~/Documents)", "Type or paste a path and press Return (e.g. ~/Documents)")
        pathInputField.setAccessibilityLabel(L("文件夹路径", "Folder Path"))
        pathInputField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(emptySpaceButton)
        addSubview(componentStrip)
        addSubview(pathInputField)

        NSLayoutConstraint.activate([
            emptySpaceButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            emptySpaceButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptySpaceButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            emptySpaceButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            heightAnchor.constraint(greaterThanOrEqualToConstant: 26),

            pathInputField.leadingAnchor.constraint(equalTo: leadingAnchor),
            pathInputField.trailingAnchor.constraint(equalTo: trailingAnchor),
            pathInputField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        updateActiveAppearance()
    }

    func setActive(_ active: Bool) {
        guard isActivePane != active else { return }
        isActivePane = active
        for case let button as NSButton in components where button.identifier?.rawValue == "breadcrumb.current" {
            button.font = .systemFont(ofSize: 12, weight: active ? .semibold : .medium)
        }
        // Selection only changes the surrounding pane appearance. Keep the
        // actual buttons mounted so an inactive pane can open its folder menu
        // on that very first click (the menu anchor must remain in the window).
        updateActiveAppearance()
    }

    func refreshLocalization() {
        emptySpaceButton.toolTip = L("单击此处输入或修改路径 (⌘L)", "Click here to edit path (⌘L)")
        emptySpaceButton.setAccessibilityLabel(L("编辑路径", "Edit Path"))
        pathInputField.setAccessibilityLabel(L("文件夹路径", "Folder Path"))
        pathInputField.placeholderString = L("输入或粘贴路径后按回车 (例如 ~/Documents)", "Type or paste a path and press Return (e.g. ~/Documents)")
        if !isEditingPath {
            rebuildBreadcrumbs()
        }
    }

    private func updateActiveAppearance() {
        emptySpaceButton.layer?.backgroundColor = NSColor.clear.cgColor
        emptySpaceButton.layer?.borderColor = NSColor.clear.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateActiveAppearance()
    }

    func update(url: URL) {
        virtualTitle = nil
        currentURL = url.standardizedFileURL
        exitEditMode()
        rebuildBreadcrumbs()
    }

    func updateVirtual(title: String) {
        virtualTitle = title
        exitEditMode()
        rebuildBreadcrumbs()
    }

    @objc private func emptySpaceClicked() {
        // Blank space has no competing navigation action.
        beginEditingPath()
    }

    func beginEditingPath() {
        guard !isEditingPath else { return }
        isEditingPath = true
        editingGeneration &+= 1
        let generation = editingGeneration
        editorHasFocus = false
        onActivatePane?()
        emptySpaceButton.isHidden = true
        componentStrip.isHidden = true
        pathInputField.isHidden = false
        pathInputField.stringValue = currentURL.path
        layoutSubtreeIfNeeded()
        installOutsideClickMonitor()

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isEditingPath, self.editingGeneration == generation else { return }
            // selectText is NSTextField's native entry into its shared
            // field editor; makeFirstResponder alone may focus the control
            // without starting text editing.
            self.pathInputField.selectText(nil)
            self.editorHasFocus = self.pathInputField.currentEditor() != nil
        }
    }

    private func exitEditMode() {
        removeOutsideClickMonitor()
        guard isEditingPath || !pathInputField.isHidden else { return }
        isEditingPath = false
        editingGeneration &+= 1
        editorHasFocus = false
        if let editor = pathInputField.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(nil)
        }
        pathInputField.isHidden = true
        emptySpaceButton.isHidden = false
        componentStrip.isHidden = false
        if lastPlan != layoutPlan(for: effectiveWidth) { rebuildBreadcrumbs() }
        else { layoutComponents() }
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.isEditingPath else { return event }
            // If click happens in another window or outside pathInputField bounds, immediately restore breadcrumbs!
            if event.window !== self.window {
                self.exitEditMode()
                return event
            }
            let localPoint = self.pathInputField.convert(event.locationInWindow, from: nil)
            if !self.pathInputField.bounds.contains(localPoint) {
                self.exitEditMode()
            }
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    /// Always leave a genuine trailing edit target. At compact widths,
    /// remove ancestors/disclosures before shrinking native click targets.
    private func layoutPlan(for width: CGFloat) -> LayoutPlan {
        let available = max(0, width - 4 - Self.blankWidth)
        let step = Self.targetSide + Self.componentSpacing
        guard available >= Self.targetSide else {
            return LayoutPlan(capacity: 0, leadingDisclosure: false, trailingDisclosure: false)
        }
        let trailing = available >= 2 * step - Self.componentSpacing
        let leading = available >= 3 * step - Self.componentSpacing
        let reserved = (leading ? step : 0) + (trailing ? step : 0)
        let capacity = max(1, min(4, Int((available + Self.componentSpacing - reserved + step) / (2 * step))))
        return LayoutPlan(capacity: capacity, leadingDisclosure: leading, trailingDisclosure: trailing)
    }

    /// A shared toolbar can supply its conservative available space before
    /// Auto Layout computes the window minimum on a width shrink.
    func setAvailableWidthHint(_ width: CGFloat?) {
        guard widthHint != width else { return }
        widthHint=width
        if !isEditingPath { rebuildBreadcrumbs() }
    }

    private var effectiveWidth: CGFloat {
        if let hint=widthHint { return bounds.width>0 ? min(bounds.width,hint) : hint }
        return bounds.width
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local), !isHiddenOrHasHiddenAncestor else { return nil }
        if !isEditingPath {
            // Blank space is independent of how many components are displayed.
            // Reserve it even during a resize before the next layout pass.
            if local.x >= bounds.maxX - Self.blankWidth { return emptySpaceButton }
            for case let button as NSButton in components.reversed()
                where !button.isHiddenOrHasHiddenAncestor && button.isEnabled {
                if button.convert(button.bounds, to: self).contains(local) {
                    return button
                }
            }
            // Any point that isn't a folder or disclosure edits the path.
            return emptySpaceButton
        }
        return super.hitTest(point)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // The bar can be resized by its enclosing live split without a
        // separate local layout invalidation. Re-evaluate only at breakpoints.
        if componentStrip.superview === self, !isEditingPath {
            if lastPlan != layoutPlan(for: effectiveWidth) { rebuildBreadcrumbs() }
            else { layoutComponents() }
        }
    }

    override func layout() {
        super.layout()
        guard !isEditingPath else { return }
        if lastPlan != layoutPlan(for: effectiveWidth) { rebuildBreadcrumbs() }
        else { layoutComponents() }
    }

    private func appendComponent(_ view: NSView) {
        components.append(view)
        componentStrip.addSubview(view)
    }

    /// Lay out native buttons within the pane's actual width, without
    /// letting a long path's intrinsic width propagate to its parent window.
    private func layoutComponents() {
        let width = max(0, min(bounds.width, effectiveWidth) - 4 - Self.blankWidth)
        componentStrip.frame = NSRect(x: 4, y: 0, width: width, height: bounds.height)
        guard !components.isEmpty else { return }
        if components.count == 1, let label = components.first as? NSTextField {
            label.frame = NSRect(x: 0, y: (bounds.height - label.intrinsicContentSize.height)/2,
                                 width: width, height: label.intrinsicContentSize.height)
            return
        }
        let spacing = Self.componentSpacing * CGFloat(components.count - 1)
        var widths = Array(repeating: Self.targetSide, count: components.count)
        var surplus = max(0, width - spacing - CGFloat(components.count)*Self.targetSide)
        // Prefer the current folder, then the closest visible ancestors.
        for index in components.indices.reversed() {
            guard let button = components[index] as? NSButton, button.title != "▸" else { continue }
            let extra = min(surplus, max(0, button.intrinsicContentSize.width - Self.targetSide))
            widths[index] += extra
            surplus -= extra
        }
        var x: CGFloat = 0
        for (index, component) in components.enumerated() {
            component.frame = NSRect(x: x, y: (bounds.height-Self.targetSide)/2,
                                     width: widths[index], height: Self.targetSide)
            x += widths[index] + Self.componentSpacing
        }
    }

    private func rebuildBreadcrumbs() {
        components.forEach { $0.removeFromSuperview() }
        components.removeAll(keepingCapacity: true)

        let primaryColor: NSColor = .labelColor
        let secondaryColor: NSColor = .secondaryLabelColor
        let chevronColor: NSColor = .secondaryLabelColor

        let plan = layoutPlan(for: effectiveWidth)
        lastPlan = plan
        emptySpaceButton.toolTip = L("单击此处输入或修改路径 (⌘L)", "Click here to edit path (⌘L)") + "\n" + currentURL.path
        if let vTitle = virtualTitle {
            let label = NSTextField(labelWithString: vTitle)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.textColor = primaryColor
            label.lineBreakMode = .byTruncatingMiddle
            appendComponent(label)
            layoutComponents()
            return
        }

        let components = Array(displayComponents(for: currentURL).suffix(plan.capacity))

        if plan.leadingDisclosure, let firstParent = components.first?.url.deletingLastPathComponent(),
           firstParent.standardizedFileURL != components.first?.url.standardizedFileURL {
            appendComponent(makeChevronButton(for: firstParent, color: chevronColor))
        }

        for (idx, item) in components.enumerated() {
            if idx > 0 {
                let prevURL = components[idx - 1].url
                appendComponent(makeChevronButton(for: prevURL, color: chevronColor))
            }

            let isLast = (idx == components.count - 1)
            let button = NSButton(title: item.title, target: self, action: #selector(breadcrumbClicked(_:)))
            button.isBordered = false
            button.bezelStyle = .inline
            button.font = .systemFont(ofSize: 12, weight: isLast ? (isActivePane ? .semibold : .medium) : .regular)
            button.contentTintColor = isLast ? primaryColor : secondaryColor
            button.toolTip = item.url.path
            if isLast { button.identifier = NSUserInterfaceItemIdentifier("breadcrumb.current") }
            button.setAccessibilityLabel(item.title)
            button.representedObject = item.url
            button.cell?.lineBreakMode = .byTruncatingMiddle

            if idx == 0 || isLast {
                // Path-specific icons keep 桌面 / 下载 / 文稿 / 个人 and volume glyphs.
                // Loaded asynchronously so SMB/cloud paths never block the main thread.
                let path = item.url.path
                let icon = FileIconCache.shared.asyncIcon(forPath: path, pointSize: 14) { [weak button] in
                    if let loaded = FileIconCache.shared.cachedIcon(forKey: path, pointSize: 14) {
                        button?.image = loaded
                    }
                }
                button.image = icon
                button.imagePosition = .imageLeading
            }
            appendComponent(button)
        }

        if plan.trailingDisclosure {
            appendComponent(makeChevronButton(for: currentURL, color: chevronColor))
        }
        layoutComponents()
    }

    private func makeChevronButton(for directoryURL: URL, color: NSColor) -> NSButton {
        let btn = NSButton(title: "▸", target: self, action: #selector(chevronClicked(_:)))
        btn.isBordered = false
        btn.bezelStyle = .inline
        btn.font = .systemFont(ofSize: 10, weight: .semibold)
        btn.contentTintColor = color
        btn.representedObject = directoryURL
        btn.toolTip = L("浏览子文件夹", "Browse subfolders") + " · " + directoryURL.path
        btn.setAccessibilityLabel(L("浏览 \(directoryURL.lastPathComponent) 的子文件夹", "Browse subfolders of \(directoryURL.lastPathComponent)"))
        return btn
    }

    @objc private func chevronClicked(_ sender: NSButton) {
        onActivatePane?()
        guard let dirURL = sender.representedObject as? URL else { return }
        let fm = FileManager.default
        let contents = (try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let subdirs = contents.filter { url in
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            return (vals?.isDirectory ?? false) && !(vals?.isPackage ?? false)
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        var items: [GlassMorphMenuItem] = []
        if subdirs.isEmpty {
            items.append(.action(
                title: L("无子文件夹", "No subfolders"),
                symbol: "folder",
                isEnabled: false,
                handler: {}
            ))
        } else {
            for sub in subdirs.prefix(40) {
                let title = localizedName(for: sub, fallback: sub.lastPathComponent)
                let icon = FileIconCache.shared.icon(forPath: sub.path, pointSize: 15)
                let isCurrent = sub.standardizedFileURL == currentURL
                items.append(.action(
                    title: title,
                    image: icon,
                    isSelected: isCurrent
                ) { [weak self] in
                    self?.onNavigate?(sub)
                })
            }
        }

        GlassMorphMenu.present(items: items, from: sender, preferredWidth: 232, alignment: .leading)
    }

    private func displayComponents(for url: URL) -> [(title: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let std = url.standardizedFileURL

        if std.path == home.path {
            return [(home.lastPathComponent, home)]
        }

        if std.path.hasPrefix(home.path + "/") {
            let relPath = String(std.path.dropFirst(home.path.count + 1))
            let parts = relPath.split(separator: "/").map(String.init)
            var result: [(String, URL)] = [(home.lastPathComponent, home)]
            var running = home
            for part in parts {
                running.appendPathComponent(part)
                result.append((localizedName(for: running, fallback: part), running))
            }
            if result.count > 4 {
                return Array(result.suffix(4))
            }
            return result
        }

        var result: [(String, URL)] = []
        let pathComponents = std.pathComponents
        var running = URL(fileURLWithPath: "/")
        for (i, comp) in pathComponents.enumerated() {
            if i == 0 && comp == "/" {
                result.append(("Macintosh HD", running))
            } else {
                running.appendPathComponent(comp)
                result.append((localizedName(for: running, fallback: comp), running))
            }
        }
        if result.count > 4 {
            return Array(result.suffix(4))
        }
        return result
    }

    private func localizedName(for url: URL, fallback: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        if url.deletingLastPathComponent().standardizedFileURL == home {
            switch fallback {
            case "Desktop": return L("桌面", "Desktop")
            case "Documents": return L("文稿", "Documents")
            case "Downloads": return "Downloads"
            case "Movies": return L("影片", "Movies")
            case "Music": return L("音乐", "Music")
            case "Pictures": return L("图片", "Pictures")
            default: break
            }
        }
        return fallback
    }

    @objc private func breadcrumbClicked(_ sender: NSButton) {
        guard let url = sender.representedObject as? URL else { return }
        // Clicking an ancestor navigates on the first mouse-up, with no
        // double-click timer or speculative history changes. The current
        // folder has nowhere to navigate; it is another edit target.
        if virtualTitle == nil && url.standardizedFileURL == currentURL {
            beginEditingPath()
        } else {
            onActivatePane?()
            onNavigate?(url)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let raw = textView.string
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !raw.isEmpty else { NSSound.beep(); return true }
            let expanded = (raw as NSString).expandingTildeInPath
            let target = URL(fileURLWithPath: expanded)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir) {
                exitEditMode()
                if isDir.boolValue {
                    onNavigate?(target)
                } else {
                    onNavigate?(target.deletingLastPathComponent())
                }
            } else {
                NSSound.beep()
            }
            return true
        } else if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            exitEditMode()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard isEditingPath, editorHasFocus else { return }
        let generation = editingGeneration
        // AppKit can send an end notification while handing off the shared
        // field editor. Decide after that handoff, not using a time threshold.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isEditingPath, self.editingGeneration == generation else { return }
            if let editor = self.pathInputField.currentEditor(), self.window?.firstResponder === editor { return }
            self.exitEditMode()
        }
    }
}

private var representedObjectKey: UInt8 = 0
private extension NSButton {
    var representedObject: Any? {
        get { objc_getAssociatedObject(self, &representedObjectKey) }
        set { objc_setAssociatedObject(self, &representedObjectKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

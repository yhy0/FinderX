import AppKit
import Foundation

/// Retain native button tracking/keyboard/VoiceOver actions while exposing
/// the click count of a real pointer action. A second mouse-down cancels
/// the pending single action before native tracking waits for mouse-up.
private final class BreadcrumbPointerButton: NSButton {
    private(set) var pointerClickCount: Int?
    private(set) var pointerDownTimestamp: TimeInterval?
    var onDoubleMouseDown: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        pointerClickCount = event.clickCount
        pointerDownTimestamp = event.timestamp
        if event.clickCount >= 2 { onDoubleMouseDown?() }
        defer { pointerClickCount = nil; pointerDownTimestamp = nil }
        super.mouseDown(with: event)
    }
}

final class BreadcrumbBarView: NSView, NSTextFieldDelegate {
    var onNavigate: ((URL) -> Void)?
    var onActivatePane: (() -> Void)?

    private var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var virtualTitle: String?
    private var isActivePane: Bool = false

    private let emptySpaceButton = BreadcrumbPointerButton()
    private let stackView = NSStackView()
    private let pathInputField = NSTextField()
    private var isEditingPath = false
    private var editingStartedAt: Date = .distantPast
    private var outsideClickMonitor: Any?
    private var lastComponentCapacity = 1
    private var lastLeadingDisclosure = false
    private var widthHint: CGFloat?
    private var pendingNavigation: DispatchWorkItem?
    private var navigationGeneration: UInt64 = 0
    private static let targetSide: CGFloat = 24

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    deinit {
        pendingNavigation?.cancel()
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
        emptySpaceButton.onDoubleMouseDown = { [weak self] in self?.cancelPendingNavigation() }
        emptySpaceButton.toolTip = L("双击此处输入或修改路径 (⌘L)", "Double-click here to edit path (⌘L)")
        emptySpaceButton.setAccessibilityIdentifier("breadcrumb.editPath")
        emptySpaceButton.setAccessibilityLabel(L("编辑路径", "Edit Path"))
        emptySpaceButton.translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 1
        stackView.setHuggingPriority(.required, for: .horizontal)
        stackView.translatesAutoresizingMaskIntoConstraints = false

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
        addSubview(stackView)
        addSubview(pathInputField)

        NSLayoutConstraint.activate([
            emptySpaceButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            emptySpaceButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptySpaceButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            emptySpaceButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            heightAnchor.constraint(greaterThanOrEqualToConstant: 26),

            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            stackView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 1),
            stackView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -1),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathInputField.leadingAnchor.constraint(equalTo: leadingAnchor),
            pathInputField.trailingAnchor.constraint(equalTo: trailingAnchor),
            pathInputField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        updateActiveAppearance()
    }

    func setActive(_ active: Bool) {
        guard isActivePane != active else { return }
        isActivePane = active
        updateActiveAppearance()
        if !isEditingPath {
            rebuildBreadcrumbs()
        }
    }

    func refreshLocalization() {
        emptySpaceButton.toolTip = L("双击此处输入或修改路径 (⌘L)", "Double-click here to edit path (⌘L)")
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancelPendingNavigation() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateActiveAppearance()
    }

    func update(url: URL) {
        cancelPendingNavigation()
        virtualTitle = nil
        currentURL = url.standardizedFileURL
        exitEditMode()
        rebuildBreadcrumbs()
    }

    func updateVirtual(title: String) {
        cancelPendingNavigation()
        virtualTitle = title
        exitEditMode()
        rebuildBreadcrumbs()
    }

    @objc private func emptySpaceClicked() {
        // A single click between labels only activates the pane. Keyboard
        // and accessibility activation of the explicit Edit Path button
        // remain immediate; pointer editing is exclusively a double-click.
        if emptySpaceButton.pointerClickCount == 1 {
            onActivatePane?()
            return
        }
        beginEditingPath()
    }

    private func cancelPendingNavigation() {
        navigationGeneration &+= 1
        pendingNavigation?.cancel()
        pendingNavigation = nil
    }

    func beginEditingPath() {
        cancelPendingNavigation()
        isEditingPath = true
        editingStartedAt = Date()
        onActivatePane?()
        emptySpaceButton.isHidden = true
        stackView.isHidden = true
        pathInputField.isHidden = false
        pathInputField.stringValue = currentURL.path
        layoutSubtreeIfNeeded()
        installOutsideClickMonitor()

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isEditingPath else { return }
            self.window?.makeFirstResponder(self.pathInputField)
        }
    }

    private func exitEditMode() {
        removeOutsideClickMonitor()
        guard isEditingPath || !pathInputField.isHidden else { return }
        isEditingPath = false
        if let editor = pathInputField.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(nil)
        }
        pathInputField.isHidden = true
        emptySpaceButton.isHidden = false
        stackView.isHidden = false
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.isEditingPath else { return event }
            if Date().timeIntervalSince(self.editingStartedAt) < 0.12 {
                return event
            }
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

    /// Each component and its adjacent disclosure action has a genuine
    /// 24pt hit region. At narrow pane widths reduce ancestors, not target
    /// sizes; the leading disclosure still reaches sibling folders and
    /// Cmd-L still exposes the complete path.
    private func componentCapacity(for width: CGFloat) -> Int {
        guard width > 0 else { return 1 }
        // n components + up to n+1 disclosures, 1pt gaps and 4pt margins.
        return max(1, min(4, Int(max(0, width - 32) / 50)))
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
            // AppKit's stack view can temporarily have a stale/undersized
            // hit-test frame while displaying its arranged children (initial
            // pane layout and resize). Prefer the exact displayed native
            // control rects over the full-width transparent editing surface.
            for case let button as NSButton in stackView.arrangedSubviews.reversed()
                where !button.isHiddenOrHasHiddenAncestor && button.isEnabled {
                if button.convert(button.bounds, to: self).contains(local) {
                    return button
                }
            }
        }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        let capacity = componentCapacity(for: effectiveWidth)
        if (capacity != lastComponentCapacity || (effectiveWidth >= 82) != lastLeadingDisclosure), !isEditingPath {
            rebuildBreadcrumbs()
        }
    }

    private func rebuildBreadcrumbs() {
        stackView.arrangedSubviews.forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let primaryColor: NSColor = .labelColor
        let secondaryColor: NSColor = .secondaryLabelColor
        let chevronColor: NSColor = .secondaryLabelColor

        if let vTitle = virtualTitle {
            let label = NSTextField(labelWithString: vTitle)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.textColor = primaryColor
            stackView.addArrangedSubview(label)
            return
        }

        lastComponentCapacity = componentCapacity(for: effectiveWidth)
        lastLeadingDisclosure = effectiveWidth >= 82
        let components = Array(displayComponents(for: currentURL).suffix(lastComponentCapacity))

        if lastLeadingDisclosure, let firstParent = components.first?.url.deletingLastPathComponent(),
           firstParent.standardizedFileURL != components.first?.url.standardizedFileURL {
            stackView.addArrangedSubview(makeChevronButton(for: firstParent, color: chevronColor))
        }

        for (idx, item) in components.enumerated() {
            if idx > 0 {
                let prevURL = components[idx - 1].url
                stackView.addArrangedSubview(makeChevronButton(for: prevURL, color: chevronColor))
            }

            let isLast = (idx == components.count - 1)
            let button = BreadcrumbPointerButton(title: item.title, target: self, action: #selector(breadcrumbClicked(_:)))
            button.onDoubleMouseDown = { [weak self] in self?.cancelPendingNavigation() }
            button.isBordered = false
            button.bezelStyle = .inline
            button.font = .systemFont(ofSize: 12, weight: isLast ? .medium : .regular)
            button.contentTintColor = isLast ? primaryColor : secondaryColor
            button.toolTip = item.url.path
            button.setAccessibilityLabel(item.title)
            button.representedObject = item.url
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            if idx == 0 || isLast {
                let icon = FileIconCache.shared.icon(forPath: item.url.path, pointSize: 14)
                button.image = icon
                button.imagePosition = .imageLeading
            }
            stackView.addArrangedSubview(button)
            let targetWidth = button.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.targetSide)
            targetWidth.priority = NSLayoutConstraint.Priority(999)
            targetWidth.isActive = true
            button.heightAnchor.constraint(equalToConstant: Self.targetSide).isActive = true
        }

        stackView.addArrangedSubview(makeChevronButton(for: currentURL, color: chevronColor))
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
        let targetWidth = btn.widthAnchor.constraint(equalToConstant: Self.targetSide)
        targetWidth.priority = NSLayoutConstraint.Priority(999)
        targetWidth.isActive = true
        btn.heightAnchor.constraint(equalToConstant: Self.targetSide).isActive = true
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        return btn
    }

    @objc private func chevronClicked(_ sender: NSButton) {
        cancelPendingNavigation()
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
        let pointer = sender as? BreadcrumbPointerButton
        let count = pointer?.pointerClickCount
        let pointerDown = pointer?.pointerDownTimestamp
        cancelPendingNavigation()
        if let count, count >= 2 {
            // Keep the original full path. The first click of this gesture
            // has not mutated navigation/history.
            beginEditingPath()
            return
        }
        let generation = navigationGeneration
        let originalURL = currentURL
        onActivatePane?()
        guard count == 1 else {
            onNavigate?(url)
            return
        }
        // Exclusive single/double-click gestures require the OS double-click
        // interval. Don't navigate and then roll back on a double-click.
        let action = DispatchWorkItem { [weak self] in
            guard let self, self.navigationGeneration == generation,
                  self.currentURL == originalURL, self.virtualTitle == nil,
                  !self.isEditingPath, !self.isHiddenOrHasHiddenAncestor else { return }
            self.pendingNavigation = nil
            self.onNavigate?(url)
        }
        pendingNavigation = action
        let elapsed = pointerDown.map { max(0, ProcessInfo.processInfo.systemUptime - $0) } ?? 0
        let remaining = max(0, NSEvent.doubleClickInterval - elapsed)
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: action)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let raw = pathInputField.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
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
        guard isEditingPath else { return }
        if Date().timeIntervalSince(editingStartedAt) < 0.25 {
            return
        }
        exitEditMode()
    }
}

private var representedObjectKey: UInt8 = 0
private extension NSButton {
    var representedObject: Any? {
        get { objc_getAssociatedObject(self, &representedObjectKey) }
        set { objc_setAssociatedObject(self, &representedObjectKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

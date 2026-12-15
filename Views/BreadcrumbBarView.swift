import AppKit
import Foundation

final class BreadcrumbBarView: NSView, NSTextFieldDelegate {
    var onNavigate: ((URL) -> Void)?
    var onActivatePane: (() -> Void)?

    private var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var virtualTitle: String?
    private var isActivePane: Bool = false

    private let emptySpaceButton = NSButton()
    private let stackView = NSStackView()
    private let pathInputField = NSTextField()
    private var isEditingPath = false
    private var editingStartedAt: Date = .distantPast
    private var outsideClickMonitor: Any?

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

    private func setupUI() {
        wantsLayer = true

        emptySpaceButton.title = ""
        emptySpaceButton.isBordered = false
        emptySpaceButton.refusesFirstResponder = true
        emptySpaceButton.wantsLayer = true
        emptySpaceButton.layer?.cornerRadius = 6
        emptySpaceButton.layer?.cornerCurve = .continuous
        emptySpaceButton.layer?.borderWidth = 0.5
        emptySpaceButton.target = self
        emptySpaceButton.action = #selector(emptySpaceClicked)
        emptySpaceButton.toolTip = L("点击此处输入或修改路径 (⌘L)", "Click here to edit path (⌘L)")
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
        pathInputField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(emptySpaceButton)
        addSubview(stackView)
        addSubview(pathInputField)

        NSLayoutConstraint.activate([
            emptySpaceButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            emptySpaceButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptySpaceButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            emptySpaceButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathInputField.leadingAnchor.constraint(equalTo: leadingAnchor),
            pathInputField.trailingAnchor.constraint(equalTo: trailingAnchor),
            pathInputField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        updateActiveAppearance()
    }

    func setActive(_ active: Bool) {
        isActivePane = active
        updateActiveAppearance()
        if !isEditingPath {
            rebuildBreadcrumbs()
        }
    }

    func refreshLocalization() {
        emptySpaceButton.toolTip = L("点击此处输入或修改路径 (⌘L)", "Click here to edit path (⌘L)")
        pathInputField.placeholderString = L("输入或粘贴路径后按回车 (例如 ~/Documents)", "Type or paste a path and press Return (e.g. ~/Documents)")
        if !isEditingPath {
            rebuildBreadcrumbs()
        }
    }

    private func updateActiveAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isDark {
                emptySpaceButton.layer?.backgroundColor = NSColor.white.withAlphaComponent(isActivePane ? 0.08 : 0.045).cgColor
                emptySpaceButton.layer?.borderColor = NSColor.white.withAlphaComponent(isActivePane ? 0.12 : 0.07).cgColor
            } else {
                emptySpaceButton.layer?.backgroundColor = NSColor.white.withAlphaComponent(isActivePane ? 0.52 : 0.30).cgColor
                emptySpaceButton.layer?.borderColor = NSColor.black.withAlphaComponent(isActivePane ? 0.08 : 0.05).cgColor
            }
        }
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
        beginEditingPath()
    }

    func beginEditingPath() {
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

    private func rebuildBreadcrumbs() {
        stackView.arrangedSubviews.forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let primaryColor: NSColor = .labelColor
        let secondaryColor: NSColor = .secondaryLabelColor
        let chevronColor: NSColor = .tertiaryLabelColor

        if let vTitle = virtualTitle {
            let label = NSTextField(labelWithString: vTitle)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = primaryColor
            stackView.addArrangedSubview(label)
            return
        }

        let components = displayComponents(for: currentURL)

        if let firstParent = components.first?.url.deletingLastPathComponent(),
           firstParent.standardizedFileURL != components.first?.url.standardizedFileURL {
            stackView.addArrangedSubview(makeChevronButton(for: firstParent, color: chevronColor))
        }

        for (idx, item) in components.enumerated() {
            if idx > 0 {
                let prevURL = components[idx - 1].url
                stackView.addArrangedSubview(makeChevronButton(for: prevURL, color: chevronColor))
            }

            let isLast = (idx == components.count - 1)
            let button = NSButton(title: item.title, target: self, action: #selector(breadcrumbClicked(_:)))
            button.isBordered = false
            button.bezelStyle = .inline
            button.font = .systemFont(ofSize: 12, weight: isLast ? .medium : .regular)
            button.contentTintColor = isLast ? primaryColor : secondaryColor
            button.toolTip = item.url.path
            button.representedObject = item.url
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            if idx == 0 || isLast {
                let icon = NSWorkspace.shared.icon(forFile: item.url.path)
                icon.size = NSSize(width: 14, height: 14)
                button.image = icon
                button.imagePosition = .imageLeading
            }
            stackView.addArrangedSubview(button)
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
        btn.toolTip = L("浏览子文件夹", "Browse subfolders")
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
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

        let menu = NSMenu()
        if subdirs.isEmpty {
            let empty = NSMenuItem(title: L("无子文件夹", "No subfolders"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for sub in subdirs.prefix(40) {
                let item = NSMenuItem(title: localizedName(for: sub, fallback: sub.lastPathComponent), action: #selector(dropdownFolderClicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = sub
                let icon = NSWorkspace.shared.icon(forFile: sub.path)
                icon.size = NSSize(width: 15, height: 15)
                item.image = icon
                if sub.standardizedFileURL == currentURL {
                    item.state = .on
                }
                menu.addItem(item)
            }
        }

        let origin = NSPoint(x: 0, y: sender.bounds.height + 2)
        menu.popUp(positioning: nil, at: origin, in: sender)
    }

    @objc private func dropdownFolderClicked(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onNavigate?(url)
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
        onActivatePane?()
        if let url = sender.representedObject as? URL {
            onNavigate?(url)
        }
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

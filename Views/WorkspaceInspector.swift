import AppKit

@MainActor
final class WorkspaceInspector: NSObject, NSPopoverDelegate {
    let button = NSButton()
    private weak var split: NSSplitViewController?
    private weak var pane: FilePaneViewController?
    private let dock = NSViewController()
    private lazy var dockItem = NSSplitViewItem(viewController: dock)
    private let content = InspectorContentView()
    private var popover: NSPopover?
    private var visible = false
    private let dockMinimumWidth: CGFloat

    init(dockMinimumWidth: CGFloat) {
        self.dockMinimumWidth = dockMinimumWidth
        super.init()
        button.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: L("检查器", "Inspector"))
        button.imagePosition = .imageOnly
        button.bezelStyle = .texturedRounded
        button.toolTip = L("显示或隐藏检查器", "Show or Hide Inspector")
        button.target = self
        button.action = #selector(toggle)

        dock.view = NSView()
        dockItem.minimumThickness = 258
        dockItem.maximumThickness = 302
        dockItem.canCollapse = true
        dockItem.isCollapsed = true
    }

    func attach(to split: NSSplitViewController) {
        self.split = split
        split.addSplitViewItem(dockItem)
    }

    func update(for pane: FilePaneViewController) {
        self.pane = pane
        guard visible else { return }
        content.display(pane)
    }

    func windowResized() {
        if visible { present() }
    }

    @objc private func toggle() {
        visible.toggle()
        if visible {
            present()
            if let pane { content.display(pane) }
        } else {
            close()
        }
        updateButton()
    }

    private func present() {
        guard let split, let window = split.view.window else { return }
        if window.contentLayoutRect.width >= dockMinimumWidth {
            closePopover()
            if content.superview !== dock.view { install(in: dock.view) }
            dockItem.isCollapsed = false
        } else {
            dockItem.isCollapsed = true
            guard popover?.isShown != true else { return }
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 285, height: 380))
            install(in: controller.view)
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentSize = NSSize(width: 285, height: 380)
            popover.contentViewController = controller
            popover.delegate = self
            self.popover = popover
            if button.window != nil {
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            } else {
                let anchor = NSRect(x: split.view.bounds.maxX - 20, y: split.view.bounds.maxY - 35, width: 10, height: 12)
                popover.show(relativeTo: anchor, of: split.view, preferredEdge: .minX)
            }
        }
    }

    private func install(in container: NSView) {
        content.removeFromSuperview()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }

    private func closePopover() {
        let closing = popover
        popover = nil
        closing?.close()
    }

    private func close() {
        closePopover()
        dockItem.isCollapsed = true
        content.clear()
    }

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        popover = nil
        visible = false
        content.clear()
        updateButton()
    }

    private func updateButton() {
        button.contentTintColor = visible ? .controlAccentColor : nil
        button.setAccessibilityValue(visible ? 1 : 0)
    }
}

private final class InspectorResultButton: NSButton {
    var entry: DirectorySpaceReport.Entry?
}

@MainActor
private final class InspectorContentView: NSView {
    private let stack = NSStackView()
    private weak var pane: FilePaneViewController?
    private var thumbnailCancellation: (() -> Void)?
    private var filePreview: FileItem?
    private var thumbnailImage: NSImage?
    private var imageView: NSImageView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let surface = NSVisualEffectView()
        surface.blendingMode = .withinWindow
        surface.material = .sidebar
        surface.state = .followsWindowActiveState
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let document = NSView()
        scroll.documentView = document
        for view in [surface, scroll, stack] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(surface)
        addSubview(scroll)
        document.addSubview(stack)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 13),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -13),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 13),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -13)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func clear() {
        updateThumbnail(nil)
        pane = nil
    }

    func display(_ pane: FilePaneViewController) {
        self.pane = pane
        let items = pane.selectedFileItems()
        let selected = items.count == 1 ? items.first : nil
        updateThumbnail(selected)
        imageView = nil
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        switch items.count {
        case 0: showFolder(pane)
        case 1:
            if let selected { showItem(selected, measurement: pane.selectedSpaceEntries.first) }
        default: showSelection(items, measured: pane.selectedSpaceEntries, isSpace: pane.browsingMode == .space)
        }
    }

    private func showFolder(_ pane: FilePaneViewController) {
        title(pane.paneMode.displayTitle)
        guard case .directory = pane.paneMode else {
            note(L("选择文件以查看详情。", "Select a file to view its details."))
            return
        }
        note(pane.currentDirectory.path)
        let analysis = pane.spaceAnalysis
        if let report = analysis.report {
            section(L("空间用量", "Space Usage"))
            note(report.summary)
            for entry in report.ranking(.children).entries.prefix(5) {
                let button = InspectorResultButton(title: "\(entry.url.lastPathComponent)  ·  \(entry.measuredSize)",
                                                 target: self, action: #selector(selectResult(_:)))
                button.entry = entry
                button.toolTip = entry.url.path
                button.bezelStyle = .inline
                button.alignment = .left
                button.lineBreakMode = .byTruncatingMiddle
                add(button)
            }
            if analysis.stale { note(L("目录已变化，可重新扫描。", "The folder changed. Rescan to update.")) }
        } else if let progress = analysis.progress {
            note(L("正在扫描… 已读取 \(progress.files) 个文件", "Scanning… \(progress.files) files read"))
        }
        action(L("查看空间用量", "Show Space Usage"), #selector(showSpace))
    }

    private func showItem(_ item: FileItem, measurement: DirectorySpaceReport.Entry?) {
        let image = NSImageView(image: thumbnailImage ?? NSWorkspace.shared.icon(forFile: item.url.path))
        image.imageScaling = .scaleProportionallyUpOrDown
        image.heightAnchor.constraint(equalToConstant: 120).isActive = true
        add(image)
        imageView = image
        title(item.name)
        section(L("详情", "Details"))
        row(L("种类", "Kind"), item.kindDescription)
        if let size = item.fileSize {
            row(L("文件大小", "File Size"), FileItem.formattedSize(size))
        } else if let bytes = FolderSizeCalculator.shared.cachedSize(for: item.url, modifiedAt: item.modificationDate) {
            row(L("文件大小估算", "Estimated File Size"), FileItem.formattedSize(bytes))
        }
        if let measurement { row(L("占用估算", "Estimated Size"), measurement.measuredSize) }
        if let date = item.modificationDate { row(L("修改时间", "Modified"), FileItem.formattedDate(date)) }
        if let date = item.creationDate { row(L("创建时间", "Created"), FileItem.formattedDate(date)) }
        if !item.tagNames.isEmpty { row(L("标签", "Tags"), item.tagNames.joined(separator: " · ")) }
        section(L("路径", "Path"))
        note(item.url.path)
        let preview = makeButton(L("预览", "Preview"), #selector(previewSelection))
        let locate = makeButton(L("在列表中定位", "Reveal in List"), #selector(revealSelection))
        let buttons = NSStackView(views: [preview, locate])
        buttons.spacing = 6
        buttons.distribution = .fillEqually
        add(buttons)
    }

    private func showSelection(_ items: [FileItem], measured: [DirectorySpaceReport.Entry], isSpace: Bool) {
        title(L("已选择 \(items.count) 项", "\(items.count) Items Selected"))
        let urls = items.map { $0.url.resolvingSymlinksInPath().standardizedFileURL.path }
        let directories = Set(items.enumerated().compactMap { index, item in
            item.isNavigableFolder && !item.isSymlink ? urls[index] : nil
        })
        let independent = items.enumerated().filter { index, _ in
            var parent = URL(fileURLWithPath: urls[index]).deletingLastPathComponent()
            while parent.path != "/" && !parent.path.isEmpty {
                if directories.contains(parent.path) { return false }
                parent.deleteLastPathComponent()
            }
            return true
        }.map(\.element)
        if !isSpace {
            var known = 0
            var bytes: Int64 = 0
            for item in independent {
                if let size = item.fileSize { bytes += size; known += 1 }
            }
            if known > 0 {
                let value = FileItem.formattedSize(bytes)
                row(L("文件大小", "File Size"), known == independent.count ? value : L("至少 \(value)", "At least \(value)"))
            }
        } else {
            let included = Set(independent.map { $0.url.standardizedFileURL })
            let distinct = measured.filter { included.contains($0.url.standardizedFileURL) }
            let bytes = distinct.compactMap(\.bytes).reduce(0, +)
            let value = FileItem.formattedSize(bytes)
            if distinct.contains(where: { $0.bytes != nil }) {
                let incomplete = distinct.count != independent.count || distinct.contains(where: { $0.state != .complete || $0.bytes == nil })
                row(L("占用估算", "Estimated Size"), incomplete ? L("至少 \(value)", "At least \(value)") : value)
            }
        }
        section(L("种类", "Kinds"))
        let kinds = Dictionary(grouping: items, by: \.kindDescription)
        for kind in kinds.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }).prefix(8) {
            row(kind, String(kinds[kind]?.count ?? 0))
        }
        let tags = Dictionary(grouping: items.flatMap { Array(Set($0.tagNames)) }, by: { $0 })
        if !tags.isEmpty {
            section(L("标签", "Tags"))
            for name in tags.keys.sorted().prefix(6) {
                row(name, "\(tags[name]?.count ?? 0)/\(items.count)")
            }
        }
        action(L("预览选中项", "Preview Selection"), #selector(previewSelection))
    }

    private func updateThumbnail(_ item: FileItem?) {
        guard item != filePreview else { return }
        thumbnailCancellation?()
        thumbnailCancellation = nil
        filePreview = item
        thumbnailImage = nil
        if let item {
            thumbnailCancellation = FileThumbnailLoader.load(item, edge: 152, scale: window?.backingScaleFactor ?? 2) { [weak self] image in
                self?.thumbnailImage = image
                self?.imageView?.image = image
            }
        }
    }

    private func title(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = text
        add(label)
    }

    private func section(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        add(label)
    }

    private func note(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.maximumNumberOfLines = 3
        label.textColor = .secondaryLabelColor
        label.isSelectable = true
        label.toolTip = text
        add(label)
    }

    private func row(_ key: String, _ value: String) {
        let name = NSTextField(labelWithString: key)
        name.font = .systemFont(ofSize: 11)
        name.textColor = .secondaryLabelColor
        let field = NSTextField(labelWithString: value)
        field.font = .systemFont(ofSize: 11, weight: .medium)
        field.alignment = .right
        field.lineBreakMode = .byTruncatingMiddle
        field.toolTip = value
        name.setContentHuggingPriority(.required, for: .horizontal)
        add(NSStackView(views: [name, field]))
    }

    private func add(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func makeButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    private func action(_ title: String, _ selector: Selector) {
        add(makeButton(title, selector))
    }

    @objc private func showSpace() { pane?.showSpaceUsage() }

    @objc private func selectResult(_ sender: InspectorResultButton) {
        guard let entry = sender.entry else { return }
        pane?.focusSpaceEntry(entry)
    }

    @objc private func previewSelection() {
        guard let pane else { return }
        pane.quickLookItems(pane.selectedFileItems())
    }

    @objc private func revealSelection() {
        guard let pane, let url = pane.selectedFileItems().first?.url else { return }
        pane.revealInList(url)
    }
}


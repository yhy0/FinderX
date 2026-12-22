import AppKit
import CoreServices
import ImageIO

private final class InspectorPreviewBoxView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        }
    }
}

@MainActor
final class WorkspaceInspector: NSObject, NSPopoverDelegate {
    let button = NSButton()
    private weak var split: NSSplitViewController?
    private weak var pane: FilePaneViewController?
    private weak var spaceTab: SpaceCleanupTabViewController?
    private let dock = NSViewController()
    private lazy var dockItem: NSSplitViewItem = {
        if #available(macOS 14.0, *) {
            return NSSplitViewItem(inspectorWithViewController: dock)
        }
        return NSSplitViewItem(viewController: dock)
    }()
    private let content = InspectorContentView()
    private var popover: NSPopover?
    private var visible = false
    private let dockMinimumWidth: CGFloat

    init(dockMinimumWidth: CGFloat) {
        self.dockMinimumWidth = dockMinimumWidth
        super.init()
        button.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: L("检查器", "Inspector"))
        button.imagePosition = .imageOnly
        if #available(macOS 26, *) {
            button.isBordered = false
        } else {
            button.bezelStyle = .texturedRounded
        }
        button.toolTip = L("显示或隐藏检查器 (⌥⌘I)", "Show or Hide Inspector (⌥⌘I)")
        button.target = self
        button.action = #selector(toggle)

        dock.view = NSView()
        dockItem.minimumThickness = 264
        dockItem.maximumThickness = 320
        dockItem.canCollapse = true
        dockItem.isCollapsed = true
        dockItem.titlebarSeparatorStyle = .none
        if #available(macOS 26, *),
           dockItem.responds(to: NSSelectorFromString("setAutomaticallyAdjustsSafeAreaInsets:")) {
            dockItem.setValue(true, forKey: "automaticallyAdjustsSafeAreaInsets")
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func attach(to split: NSSplitViewController) {
        self.split = split
        split.addSplitViewItem(dockItem)
    }

    func setFullScreen(_ fullScreen: Bool) {
        content.setFullScreen(fullScreen)
    }

    func update(for pane: FilePaneViewController) {
        self.pane = pane
        self.spaceTab = nil
        guard visible else { return }
        content.display(pane)
    }

    func update(for spaceTab: SpaceCleanupTabViewController) {
        self.spaceTab = spaceTab
        self.pane = nil
        guard visible else { return }
        content.display(spaceTab)
    }

    func windowResized() {
        if visible { present() }
    }

    @objc func toggle() {
        visible.toggle()
        if visible {
            present()
            refreshCurrentTarget()
        } else {
            close()
        }
        updateButton()
    }

    private func refreshCurrentTarget() {
        if let spaceTab { content.display(spaceTab) }
        else if let pane { content.display(pane) }
    }

    @objc private func settingsDidChange() {
        button.toolTip = L("显示或隐藏检查器 (⌥⌘I)", "Show or Hide Inspector (⌥⌘I)")
        content.applySettings()
        if visible { refreshCurrentTarget() }
    }

    private func present() {
        guard let split, let window = split.view.window else { return }
        if window.contentLayoutRect.width >= dockMinimumWidth {
            closePopover()
            if content.superview !== dock.view {
                content.showsDockedBackdrop = true
                install(in: dock.view, useSafeAreaTop: true)
            }
            dockItem.isCollapsed = false
        } else {
            dockItem.isCollapsed = true
            guard popover?.isShown != true else { return }
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 292, height: 400))
            content.showsDockedBackdrop = false
            install(in: controller.view, useSafeAreaTop: false)
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentSize = NSSize(width: 292, height: 400)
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

    private func install(in container: NSView, useSafeAreaTop: Bool) {
        content.removeFromSuperview()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: useSafeAreaTop ? container.topAnchor : container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        content.useSafeAreaTopInset = useSafeAreaTop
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

private struct MediaMetadata: Equatable {
    var dimensions: String?
    var duration: String?
    var codec: String?
    var colorSpace: String?

    var isEmpty: Bool {
        dimensions == nil && duration == nil && codec == nil && colorSpace == nil
    }
}

private enum MediaMetadataLoader {
    static func load(for item: FileItem, completion: @escaping @MainActor (MediaMetadata?) -> Void) -> (() -> Void)? {
        guard !item.isDirectory, !item.isSymlink else { return nil }
        let ext = item.url.pathExtension.lowercased()
        let isImage = FileTypeCategory.imageExtensions.contains(ext)
        let isAV = FileTypeCategory.avExtensions.contains(ext)
        guard isImage || isAV else { return nil }

        let control = FileOperationCancellation()
        let url = item.url
        DispatchQueue.global(qos: .utility).async {
            guard !control.isCancelled else { return }
            let meta = isImage ? readImageMetadata(url) : readAVMetadata(url)
            DispatchQueue.main.async {
                guard !control.isCancelled else { return }
                completion(meta)
            }
        }
        return { control.cancel() }
    }

    private static func readImageMetadata(_ url: URL) -> MediaMetadata? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, options as CFDictionary) as? [CFString: Any] else {
            return nil
        }
        var meta = MediaMetadata()
        if let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 {
            meta.dimensions = "\(w) × \(h)"
        }
        if let colorModel = props[kCGImagePropertyColorModel] as? String {
            if let depth = props[kCGImagePropertyDepth] as? Int, depth > 0 {
                meta.colorSpace = "\(colorModel) (\(depth)-bit)"
            } else {
                meta.colorSpace = colorModel
            }
        }
        return meta.isEmpty ? nil : meta
    }

    /// 使用 CoreServices 原生 MDItem 读取音视频元数据（零解码器初始化，彻底移除 AVFoundation / CoreMedia 依赖）。
    private static func readAVMetadata(_ url: URL) -> MediaMetadata? {
        guard let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else {
            return nil
        }
        var meta = MediaMetadata()
        if let seconds = (MDItemCopyAttribute(mdItem, kMDItemDurationSeconds) as? NSNumber)?.doubleValue,
           seconds.isFinite && seconds > 0
        {
            meta.duration = formatDuration(seconds)
        }
        if let w = (MDItemCopyAttribute(mdItem, kMDItemPixelWidth) as? NSNumber)?.intValue,
           let h = (MDItemCopyAttribute(mdItem, kMDItemPixelHeight) as? NSNumber)?.intValue,
           w > 0 && h > 0
        {
            meta.dimensions = "\(w) × \(h)"
        }
        if let codecs = MDItemCopyAttribute(mdItem, kMDItemCodecs) as? [String] {
            let cleaned = codecs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !cleaned.isEmpty {
                meta.codec = cleaned.joined(separator: " / ")
            }
        }
        return meta.isEmpty ? nil : meta
    }

    private static func formatDuration(_ seconds: Double) -> String {
        let total = Int(round(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

@MainActor
private final class InspectorContentView: NSView {
    private let backdrop = GlassSurfaceView(role: .sidebar)
    private let divider = SoftSeparatorView(axis: .vertical)
    private let scroll = NSScrollView()
    private let document = FlippedDocumentView()
    private let stack = NSStackView()
    private var scrollTopConstraint: NSLayoutConstraint?

    private weak var pane: FilePaneViewController?
    private weak var spaceTab: SpaceCleanupTabViewController?
    private var thumbnailCancellation: (() -> Void)?
    private var mediaCancellation: (() -> Void)?
    private var filePreview: FileItem?
    private var thumbnailImage: NSImage?
    private var mediaMetadata: MediaMetadata?
    private var imageView: NSImageView?

    var showsDockedBackdrop: Bool = true {
        didSet {
            if #available(macOS 26, *) {
                backdrop.isHidden = true
            } else {
                backdrop.isHidden = !showsDockedBackdrop
            }
            divider.isHidden = !showsDockedBackdrop
        }
    }

    var useSafeAreaTopInset: Bool = true {
        didSet {
            scrollTopConstraint?.isActive = false
            scrollTopConstraint = scroll.topAnchor.constraint(
                equalTo: useSafeAreaTopInset ? safeAreaLayoutGuide.topAnchor : topAnchor
            )
            scrollTopConstraint?.isActive = true
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = document

        for view in [backdrop, divider, scroll, document, stack] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(backdrop)
        addSubview(divider)
        addSubview(scroll)
        document.addSubview(stack)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9

        let topConstraint = scroll.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor)
        scrollTopConstraint = topConstraint

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),

            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            scroll.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            topConstraint,
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func applySettings() {
        backdrop.applyCurrentSettings()
    }

    func setFullScreen(_ fullScreen: Bool) {
        backdrop.setFullScreen(fullScreen)
    }

    func clear() {
        updatePreviewTarget(nil)
        pane = nil
        spaceTab = nil
    }

    func display(_ pane: FilePaneViewController) {
        self.pane = pane
        self.spaceTab = nil
        let items = pane.selectedFileItems()
        let selected = items.count == 1 ? items.first : nil
        updatePreviewTarget(selected)
        rebuild(items: items, selected: selected)
    }

    func display(_ spaceTab: SpaceCleanupTabViewController) {
        self.spaceTab = spaceTab
        self.pane = nil
        let items = spaceTab.selectedFileItems
        let selected = items.count == 1 ? items.first : nil
        updatePreviewTarget(selected)
        rebuild(items: items, selected: selected)
    }

    private func rebuild(items: [FileItem], selected: FileItem?) {
        imageView = nil
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let measured = spaceTab?.selectedSpaceEntries ?? pane?.selectedSpaceEntries ?? []
        let isSpace = spaceTab != nil || pane?.browsingMode == .space
        switch items.count {
        case 0:
            if let spaceTab { showSpaceTabFolder(spaceTab) }
            else if let pane { showFolder(pane) }
        case 1:
            if let selected { showItem(selected, measurement: measured.first) }
        default:
            showSelection(items, measured: measured, isSpace: isSpace)
        }
    }

    private func showSpaceTabFolder(_ tab: SpaceCleanupTabViewController) {
        let dir = tab.currentDirectory
        title(dir.path == "/" ? "Macintosh HD" : dir.lastPathComponent)
        note(dir.path)
        let analysis = tab.spaceAnalysis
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
        } else if let progress = analysis.progress {
            note(L("正在扫描… 已读取 \(progress.files) 个文件", "Scanning… \(progress.files) files read"))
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
        let previewBox = InspectorPreviewBoxView()
        previewBox.translatesAutoresizingMaskIntoConstraints = false

        let image = NSImageView(image: thumbnailImage ?? FileIconCache.shared.icon(forPath: item.url.path, pointSize: 64))
        image.imageScaling = .scaleProportionallyUpOrDown
        image.translatesAutoresizingMaskIntoConstraints = false
        previewBox.addSubview(image)
        NSLayoutConstraint.activate([
            previewBox.heightAnchor.constraint(equalToConstant: 132),
            image.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor),
            image.widthAnchor.constraint(lessThanOrEqualTo: previewBox.widthAnchor, constant: -16),
            image.heightAnchor.constraint(lessThanOrEqualTo: previewBox.heightAnchor, constant: -16)
        ])
        add(previewBox)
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
        if let meta = mediaMetadata {
            if let dims = meta.dimensions { row(L("分辨率", "Dimensions"), dims) }
            if let dur = meta.duration { row(L("时长", "Duration"), dur) }
            if let codec = meta.codec { row(L("编码", "Codec"), codec) }
            if let color = meta.colorSpace { row(L("色彩空间", "Color Space"), color) }
        }
        if let date = item.modificationDate { row(L("修改时间", "Modified"), FileItem.formattedDate(date)) }
        if let date = item.creationDate { row(L("创建时间", "Created"), FileItem.formattedDate(date)) }
        if !item.tagNames.isEmpty { row(L("标签", "Tags"), item.tagNames.joined(separator: " · ")) }
        section(L("路径", "Path"))
        note(item.url.path)
        action(L("在列表中定位", "Reveal in List"), #selector(revealSelection))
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
    }

    private func updatePreviewTarget(_ item: FileItem?) {
        guard item != filePreview else { return }
        thumbnailCancellation?()
        thumbnailCancellation = nil
        mediaCancellation?()
        mediaCancellation = nil
        filePreview = item
        thumbnailImage = nil
        mediaMetadata = nil
        if let item {
            thumbnailCancellation = FileThumbnailLoader.load(item, edge: 160, scale: window?.backingScaleFactor ?? 2) { [weak self] image in
                self?.thumbnailImage = image
                self?.imageView?.image = image
            }
            mediaCancellation = MediaMetadataLoader.load(for: item) { [weak self] meta in
                guard let self, self.filePreview == item, self.mediaMetadata != meta else { return }
                self.mediaMetadata = meta
                let items = self.spaceTab?.selectedFileItems ?? self.pane?.selectedFileItems() ?? []
                if items.count == 1, items.first == item {
                    self.rebuild(items: items, selected: item)
                }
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
        label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        label.textColor = .secondaryLabelColor
        add(label)
    }

    private func note(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        label.maximumNumberOfLines = 3
        label.textColor = .secondaryLabelColor
        label.isSelectable = true
        label.toolTip = text
        add(label)
    }

    private func row(_ key: String, _ value: String) {
        let name = NSTextField(labelWithString: key)
        name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        name.textColor = .secondaryLabelColor
        let field = NSTextField(labelWithString: value)
        field.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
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
        if let spaceTab { spaceTab.focusEntry(entry) }
        else { pane?.focusSpaceEntry(entry) }
    }


    @objc private func revealSelection() {
        if let spaceTab {
            spaceTab.revealSelectedInWorkspace()
        } else if let pane, let url = pane.selectedFileItems().first?.url {
            pane.revealInList(url)
        }
    }
}

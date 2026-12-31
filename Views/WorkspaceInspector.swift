import AppKit
import CoreServices
import ImageIO

private final class InspectorPreviewBoxView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = LiquidGlassTokens.Radius.card
        layer?.cornerCurve = .continuous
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
    private var dockTransitionGeneration = 0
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
            self, selector: #selector(settingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func attach(to split: NSSplitViewController) {
        self.split = split
        // Build the stable dock hierarchy while it is collapsed, not during
        // the first visible split-view animation. Narrow windows move this
        // same content into the existing popover path when requested.
        if content.superview !== dock.view {
            content.showsDockedBackdrop = true
            install(in: dock.view, useSafeAreaTop: true)
        }
        split.addSplitViewItem(dockItem)
    }

    func setFullScreen(_ fullScreen: Bool) {
        content.setFullScreen(fullScreen)
    }

    func update(for pane: FilePaneViewController) {
        let targetChanged = self.pane !== pane || spaceTab != nil
        self.pane = pane
        self.spaceTab = nil
        guard visible else {
            if targetChanged { content.invalidateHiddenProjection() }
            return
        }
        content.display(pane)
    }

    func update(for spaceTab: SpaceCleanupTabViewController) {
        let targetChanged = self.spaceTab !== spaceTab || pane != nil
        self.spaceTab = spaceTab
        self.pane = nil
        guard visible else {
            if targetChanged { content.invalidateHiddenProjection() }
            return
        }
        content.display(spaceTab)
    }

    func windowResized() {
        guard visible, let window = split?.view.window else { return }
        let wantsDock = window.contentLayoutRect.width >= dockMinimumWidth
        // AppKit sends resize notifications during geometry changes. Only
        // switch presentation if the hosting mode actually changed; avoid
        // retargeting the native animation (or closing an already nil popover)
        // on every notification within the same mode.
        if wantsDock, content.superview === dock.view, popover == nil, !dockItem.isCollapsed { return }
        if !wantsDock, popover?.isShown == true, dockItem.isCollapsed { return }
        present(animated: false)
    }

    #if DEBUG
    struct ToggleTiming {
        let opening: Bool
        let prepareMilliseconds: Double
        let presentationMilliseconds: Double
    }
    private(set) var lastToggleTiming: ToggleTiming?
    var fixturePresentation: (visible: Bool, docked: Bool, popover: Bool, rebuilds: Int, labels: [String]) {
        (visible, content.superview === dock.view && !dockItem.isCollapsed, popover?.isShown == true,
         content.fixtureRebuilds, content.fixtureLabels)
    }
    #endif

    @objc func toggle() {
        visible.toggle()
        #if DEBUG
        let started = ProcessInfo.processInfo.systemUptime
        #endif
        if visible {
            // Validate the current target (or reuse an unchanged, unselected
            // folder projection) before changing the visible split boundary.
            // Otherwise a cold content build competes with the native resize.
            refreshCurrentTarget()
            #if DEBUG
            let prepared = ProcessInfo.processInfo.systemUptime
            #endif
            present(animated: true)
            #if DEBUG
            lastToggleTiming = .init(opening: true, prepareMilliseconds: (prepared - started) * 1000,
                                     presentationMilliseconds: (ProcessInfo.processInfo.systemUptime - prepared) * 1000)
            #endif
        } else {
            close(animated: true)
            #if DEBUG
            lastToggleTiming = .init(opening: false, prepareMilliseconds: 0,
                                     presentationMilliseconds: (ProcessInfo.processInfo.systemUptime - started) * 1000)
            #endif
        }
        updateButton()
    }

    private func refreshCurrentTarget() {
        if let spaceTab { content.display(spaceTab) }
        else if let pane { content.display(pane) }
    }

    @objc private func settingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.language, .appearance, .typography) else { return }
        button.toolTip = L("显示或隐藏检查器 (⌥⌘I)", "Show or Hide Inspector (⌥⌘I)")
        content.applySettings()
        if visible { refreshCurrentTarget() }
    }

    private func present(animated: Bool) {
        guard let split, let window = split.view.window else { return }
        dockTransitionGeneration &+= 1
        if window.contentLayoutRect.width >= dockMinimumWidth {
            closePopover()
            if content.superview !== dock.view {
                content.showsDockedBackdrop = true
                install(in: dock.view, useSafeAreaTop: true)
            }
            setDockCollapsed(false, animated: animated)
        } else {
            // Move the existing content to its compact popover without an extra
            // dock transition during automatic window resizing.
            setDockCollapsed(true, animated: false)
            guard popover?.isShown != true else { return }
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 292, height: 400))
            content.showsDockedBackdrop = false
            install(in: controller.view, useSafeAreaTop: false)
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = animated && !FinderMotion.shouldReduceMotion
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
            content.topAnchor.constraint(equalTo: container.topAnchor),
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

    private func setDockCollapsed(_ collapsed: Bool, animated: Bool, completion: (() -> Void)? = nil) {
        guard dockItem.isCollapsed != collapsed else { completion?(); return }
        guard animated, !FinderMotion.shouldReduceMotion, split?.view.window != nil else {
            dockItem.isCollapsed = collapsed
            completion?()
            return
        }
        // NSSplitViewItem animates the actual docking boundary (instead of scaling a
        // screenshot), so the work area progressively makes room for the inspector.
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = FinderMotion.Duration.smooth
            context.timingFunction = FinderMotion.Timing.easeOutExpo
            // The animator proxy already animates the actual NSSplitView
            // boundary. Don't also opt the entire descendant constraint tree
            // into implicit animations while the browser relayouts.
            context.allowsImplicitAnimation = false
            dockItem.animator().isCollapsed = collapsed
        }, completionHandler: {
            completion?()
        })
    }

    private func close(animated: Bool) {
        dockTransitionGeneration &+= 1
        let generation = dockTransitionGeneration
        closePopover()
        content.suspendPreview()
        setDockCollapsed(true, animated: animated) { [weak self] in
            // Do not clear the inspector during collapse, or if a rapid reverse toggle
            // has already reopened it with a new selection.
            guard let self, !self.visible, self.dockTransitionGeneration == generation else { return }
            self.content.finishHidden()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        popover = nil
        visible = false
        content.finishHidden()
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
    private let scroll = GlassScrollView()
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
    private var previewGeneration = 0
    private var renderSignature: RenderSignature?
    private var renderCursor = 0
    #if DEBUG
    private(set) var fixtureRebuilds = 0
    var fixtureLabels: [String] {
        stack.arrangedSubviews.compactMap { ($0 as? NSTextField)?.stringValue }
    }
    #endif

    private struct RenderSignature: Equatable {
        let target: ObjectIdentifier
        let items: [FileItem]
        let details: [String]
        let metadata: MediaMetadata?
        let language: AppLanguage
    }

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
            guard useSafeAreaTopInset != oldValue else { return }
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
        stack.wantsLayer = true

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
        renderSignature = nil
    }

    func setFullScreen(_ fullScreen: Bool) {
        backdrop.setFullScreen(fullScreen)
    }

    func suspendPreview() {
        previewGeneration &+= 1
        thumbnailCancellation?()
        thumbnailCancellation = nil
        mediaCancellation?()
        mediaCancellation = nil
        filePreview = nil
        // Keep the already-mounted image visible through the closing
        // animation, but never reuse completed preview data for a subsequent
        // selection after cancellation.
        thumbnailImage = nil
        mediaMetadata = nil
        // Keep only a lightweight unchanged folder projection. Actual file
        // selections (including multi-selection and expensive size/symlink
        // calculations) are revalidated when reopened; late preview callbacks
        // cannot publish after suspension.
        if renderSignature?.items.isEmpty != true { renderSignature = nil }
    }

    func invalidateHiddenProjection() {
        renderSignature = nil
    }

    // This deliberately keeps mounted lightweight folder rows. It is not
    // a general content clear: a new target invalidates the signature, and
    // settings changes also invalidate it before any subsequent open.
    func finishHidden() {
        suspendPreview()
        thumbnailImage = nil
        mediaMetadata = nil
        imageView?.image = nil
        imageView = nil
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
        guard let target: AnyObject = spaceTab.map({ $0 as AnyObject }) ?? pane.map({ $0 as AnyObject }) else { return }
        let measured = spaceTab?.selectedSpaceEntries ?? pane?.selectedSpaceEntries ?? []
        let isSpace = spaceTab != nil || pane?.browsingMode == .space
        var details = [String(isSpace)]
        for entry in measured {
            details += [entry.url.path, entry.measuredSize, String(describing: entry.identity)]
        }
        if items.isEmpty {
            details += [spaceTab?.currentDirectory.path ?? pane?.currentDirectory.path ?? "",
                        pane?.paneMode.displayTitle ?? ""]
            let analysis = spaceTab?.spaceAnalysis ?? pane?.spaceAnalysis
            if let report = analysis?.report {
                details += [report.summary, String(analysis?.stale == true)]
                for entry in report.ranking(.children).entries.prefix(5) {
                    details += [entry.url.path, entry.measuredSize, String(describing: entry.identity)]
                }
            } else if let progress = analysis?.progress {
                details.append(String(progress.files))
            }
        } else if let selected, selected.fileSize == nil {
            details.append(String(FolderSizeCalculator.shared.cachedSize(for: selected.url, modifiedAt: selected.modificationDate) ?? -1))
        }
        let signature = RenderSignature(target: ObjectIdentifier(target), items: items, details: details,
                                        metadata: mediaMetadata, language: AppSettings.shared.language)
        guard renderSignature != signature else { return }
        #if DEBUG
        fixtureRebuilds += 1
        #endif
        let previousSignature = renderSignature
        let targetChanged: Bool = {
            guard let prev = previousSignature else { return false }
            if prev.target != signature.target || prev.items != signature.items { return true }
            if items.isEmpty && prev.details.prefix(3) != signature.details.prefix(3) { return true }
            return false
        }()
        renderSignature = signature
        renderCursor = 0
        switch items.count {
        case 0:
            imageView = nil
            if let spaceTab { showSpaceTabFolder(spaceTab) }
            else if let pane { showFolder(pane) }
        case 1:
            if let selected { showItem(selected, measurement: measured.first) }
        default:
            imageView = nil
            showSelection(items, measured: measured, isSpace: isSpace)
        }
        while stack.arrangedSubviews.count > renderCursor {
            let view = stack.arrangedSubviews[renderCursor]
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if targetChanged, !FinderMotion.shouldReduceMotion, window?.isVisible == true, let layer = stack.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? 0.72
            fade.toValue = 1.0
            fade.duration = FinderMotion.Duration.fast
            fade.timingFunction = FinderMotion.Timing.easeOut
            layer.add(fade, forKey: "finderx.inspector.fade")

            FinderMotion.animateSpringScalar(
                layer: layer,
                keyPath: "transform.translation.y",
                fallbackFrom: 4.0,
                to: 0.0,
                preset: .snappy,
                animationKey: "finderx.inspector.shift"
            )
        }
    }

    /// Reuse stable controls when values change. Only a changed row type replaces a view.
    private func field<T: NSView>(_ key: String, make: () -> T) -> T {
        let identifier = NSUserInterfaceItemIdentifier("inspector." + key)
        defer { renderCursor += 1 }
        if stack.arrangedSubviews.indices.contains(renderCursor) {
            let existing = stack.arrangedSubviews[renderCursor]
            if existing.identifier == identifier, let typed = existing as? T { return typed }
            stack.removeArrangedSubview(existing)
            existing.removeFromSuperview()
        }
        let view = make()
        view.identifier = identifier
        stack.insertArrangedSubview(view, at: renderCursor)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return view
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
                resultButton(entry)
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
                resultButton(entry)
            }
            if analysis.stale { note(L("目录已变化，可重新扫描。", "The folder changed. Rescan to update.")) }
        } else if let progress = analysis.progress {
            note(L("正在扫描… 已读取 \(progress.files) 个文件", "Scanning… \(progress.files) files read"))
        }
        action(L("查看空间用量", "Show Space Usage"), #selector(showSpace))
    }

    private func showItem(_ item: FileItem, measurement: DirectorySpaceReport.Entry?) {
        let previewBox: InspectorPreviewBoxView = field("preview") {
            let box = InspectorPreviewBoxView()
            box.translatesAutoresizingMaskIntoConstraints = false
            let image = NSImageView()
            image.imageScaling = .scaleProportionallyUpOrDown
            image.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(image)
            NSLayoutConstraint.activate([
                box.heightAnchor.constraint(equalToConstant: 132),
                image.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                image.centerYAnchor.constraint(equalTo: box.centerYAnchor),
                image.widthAnchor.constraint(lessThanOrEqualTo: box.widthAnchor, constant: -16),
                image.heightAnchor.constraint(lessThanOrEqualTo: box.heightAnchor, constant: -16)
            ])
            return box
        }
        imageView = previewBox.subviews.first as? NSImageView
        imageView?.image = thumbnailImage ?? FileIconCache.shared.icon(forPath: item.url.path, pointSize: 64)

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
        previewGeneration &+= 1
        let generation = previewGeneration
        filePreview = item
        thumbnailImage = nil
        mediaMetadata = nil
        if let item {
            thumbnailCancellation = FileThumbnailLoader.load(item, edge: 160, scale: window?.backingScaleFactor ?? 2) { [weak self] image in
                guard let self, self.previewGeneration == generation, self.filePreview == item else { return }
                self.thumbnailImage = image
                self.imageView?.image = image
            }
            mediaCancellation = MediaMetadataLoader.load(for: item) { [weak self] meta in
                guard let self, self.previewGeneration == generation, self.filePreview == item, self.mediaMetadata != meta else { return }
                self.mediaMetadata = meta
                let items = self.spaceTab?.selectedFileItems ?? self.pane?.selectedFileItems() ?? []
                if items.count == 1, items.first == item {
                    self.rebuild(items: items, selected: item)
                }
            }
        }
    }

    private func title(_ text: String) {
        let label: NSTextField = field("title") {
            let label = NSTextField(wrappingLabelWithString: "")
            label.font = .systemFont(ofSize: 15, weight: .semibold)
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byTruncatingMiddle
            return label
        }
        if label.stringValue != text { label.stringValue = text; label.toolTip = text }
    }

    private func section(_ text: String) {
        let label: NSTextField = field("section") {
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label
        }
        if label.stringValue != text { label.stringValue = text }
    }

    private func note(_ text: String) {
        let label: NSTextField = field("note") {
            let label = NSTextField(wrappingLabelWithString: "")
            label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            label.maximumNumberOfLines = 3
            label.textColor = .secondaryLabelColor
            label.isSelectable = true
            return label
        }
        if label.stringValue != text { label.stringValue = text; label.toolTip = text }
    }

    private func row(_ key: String, _ value: String) {
        let pair: NSStackView = field("row." + key) {
            let name = NSTextField(labelWithString: key)
            name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            name.textColor = .secondaryLabelColor
            name.setContentHuggingPriority(.required, for: .horizontal)
            let value = NSTextField(labelWithString: "")
            value.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            value.alignment = .right
            value.lineBreakMode = .byTruncatingMiddle
            return NSStackView(views: [name, value])
        }
        if let label = pair.arrangedSubviews.last as? NSTextField, label.stringValue != value {
            label.stringValue = value
            label.toolTip = value
        }
    }

    private func resultButton(_ entry: DirectorySpaceReport.Entry) {
        let button: InspectorResultButton = field("result") {
            let button = InspectorResultButton(title: "", target: self, action: #selector(selectResult(_:)))
            button.bezelStyle = .inline
            button.alignment = .left
            button.lineBreakMode = .byTruncatingMiddle
            return button
        }
        button.title = "\(entry.url.lastPathComponent)  ·  \(entry.measuredSize)"
        button.entry = entry
        button.toolTip = entry.url.path
    }

    private func action(_ title: String, _ selector: Selector) {
        let button: NSButton = field("action") {
            let button = NSButton(title: "", target: self, action: selector)
            button.bezelStyle = .rounded
            button.controlSize = .small
            return button
        }
        if button.title != title { button.title = title }
        if button.action != selector { button.action = selector }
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

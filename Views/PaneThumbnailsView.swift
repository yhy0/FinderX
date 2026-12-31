import AppKit
@preconcurrency import QuickLookThumbnailing

@MainActor
enum FileThumbnailLoader {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 5 * 1024 * 1024
        return cache
    }()

    static func clearCache() {
        cache.removeAllObjects()
    }

    static func load(_ item: FileItem, edge: CGFloat, scale: CGFloat, into display: @escaping (NSImage) -> Void) -> (() -> Void)? {
        guard !item.isNavigableFolder, !item.isSymlink else {
            display(DebugLog.withWorkScope("FileThumbnail") {
            FileIconCache.shared.icon(forPath: item.url.path, pointSize: 64)
        })
            return nil
        }
        let pixels = Int(edge * scale)
        let key = "\(item.url.path)|\(item.modificationDate?.timeIntervalSinceReferenceDate ?? 0)|\(pixels)"
        if let cached = cache.object(forKey: key as NSString) {
            display(cached)
            return nil
        }

        // Only resolve and show the fallback icon on a thumbnail miss. On a
        // mode switch a cache hit should not briefly redraw as a generic file.
        display(FileIconCache.shared.icon(forPath: item.url.path, pointSize: 64))
        let control = FileOperationCancellation()
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: edge, height: edge),
                                                  scale: scale, representationTypes: [.thumbnail])
        DispatchQueue.global(qos: .utility).async {
            let values = DebugLog.withWorkScope("FileThumbnail") {
                try? item.url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
            }
            if values?.isUbiquitousItem == true, values?.ubiquitousItemDownloadingStatus != .current { return }
            DispatchQueue.main.async {
                guard !control.isCancelled else { return }
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    DispatchQueue.main.async {
                        guard !control.isCancelled, let representation else { return }
                        let image = representation.nsImage
                        cache.setObject(image, forKey: key as NSString, cost: pixels * pixels * 4)
                        display(image)
                    }
                }
            }
        }
        return {
            control.cancel()
            QLThumbnailGenerator.shared.cancel(request)
        }
    }
}

private final class FileThumbnailCollection: NSCollectionView {
    var onActivate: (() -> Void)?
    var onOpen: ((IndexPath) -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onTypeAhead: ((String) -> Bool)?
    var onCommand: ((FileOutlineView.FileCommand) -> Void)?
    var menuProvider: ((Bool) -> NSMenu?)?
    private var typeAheadBuffer = ""
    private var typeAheadResetWork: DispatchWorkItem?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        if event.clickCount == 2, let path {
            onOpen?(path)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        // The AppKit conformance declares this optional callback, but not every
        // macOS superclass implements it (NSOutlineView does not on macOS 27).
        if NSCollectionView.instancesRespond(to: #selector(NSDraggingSource.draggingSession(_:movedTo:))) {
            super.draggingSession(session, movedTo: screenPoint)
        }
        FileShelfController.shared.nativeFileDragMoved(session)
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true { return }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods.isEmpty,
           let chars = event.characters,
           !chars.isEmpty,
           chars.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !CharacterSet.controlCharacters.contains($0) }),
           event.keyCode != 49 {
            typeAheadResetWork?.cancel()
            typeAheadBuffer.append(chars.lowercased())
            let reset = DispatchWorkItem { [weak self] in
                self?.typeAheadBuffer = ""
            }
            typeAheadResetWork = reset
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: reset)
            if onTypeAhead?(typeAheadBuffer) == true { return }
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onActivate?()
        window?.makeFirstResponder(self)
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        if let path, !selectionIndexPaths.contains(path) {
            deselectItems(at: selectionIndexPaths)
            selectItems(at: [path], scrollPosition: [])
        }
        return menuProvider?(path != nil)
    }

    @objc func cut(_ sender: Any?) { onCommand?(.cut) }
    @objc func copy(_ sender: Any?) { onCommand?(.copy) }
    @objc func paste(_ sender: Any?) { onCommand?(.paste) }
    @objc func showInformation(_ sender: Any?) { onCommand?(.information) }
}

@MainActor
final class PaneThumbnailsView: GlassScrollView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private let collection = FileThumbnailCollection()
    private var items: [FileItem] = []

    var onSelection: (() -> Void)?
    var onOpen: ((FileItem) -> Void)?
    var onDrop: ((NSDraggingInfo, URL?) -> Bool)?
    var onDropFeedback: ((NSDragOperation, URL?) -> Void)?
    var onActivate: (() -> Void)? { didSet { collection.onActivate = onActivate } }
    var onKeyDown: ((NSEvent) -> Bool)? { didSet { collection.onKeyDown = onKeyDown } }
    var onCommand: ((FileOutlineView.FileCommand) -> Void)? { didSet { collection.onCommand = onCommand } }
    var menuProvider: ((Bool) -> NSMenu?)? { didSet { collection.menuProvider = menuProvider } }

    var firstResponder: NSResponder { collection }
    private func selectByTypeAhead(_ query: String) -> Bool {
        guard !query.isEmpty, !items.isEmpty else { return false }
        let matchIndex = items.firstIndex(where: { $0.name.lowercased().hasPrefix(query) })
            ?? items.firstIndex(where: { $0.name.lowercased().contains(query) })
        guard let idx = matchIndex else { return false }
        let path = IndexPath(item: idx, section: 0)
        collection.selectionIndexPaths = [path]
        collection.scrollToItems(at: [path], scrollPosition: .nearestHorizontalEdge)
        onSelection?()
        return true
    }

    var selectedItems: [FileItem] {
        collection.selectionIndexPaths.sorted().compactMap { items.indices.contains($0.item) ? items[$0.item] : nil }
    }

    /// Stable URL-keyed endpoints for the list/grid icon transition. Only capture visible cells.
    func transitionIcons(in ancestor: NSView) -> [URL: PaneFluidMotion.Icon] {
        collection.layoutSubtreeIfNeeded()
        var frames: [URL: PaneFluidMotion.Icon] = [:]
        let visible = ancestor.convert(contentView.bounds, from: contentView)
        for case let cell as ThumbnailCell in collection.visibleItems() {
            guard let index = collection.indexPath(for: cell)?.item, items.indices.contains(index) else { continue }
            let rect = cell.transitionIconRect(in: ancestor)
            guard rect.width > 1, rect.height > 1, visible.contains(rect) else { continue }
            frames[items[index].url.standardizedFileURL] = .init(rect: rect, image: cell.transitionImage)
        }
        return frames
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        borderType = .noBorder
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        let layout = NSCollectionViewFlowLayout()
        let edge = AppSettings.shared.thumbnailItemSize
        layout.itemSize = NSSize(width: edge, height: edge + 1)
        layout.minimumInteritemSpacing = 7
        layout.minimumLineSpacing = 7
        layout.sectionInset = NSEdgeInsets(top: 9, left: 8, bottom: 9, right: 8)
        collection.collectionViewLayout = layout
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        collection.backgroundColors = [.clear]
        collection.autoresizingMask = [.width]
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.dataSource = self
        collection.delegate = self
        collection.register(ThumbnailCell.self, forItemWithIdentifier: ThumbnailCell.identifier)
        collection.registerForDraggedTypes(
            [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        )
        collection.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        collection.setDraggingSourceOperationMask([.copy], forLocal: false)
        collection.onOpen = { [weak self] path in
            guard let self, self.items.indices.contains(path.item) else { return }
            self.onOpen?(self.items[path.item])
        }
        collection.onTypeAhead = { [weak self] query in
            self?.selectByTypeAhead(query) ?? false
        }
        documentView = collection
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange(_ note: Notification) {
        guard note.affectsSettings(.thumbnailItemSize) else { return }
        guard let layout = collection.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        let edge = AppSettings.shared.thumbnailItemSize
        let nextSize = NSSize(width: edge, height: edge + 1)
        if layout.itemSize != nextSize {
            layout.itemSize = nextSize
            layout.invalidateLayout()
            collection.reloadData()
        }
    }

    func display(_ items: [FileItem], selection: [URL], scrollToSelection: Bool) {
        if items != self.items {
            self.items = items
            collection.reloadData()
        }
        select(selection, scrollToSelection: scrollToSelection)
    }

    func select(_ urls: [URL], scrollToSelection: Bool) {
        // Navigation and list-to-grid transitions normally have no selection.
        // Avoid standardizing every URL in a large directory in that case.
        guard !urls.isEmpty else {
            if !collection.selectionIndexPaths.isEmpty { collection.selectionIndexPaths = [] }
            return
        }
        let targets = Set(urls.map(\.standardizedFileURL))
        let selected = Set(items.indices.compactMap { index in
            targets.contains(items[index].url.standardizedFileURL) ? IndexPath(item: index, section: 0) : nil
        })
        if selected != collection.selectionIndexPaths {
            collection.selectionIndexPaths = selected
        }
        if scrollToSelection, !selected.isEmpty {
            collection.scrollToItems(at: selected, scrollPosition: .nearestVerticalEdge)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: ThumbnailCell.identifier, for: indexPath)
        if let thumbnail = cell as? ThumbnailCell, items.indices.contains(indexPath.item) {
            thumbnail.display(items[indexPath.item])
        }
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { onSelection?() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { onSelection?() }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        items.indices.contains(indexPath.item) ? items[indexPath.item].url as NSURL : nil
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        FileObjectMotion.configureDrag(session, count: indexPaths.count)
        if !indexPaths.isEmpty, indexPaths.allSatisfy({ items.indices.contains($0.item) }) {
            FileShelfController.shared.beginNativeFileDrag(session)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        FileShelfController.shared.endNativeFileDrag(session)
        onDropFeedback?([], nil)
    }

    func collectionView(_ collectionView: NSCollectionView, validateDrop info: NSDraggingInfo,
                        proposedIndexPath indexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let operation = fileDropOperation(info)
        let item = (indexPath.pointee as IndexPath).item
        let destination = dropOperation.pointee == .on && items.indices.contains(item)
            && items[item].isNavigableFolder ? items[item].url : nil
        onDropFeedback?(operation, destination)
        return operation
    }

    @discardableResult
    func settleArrivals(_ urls: Set<URL>) -> Bool {
        collection.layoutSubtreeIfNeeded()
        var flashed = false
        for case let cell as ThumbnailCell in collection.visibleItems() {
            guard let index = collection.indexPath(for: cell)?.item, items.indices.contains(index) else { continue }
            let url = items[index].url.standardizedFileURL
            guard urls.contains(url) else { continue }
            FileObjectMotion.settleArrival(on: cell.view, url: url, iconRect: cell.transitionIconRect(in: cell.view))
            flashed = true
        }
        return flashed
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop info: NSDraggingInfo,
                        indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        let destination = dropOperation == .on && items.indices.contains(indexPath.item)
            && items[indexPath.item].isNavigableFolder ? items[indexPath.item].url : nil
        onDropFeedback?([], nil)
        return onDrop?(info, destination) ?? false
    }
}

private final class ThumbnailCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("PaneThumbnail")
    private let thumbnail = NSImageView()
    private let cloudBadge = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private var cancel: (() -> Void)?

    override var isSelected: Bool {
        didSet { updateSelection() }
    }

    override func loadView() {
        let root = AppearanceAwareView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 6
        root.layer?.cornerCurve = .continuous
        root.onAppearanceChanged = { [weak self] in
            self?.updateSelection()
        }
        view = root
        name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        name.alignment = .center
        name.lineBreakMode = .byTruncatingMiddle
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        cloudBadge.imageScaling = .scaleProportionallyUpOrDown
        cloudBadge.isHidden = true
        for item in [thumbnail, cloudBadge, name] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        NSLayoutConstraint.activate([
            thumbnail.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            thumbnail.topAnchor.constraint(equalTo: view.topAnchor, constant: 7),
            thumbnail.widthAnchor.constraint(equalToConstant: 62),
            thumbnail.heightAnchor.constraint(equalTo: thumbnail.widthAnchor),
            cloudBadge.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: -1),
            cloudBadge.bottomAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: -1),
            cloudBadge.widthAnchor.constraint(equalToConstant: 18),
            cloudBadge.heightAnchor.constraint(equalToConstant: 18),
            name.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            name.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            name.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 5)
        ])
        updateSelection()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancel?()
        cancel = nil
        thumbnail.image = nil
        cloudBadge.image = nil
        cloudBadge.isHidden = true
    }

    func display(_ item: FileItem) {
        cancel?()
        name.stringValue = item.name
        if item.cloudSyncStatus.showsBadge, let statusTip = item.cloudSyncStatus.tooltipText {
            view.toolTip = "\(item.url.path) · \(statusTip)"
            cloudBadge.image = item.cloudSyncStatus.badgeImage(pointSize: 18, isDark: view.isDarkAppearance)
            cloudBadge.toolTip = statusTip
            cloudBadge.isHidden = false
        } else {
            view.toolTip = item.url.path
            cloudBadge.image = nil
            cloudBadge.isHidden = true
        }
        view.alphaValue = FileClipboard.shared.isCut(item.url) ? 0.48 : 1
        cancel = FileThumbnailLoader.load(item, edge: 68, scale: view.window?.backingScaleFactor ?? 2) { [weak self] image in
            self?.thumbnail.image = image
        }
    }

    var transitionImage: NSImage? { thumbnail.image }

    func transitionIconRect(in ancestor: NSView) -> NSRect {
        ancestor.convert(thumbnail.bounds, from: thumbnail)
    }

    private func updateSelection() {
        guard isViewLoaded else { return }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = (isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.24) : .clear).cgColor
            view.layer?.borderWidth = isSelected ? 1 : 0
            view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }
}


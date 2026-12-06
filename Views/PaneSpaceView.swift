import AppKit

@MainActor
final class PaneSpaceAnalysis {
    private(set) var report: DirectorySpaceReport?
    private(set) var progress: DirectorySpaceScanner.Progress?
    private(set) var stale = false
    private(set) var lastTrashFeedback: String?
    private(set) var scanRoot: URL?
    private var cachedTree: SpaceSubtreeIndex?
    private var operation: FileOperationCancellation?
    private var directory: URL?
    var onChange: (() -> Void)?

    var isScanning: Bool { operation != nil }

    func open(_ directory: URL, forceRescan: Bool = false) {
        let target = directory.standardizedFileURL
        if !forceRescan, let tree = cachedTree, tree.contains(target) {
            // Target is inside the active or completed scan tree: switch viewed folder live WITHOUT restarting scan!
            self.directory = target
            self.lastTrashFeedback = nil
            if let subReport = tree.report(for: target, captureIdentity: true) {
                self.report = subReport
            } else {
                var pending = DirectorySpaceReport(root: target)
                pending.state = .partial
                pending.treeIndex = tree
                self.report = pending
            }
            onChange?()
            return
        }
        guard forceRescan || self.directory != target || (report == nil && !isScanning) else { return }
        scan(target)
    }

    func scan(_ directory: URL) {
        operation?.cancel()
        let directory = directory.standardizedFileURL
        self.directory = directory
        self.scanRoot = directory
        let control = FileOperationCancellation()
        operation = control
        report = nil
        cachedTree = nil
        stale = false
        lastTrashFeedback = nil
        progress = .init(files: 0, bytes: 0)
        onChange?()
        DirectorySpaceScanner.start(in: directory, control: control, progress: { [weak self] update in
            guard let self, self.operation === control else { return }
            self.progress = update
            if let tree = update.liveTree {
                self.cachedTree = tree
            }
            if let viewed = self.directory, let tree = self.cachedTree {
                // Only rebuild full viewed-folder report when a snapshot tick arrives or report isn't populated yet
                if update.snapshot != nil || self.report == nil {
                    if let subReport = tree.report(for: viewed, captureIdentity: false) {
                        self.report = subReport
                    } else if let snapshot = update.snapshot, viewed == self.scanRoot {
                        self.report = snapshot
                    }
                }
            } else if let snapshot = update.snapshot {
                self.report = snapshot
            }
            self.onChange?()
        }, completion: { [weak self] report in
            guard let self, self.operation === control else { return }
            self.operation = nil
            self.progress = nil
            if let tree = report.treeIndex {
                self.cachedTree = tree
            }
            if let viewed = self.directory, let tree = self.cachedTree,
               let subReport = tree.report(for: viewed, captureIdentity: true) {
                self.report = subReport
            } else {
                self.report = report
            }
            FolderSizeCalculator.shared.seedCache(from: report)
            self.onChange?()
        })
    }

    func recordTrashFeedback(_ message: String, removedURLs: [URL] = []) {
        lastTrashFeedback = message
        if !removedURLs.isEmpty, let tree = cachedTree {
            tree.removeTrashed(urls: removedURLs)
            if let viewed = self.directory, let updated = tree.report(for: viewed, captureIdentity: true) {
                self.report = updated
            }
        } else {
            stale = true
        }
        onChange?()
    }

    func invalidate(containing changedDirectory: URL) {
        guard let directory, report != nil || isScanning || cachedTree != nil else { return }
        let root = (cachedTree?.rootPath ?? directory.resolvingSymlinksInPath().path)
        let changed = changedDirectory.resolvingSymlinksInPath().path
        guard changed == root || changed.hasPrefix(root == "/" ? "/" : root + "/") else { return }
        if !stale {
            stale = true
            onChange?()
        }
    }

    func leave(_ directory: URL, discard: Bool) {
        guard self.directory == directory.standardizedFileURL else { return }
        if isScanning {
            stop()
        }
        if discard {
            self.directory = nil
            self.scanRoot = nil
            report = nil
            cachedTree = nil
            stale = false
            lastTrashFeedback = nil
            onChange?()
        }
    }

    func stop() {
        guard let operation else { return }
        operation.cancel()
        self.operation = nil
        progress = nil
        onChange?()
    }
}

private final class SpaceResultTable: NSTableView {
    var onActivate: (() -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onCommand: ((FileOutlineView.FileCommand) -> Void)?
    var menuProvider: ((Bool) -> NSMenu?)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onActivate?()
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row >= 0)
    }

    @objc func cut(_ sender: Any?) { onCommand?(.cut) }
    @objc func copy(_ sender: Any?) { onCommand?(.copy) }
    @objc func paste(_ sender: Any?) { onCommand?(.paste) }
    @objc func showInformation(_ sender: Any?) { onCommand?(.information) }
}

final class VolumeCapacityBar: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    var isEmphasized: Bool = false { didSet { if oldValue != isEmphasized { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let trackColor = isEmphasized
            ? NSColor.white.withAlphaComponent(0.28)
            : NSColor.secondaryLabelColor.withAlphaComponent(0.18)
        trackColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        guard fraction > 0 else { return }
        let clamped = min(1, max(0, fraction))
        let fill = NSRect(x: bounds.minX, y: bounds.minY, width: max(bounds.height, bounds.width * clamped), height: bounds.height)
        let color: NSColor
        if isEmphasized {
            color = NSColor.white.withAlphaComponent(0.92)
        } else if clamped >= 0.90 {
            color = .systemRed
        } else if clamped >= 0.80 {
            color = .systemOrange
        } else {
            color = .controlAccentColor
        }
        color.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }
}

@MainActor
final class PaneSpaceView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let picker = NSPopUpButton()
    private let action = NSButton()
    private let meter = NSProgressIndicator()
    private let volumeLabel = NSTextField(labelWithString: "")
    private let volumeBar = VolumeCapacityBar()
    private let volumeRow = NSStackView()
    private let status = NSTextField(labelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    private let table = SpaceResultTable()
    private var entries: [DirectorySpaceReport.Entry] = []
    private var maximum: Int64 = 1
    private var lastReportRoot: URL?
    private var selectionAfterReload: Set<URL> = []
    private var filterText = ""
    private weak var analysis: PaneSpaceAnalysis?
    private var directory: URL?
    var onSelection: (() -> Void)?
    var onOpen: ((DirectorySpaceReport.Entry) -> Void)?
    var onDrop: ((NSDraggingInfo, URL?) -> Bool)?
    var onActivate: (() -> Void)? { didSet { table.onActivate = onActivate } }
    var onKeyDown: ((NSEvent) -> Bool)? { didSet { table.onKeyDown = onKeyDown } }
    var onCommand: ((FileOutlineView.FileCommand) -> Void)? { didSet { table.onCommand = onCommand } }
    var menuProvider: ((Bool) -> NSMenu?)? { didSet { table.menuProvider = menuProvider } }

    private var category: DirectorySpaceReport.Category {
        DirectorySpaceReport.Category.allCases[max(0, picker.indexOfSelectedItem)]
    }

    var firstResponder: NSResponder { table }

    var selectedEntries: [DirectorySpaceReport.Entry] {
        table.selectedRowIndexes.compactMap { entries.indices.contains($0) ? entries[$0] : nil }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        picker.controlSize = .small
        picker.addItems(withTitles: DirectorySpaceReport.Category.allCases.map(\.title))
        picker.setAccessibilityLabel(L("空间筛选", "Space Filter"))
        picker.target = self
        picker.action = #selector(categoryChanged)
        action.bezelStyle = .rounded
        action.controlSize = .small
        action.target = self
        action.action = #selector(actionClicked)

        volumeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        volumeLabel.textColor = .secondaryLabelColor
        volumeLabel.lineBreakMode = .byTruncatingTail
        volumeBar.translatesAutoresizingMaskIntoConstraints = false
        volumeBar.heightAnchor.constraint(equalToConstant: 4).isActive = true
        volumeRow.orientation = .vertical
        volumeRow.alignment = .leading
        volumeRow.spacing = 3
        volumeRow.addArrangedSubview(volumeLabel)
        volumeRow.addArrangedSubview(volumeBar)
        volumeLabel.widthAnchor.constraint(equalTo: volumeRow.widthAnchor).isActive = true
        volumeBar.widthAnchor.constraint(equalTo: volumeRow.widthAnchor).isActive = true

        status.font = .systemFont(ofSize: 11, weight: .medium)
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor
        hint.maximumNumberOfLines = 2
        meter.style = .spinning
        meter.controlSize = .small
        meter.isDisplayedWhenStopped = false
        meter.setContentHuggingPriority(.required, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [picker, spacer, meter, action])
        controls.spacing = 5
        let top = NSStackView(views: [controls, volumeRow, status, hint])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 5
        for view in [controls, volumeRow, status, hint] { view.widthAnchor.constraint(equalTo: top.widthAnchor).isActive = true }

        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        name.title = L("项目", "Item")
        name.minWidth = 100
        name.width = 150
        name.resizingMask = [.autoresizingMask, .userResizingMask]
        let size = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        size.title = L("占用估算", "Estimated Size")
        size.minWidth = 74
        size.width = 96
        size.resizingMask = .userResizingMask
        table.addTableColumn(name)
        table.addTableColumn(size)
        table.allowsColumnResizing = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.cornerView = NSView()
        table.style = .plain
        table.rowHeight = 26
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClick)
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        table.setDraggingSourceOperationMask([.copy], forLocal: false)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        for subview in [top, scroll] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            top.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            top.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func display(directory: URL, analysis: PaneSpaceAnalysis) {
        if directory != self.directory {
            selectionAfterReload = []
            lastReportRoot = nil
        }
        self.directory = directory
        self.analysis = analysis
        updateVolumeCapacity()
        update(reloadRows: analysis.progress == nil || analysis.progress?.snapshot != nil || !entries.isEmpty)
    }

    func filter(_ text: String) {
        guard text != filterText else { return }
        filterText = text
        update(reloadRows: true)
    }

    func showDirectoryBreakdown(selecting url: URL) {
        if category != .children {
            picker.selectItem(at: 0)
            update(reloadRows: true)
        }
        select([url], scrollToSelection: true)
    }

    func select(_ urls: [URL], scrollToSelection: Bool) {
        let targets = Set(urls.map { $0.resolvingSymlinksInPath().standardizedFileURL })
        selectionAfterReload = targets
        let rows = entries.indices.filter { targets.contains(entries[$0].url.standardizedFileURL) }
        table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
        if scrollToSelection, let row = rows.first { table.scrollRowToVisible(row) }
    }

    private func updateVolumeCapacity() {
        guard let directory, let capacity = VolumeCapacityInfo.read(for: directory) else {
            volumeRow.isHidden = true
            return
        }
        volumeRow.isHidden = false
        volumeLabel.stringValue = capacity.summaryText
        volumeLabel.toolTip = capacity.summaryText
        volumeBar.fraction = capacity.usedFraction
    }

    private func update(reloadRows: Bool) {
        guard let analysis else { return }
        updateVolumeCapacity()
        if let progress = analysis.progress {
            status.stringValue = L("正在扫描… 已读取 \(progress.files) 个文件", "Scanning… \(progress.files) files read")
            action.title = L("取消", "Cancel")
            hint.stringValue = ""
            hint.textColor = .secondaryLabelColor
            meter.startAnimation(nil)
        } else {
            meter.stopAnimation(nil)
            action.title = L("重新扫描", "Rescan")
            if let report = analysis.report {
                let ranking = report.ranking(category)
                let more = ranking.count > ranking.entries.count
                    ? L(" · 显示 \(ranking.entries.count)/\(ranking.count) 项", " · Showing \(ranking.entries.count) of \(ranking.count)")
                    : ""
                status.stringValue = report.summary + more
                if let feedback = analysis.lastTrashFeedback {
                    hint.stringValue = feedback
                    hint.textColor = .controlAccentColor
                    hint.toolTip = L("实际腾出的磁盘空间以卷容量为准，点击「重新扫描」更新目录排行。", "Actual freed disk space is reflected by volume capacity. Click Rescan to update the rankings.")
                } else if analysis.stale {
                    hint.stringValue = L("目录已变化，请重新扫描以更新排行。", "The folder changed. Rescan to update the rankings.")
                    hint.textColor = .systemOrange
                } else {
                    hint.stringValue = category.reason ?? L("按文件报告的磁盘占用估算，包含隐藏文件。", "Estimated from reported file allocation, including hidden files.")
                    hint.textColor = .secondaryLabelColor
                    hint.toolTip = L("共享磁盘块可能重复计入。此数字用于比较文件占用。", "Shared blocks may be counted more than once. Use this estimate to compare files.")
                }
            } else {
                status.stringValue = L("扫描已停止", "Scan stopped")
                hint.stringValue = ""
                hint.textColor = .secondaryLabelColor
            }
        }
        status.toolTip = status.stringValue
        guard reloadRows else { return }
        let selected = Set(selectedEntries.map { $0.url.standardizedFileURL })
        if lastReportRoot == analysis.report?.root && !selected.isEmpty { selectionAfterReload = selected }
        lastReportRoot = analysis.report?.root
        let ranked = analysis.report?.ranking(category).entries ?? []
        entries = filterText.isEmpty ? ranked : ranked.filter {
            $0.url.path.localizedCaseInsensitiveContains(filterText)
        }
        maximum = max(entries.first?.bytes ?? 0, 1)
        table.reloadData()
        let retained = entries.indices.filter { selectionAfterReload.contains(entries[$0].url.standardizedFileURL) }
        table.selectRowIndexes(IndexSet(retained), byExtendingSelection: false)
    }

    @objc private func categoryChanged() {
        onActivate?()
        selectionAfterReload = Set(selectedEntries.map(\.url))
        update(reloadRows: true)
    }

    @objc private func actionClicked() {
        onActivate?()
        guard let directory, let analysis else { return }
        if analysis.isScanning { analysis.stop() }
        else { analysis.scan(directory) }
    }

    @objc private func doubleClick() {
        let row = table.clickedRow
        if entries.indices.contains(row) { onOpen?(entries[row]) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableViewSelectionDidChange(_ notification: Notification) { onSelection?() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row), let identifier = tableColumn?.identifier else { return nil }
        let entry = entries[row]
        if identifier.rawValue == "size" {
            let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? SpaceAmountCell) ?? SpaceAmountCell()
            cell.identifier = identifier
            cell.size.stringValue = entry.measuredSize
            cell.track.fraction = Double(entry.bytes ?? 0) / Double(maximum)
            cell.toolTip = entry.measuredSize
            return cell
        }
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
        cell.identifier = identifier
        let parent = entry.url.deletingLastPathComponent()
        if category == .children {
            cell.stringValue = entry.url.lastPathComponent
        } else if category == .buildProducts, let activity = entry.projectActivity {
            cell.stringValue = "\(entry.url.lastPathComponent)  ·  \(parent.lastPathComponent)  ·  \(activity.badgeText)"
        } else {
            cell.stringValue = "\(entry.url.lastPathComponent)  ·  \(parent.lastPathComponent)"
        }
        cell.lineBreakMode = .byTruncatingTail
        if let activity = entry.projectActivity {
            cell.toolTip = "\(entry.url.path) (\(activity.badgeText))"
        } else {
            cell.toolTip = entry.url.path
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        entries.indices.contains(row) ? entries[row].url as NSURL : nil
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        if entries.indices.contains(row), entries[row].isDirectory, !entries[row].isPackage {
            tableView.setDropRow(row, dropOperation: .on)
        }
        return fileDropOperation(info)
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation operation: NSTableView.DropOperation) -> Bool {
        let target = entries.indices.contains(row) && operation == .on
            && entries[row].isDirectory && !entries[row].isPackage ? entries[row].url : nil
        return onDrop?(info, target) ?? false
    }
}

private final class SpaceAmountCell: NSTableCellView {
    let size = NSTextField(labelWithString: "")
    let track = SpaceAmountBar()

    init() {
        super.init(frame: .zero)
        size.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        size.alignment = .right
        size.lineBreakMode = .byTruncatingMiddle
        let stack = NSStackView(views: [size, track])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            track.heightAnchor.constraint(equalToConstant: 3),
            track.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }
}

private final class SpaceAmountBar: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 1.5, yRadius: 1.5).fill()
        guard fraction > 0 else { return }
        let fill = NSRect(x: bounds.minX, y: bounds.minY, width: max(2, bounds.width * min(1, fraction)), height: bounds.height)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

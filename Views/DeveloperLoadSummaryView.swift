import AppKit

/// An observational view over the dashboard's existing process snapshot, never a sampler.
@MainActor
final class DeveloperLoadSummaryView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private enum SortColumn: String {
        case group, count, cpu, rss

        var title: String {
            switch self {
            case .group: return L("分类（采样）", "Sampled Category")
            case .count: return L("进程数", "Processes")
            case .cpu: return "% CPU"
            case .rss: return "RSS"
            }
        }
    }

    private var sortColumn: SortColumn = .cpu
    private var sortAscending = false
    private var summary: DeveloperLoadSummary?
    private var query = ""
    private var rows: [DeveloperLoadSummary.Row] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        let scroll = ColumnFittingScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = max(26, AppSettings.shared.listRowHeight + 2)
        table.allowsColumnResizing = true
        table.cornerView = NSView()
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.dataSource = self
        table.delegate = self
        let columns: [(SortColumn, CGFloat, CGFloat)] = [
            (.group, 240, 130), (.count, 85, 65), (.cpu, 104, 86), (.rss, 104, 86)
        ]
        for (key, width, minWidth) in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key.rawValue))
            col.width = width
            col.minWidth = minWidth
            col.resizingMask = key == .group ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            table.addTableColumn(col)
        }

        scroll.onViewportWidthChange = { [weak self, weak scroll] in
            guard let self, let scroll else { return }
            MaintenanceTableColumnFit.apply(to: self.table, viewport: scroll.contentView.bounds.width,
                primaryID: "group", primaryMinimum: 100, fixed: [
                    .init(id:"count",preferred:85,minimum:65),
                    .init(id:"cpu",preferred:104,minimum:78),
                    .init(id:"rss",preferred:104,minimum:85)])
        }
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        updateHeaders()
        rebuild()
    }

    required init?(coder: NSCoder) { nil }

    func setSummary(_ value: DeveloperLoadSummary?) {
        guard summary != value else { return }
        summary = value
        rebuild()
    }

    func applySearchFilter(_ value: String) {
        guard query != value else { return }
        query = value
        rebuild()
    }

    func syncAppearanceAndLanguage() {
        table.rowHeight = max(26, AppSettings.shared.listRowHeight + 2)
        updateHeaders()
        rebuild()
        table.reloadData()
    }

    private func updateHeaders() {
        let arrow = sortAscending ? " ↑" : " ↓"
        for column in table.tableColumns {
            guard let key = SortColumn(rawValue: column.identifier.rawValue) else { continue }
            column.title = key.title + (sortColumn == key ? arrow : "")
            switch key {
            case .group, .count:
                column.headerToolTip = coverageToolTip()
            case .cpu:
                column.headerToolTip = L("100% CPU = 1 核。", "100% CPU = one logical core.")
            case .rss:
                column.headerToolTip = L("RSS 包含共享页，不等于独占内存。", "RSS includes shared pages; it is not unique memory.")
            }
        }
    }

    private func coverageToolTip() -> String {
        let coverage: String
        if let summary, summary.observedCount > 0 {
            coverage = L("已观察 \(summary.observedCount)/\(summary.totalCount) 个进程（采样，非全量）。",
                         "Observed \(summary.observedCount)/\(summary.totalCount) processes (sample, not exhaustive).")
        } else {
            coverage = L("暂无可用进程样本。", "No process sample available yet.")
        }
        return coverage + " " + L("按可见进程名近似分组；— 表示样本中未观测到。",
                                  "Approximate grouping by executable name; — means not observed.")
    }

    private func rebuild() {
        // The displayed data remains a sample. Keep the scope available on demand,
        // without occupying a permanent row of the dashboard.
        let coverage = coverageToolTip()
        for key in [SortColumn.group, .count] {
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(key.rawValue))?.headerToolTip = coverage
        }
        let nextRows = (summary?.rows ?? [])
            .filter { query.isEmpty || $0.group.title.localizedCaseInsensitiveContains(query) }
            .sorted(by: precedes)
        guard nextRows != rows else { return }
        rows = nextRows
        table.reloadData() // at most 10 fixed classification rows; no animation or timers.
    }

    private func precedes(_ lhs: DeveloperLoadSummary.Row, _ rhs: DeveloperLoadSummary.Row) -> Bool {
        // Missing measurements are not zero: keep them beneath observed rows in
        // either numeric sort direction. Stable group IDs break ties across refreshes.
        if sortColumn != .group, (lhs.count == 0) != (rhs.count == 0) {
            return lhs.count > 0
        }

        func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
            a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        }
        let order: ComparisonResult
        switch sortColumn {
        case .group: order = lhs.group.title.localizedStandardCompare(rhs.group.title)
        case .count: order = compare(lhs.count, rhs.count)
        case .cpu: order = compare(lhs.cpuPercent, rhs.cpuPercent)
        case .rss: order = compare(lhs.rssBytes, rhs.rssBytes)
        }
        if order == .orderedSame { return lhs.group.rawValue < rhs.group.rawValue }
        return sortAscending ? order == .orderedAscending : order == .orderedDescending
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard tableView === table, let clicked = SortColumn(rawValue: tableColumn.identifier.rawValue) else { return }
        if clicked == sortColumn {
            sortAscending.toggle()
        } else {
            sortColumn = clicked
            sortAscending = clicked == .group
        }
        updateHeaders()
        rebuild()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier, rows.indices.contains(row) else { return nil }
        let value = rows[row]
        let label = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
        label.identifier = id
        label.font = id.rawValue == "group" ? .systemFont(ofSize: 12, weight: .medium) : .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.alignment = id.rawValue == "group" ? .left : .right
        label.textColor = value.count == 0 ? .tertiaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingTail
        switch id.rawValue {
        case "group": label.stringValue = value.group.title
        case "count": label.stringValue = value.count > 0 ? String(value.count) : "—"
        case "cpu": label.stringValue = value.count > 0 ? String(format: "%.1f%%", value.cpuPercent) : "—"
        case "rss": label.stringValue = value.count > 0 ? SystemTelemetrySnapshot.formatMemoryBytes(value.rssBytes) : "—"
        default: return nil
        }
        label.toolTip = label.stringValue
        return label
    }
}

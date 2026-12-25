import AppKit

/// An observational view over the dashboard's existing process snapshot, never a sampler.
@MainActor
final class DeveloperLoadSummaryView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let note = NSTextField(wrappingLabelWithString: "")
    private var summary: DeveloperLoadSummary?
    private var query = ""
    private var rows: [DeveloperLoadSummary.Row] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = 28
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        for (key, title, width, minWidth) in [
            ("group", L("观察分类（近似）", "Observed group (approx.)"), 240.0, 130.0),
            ("count", L("进程数", "Processes"), 85.0, 65.0),
            ("cpu", "% CPU", 100.0, 65.0),
            ("rss", "RSS", 105.0, 70.0)
        ] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            col.title = title
            col.width = width
            col.minWidth = minWidth
            col.resizingMask = key == "group" ? .autoresizingMask : []
            table.addTableColumn(col)
        }

        note.translatesAutoresizingMaskIntoConstraints = false
        note.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        note.textColor = .secondaryLabelColor
        note.maximumNumberOfLines = 0
        note.setContentHuggingPriority(.required, for: .vertical)
        note.setContentCompressionResistancePriority(.required, for: .vertical)
        addSubview(note)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            note.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            note.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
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
        table.tableColumns[0].title = L("观察分类（近似）", "Observed group (approx.)")
        table.tableColumns[1].title = L("进程数", "Processes")
        rebuild()
        table.reloadData()
    }

    private func rebuild() {
        let explanation = L("按可见进程名近似分组，不代表项目归属或因果。100% CPU = 1 核；RSS 包含共享页，不等于独占内存。— 表示样本未观测到。",
                            "Approximate grouping by observed executable; not project attribution or causality. 100% CPU = 1 core; RSS includes shared pages, not unique memory. — means not observed.")
        let coverage: String
        if let summary, summary.observedCount > 0 {
            coverage = L("已观察 \(summary.observedCount)/\(summary.totalCount) 个进程（活跃或资源占用靠前的样本，非全量）。",
                         "Observed \(summary.observedCount)/\(summary.totalCount) processes (active or top resource users, not exhaustive).")
        } else {
            coverage = L("暂无可用进程样本。", "No process sample available yet.")
        }
        let newNote = coverage + " " + explanation
        if note.stringValue != newNote { note.stringValue = newNote }
        let nextRows = (summary?.rows ?? []).filter { query.isEmpty || $0.group.title.localizedCaseInsensitiveContains(query) }
        guard nextRows != rows else { return }
        rows = nextRows
        table.reloadData() // at most 10 fixed classification rows; no animation or timers.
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
        return label
    }
}

import AppKit
import Darwin
import Foundation

/// System Settings is the authority for Spotlight exclusions. This FinderX panel
/// groups recognized cache paths into a multi-file native drag source so the user
/// can add them using Apple's documented Search Privacy UI. No private preference
/// files, background keystrokes, backup attributes, or volume-wide mdutil calls.
@MainActor
final class DeveloperIndexGuardWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = DeveloperIndexGuardWindowController()
    private let table = NSTableView()
    private let mode = NSSegmentedControl(labels: [L("自动缓存候选", "Automatic caches"), L("自定义排除目录", "Custom folders"), L("共享缓存 / 容器", "Tool caches / VMs")],
                                           trackingMode: .selectOne, target: nil, action: nil)
    private let modeControls = NSView()
    private let removeCustomButton = NSButton(title: L("移除候选", "Remove Candidates"), target: nil, action: nil)
    private var automaticControls: NSStackView!
    private var customControls: NSStackView!
    private var toolControls: NSStackView!
    private var toolEntries: [DeveloperToolInventoryEntry] = []
    private var toolTask: Task<Void, Never>?
    private var toolID = UUID()
    private var isTool: Bool { mode.selectedSegment == 2 }
    private let rootsPopup = NSPopUpButton()
    private let removeRootButton = NSButton(title: L("移除监听", "Stop Watching"), target: nil, action: nil)
    private let pinRootButton = NSButton(title: L("固定监听", "Watch Project"), target: nil, action: nil)
    private let stateLabel = NSTextField(wrappingLabelWithString: "")
    private let copyButton = NSButton(title: L("复制路径", "Copy Paths"), target: nil, action: nil)
    private let selectButton = NSButton(title: L("全选", "Select All"), target: nil, action: nil)
    private let verifyButton = NSButton(title: L("检查索引", "Check Index"), target: nil, action: nil)
    private let verificationLabel = NSTextField(wrappingLabelWithString: "")
    private enum Row: Sendable {
        case automatic(DeveloperIndexCandidate), custom(DeveloperIndexCustomDirectory), tool(DeveloperToolInventoryEntry)
        var path: String {
            switch self { case .automatic(let x): return x.path; case .custom(let x): return x.path; case .tool(let x): return x.path }
        }
        var identity: DeveloperIndexIdentity {
            switch self { case .automatic(let x): return x.identity; case .custom(let x): return x.identity; case .tool(let x): return x.identity }
        }
        var title: String {
            switch self {
            case .automatic(let x): return x.kind.title
            case .custom: return L("自定义目录", "Custom folder")
            case .tool(let x): return x.title
            }
        }
        func validatedURL() -> URL? {
            switch self { case .automatic(let x): return x.validatedURL(); case .custom(let x): return x.validatedURL(); case .tool(let x): return x.validatedURL() }
        }
        var canExport: Bool {
            if case .tool(let x) = self { return x.policy == .cache }
            return true
        }
        func exclusionURL() -> URL? { canExport ? validatedURL() : nil }
        var key: QueryKey { .init(path: path, identity: identity) }
    }
    private struct QueryKey: Hashable { let path: String; let identity: DeveloperIndexIdentity }
    private enum QueryState { case hits(Int, Date), present(Date), unavailable(Date) }
    private var queryResults: [QueryKey: QueryState] = [:]
    private var candidates: [Row] = []
    private var isCustom: Bool { mode.selectedSegment == 1 }
    private var roots: [String] = []
    private var verificationTask: Task<Void, Never>?
    private var verificationID = UUID()

    private init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 555),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = L("开发者索引优化", "Developer Index Guard")
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 620, height: 480)
        super.init(window: panel)
        panel.delegate = self
        setupUI()
        NotificationCenter.default.addObserver(self, selector: #selector(updateState),
                                               name: DeveloperIndexGuardService.didChange, object: nil)
    }
    required init?(coder: NSCoder) { nil }
    deinit { NotificationCenter.default.removeObserver(self) }

    func present() {
        showWindow(nil)
        DeveloperIndexGuardService.shared.setManagerState(isCustom || isTool ? .other : .automatic)
        DeveloperIndexGuardService.shared.scanNow()
        if isTool { refreshTools() }
        updateState()
        window?.center()
        window?.level = .normal
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        verificationID = UUID()
        verificationTask?.cancel(); verificationTask = nil
        toolID = UUID(); toolTask?.cancel(); toolTask = nil
        window?.level = .normal
        DeveloperIndexGuardService.shared.setManagerState(.closed)
    }

    private func setupUI() {
        guard let window else { return }
        let root = NSView()
        window.contentView = root
        let title = NSTextField(labelWithString: L("让 Spotlight 专注于源码，而不是构建产物", "Keep Spotlight focused on source, not build products"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: L(
            "自动发现开发缓存，也可单独添加任何允许的本地目录（包括隐藏目录）。仅在点击检查时查询索引；在系统的搜索隐私中拖入所选目录才能实际排除。不会删除文件、改名或关闭整盘索引。",
            "Discover development caches or explicitly add eligible local folders, including hidden ones. Index queries run only on request. Drag selected folders to system Search Privacy to apply exclusions. No files are deleted or renamed, and volume indexing stays on."))
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor

        let add = NSButton(title: L("添加开发目录…", "Add Project Root…"), target: self, action: #selector(addRoot))
        let refresh = NSButton(title: L("重新发现", "Rescan"), target: self, action: #selector(rescan))
        add.bezelStyle = .rounded; refresh.bezelStyle = .rounded
        rootsPopup.target = self; rootsPopup.action = #selector(rootSelectionChanged)
        rootsPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        removeRootButton.target = self; removeRootButton.action = #selector(removeRoot)
        pinRootButton.target = self; pinRootButton.action = #selector(pinRoot)
        automaticControls = NSStackView(views: [add, rootsPopup, pinRootButton, removeRootButton, refresh])
        automaticControls.orientation = .horizontal; automaticControls.spacing = 7; automaticControls.alignment = .centerY
        let addCustom = NSButton(title: L("选取目录…", "Choose Folders…"), target: self, action: #selector(chooseCustomFolders))
        let addPath = NSButton(title: L("输入路径…", "Enter Path…"), target: self, action: #selector(enterCustomPath))
        addCustom.bezelStyle = .rounded; addPath.bezelStyle = .rounded
        removeCustomButton.target = self; removeCustomButton.action = #selector(removeCustomFolders)
        customControls = NSStackView(views: [addCustom, addPath, removeCustomButton])
        customControls.orientation = .horizontal; customControls.spacing = 8; customControls.alignment = .centerY
        let refreshToolsButton = NSButton(title: L("刷新工具目录", "Refresh Tool Paths"), target: self, action: #selector(refreshTools))
        refreshToolsButton.bezelStyle = .rounded
        let vmHint = NSTextField(wrappingLabelWithString: L("不启动容器，不遍历缓存或虚拟机", "No container wake-up or cache/VM traversal"))
        vmHint.font = .systemFont(ofSize: 12); vmHint.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(vmHint)
        toolControls = NSStackView(views: [refreshToolsButton, vmHint])
        toolControls.orientation = .horizontal; toolControls.spacing = 8; toolControls.alignment = .centerY
        for controls in [automaticControls!, customControls!, toolControls!] {
            controls.translatesAutoresizingMaskIntoConstraints = false
            modeControls.addSubview(controls)
            NSLayoutConstraint.activate([
                controls.leadingAnchor.constraint(equalTo: modeControls.leadingAnchor),
                controls.trailingAnchor.constraint(lessThanOrEqualTo: modeControls.trailingAnchor),
                controls.topAnchor.constraint(equalTo: modeControls.topAnchor),
                controls.bottomAnchor.constraint(equalTo: modeControls.bottomAnchor)
            ])
        }
        mode.selectedSegment = 0; mode.target = self; mode.action = #selector(changeCandidateMode)
        customControls.isHidden = true; toolControls.isHidden = true
        stateLabel.font = .systemFont(ofSize: 12)
        stateLabel.textColor = .secondaryLabelColor

        let kindColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("kind"))
        kindColumn.title = L("类型", "Type"); kindColumn.width = 140; kindColumn.minWidth = 105
        let pathColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        pathColumn.title = L("候选目录（支持多选拖拽）", "Candidate folder (select and drag)")
        pathColumn.width = 470; pathColumn.minWidth = 200
        let countColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("indexCount"))
        countColumn.title = L("查询命中", "Query hits")
        countColumn.width = 115; countColumn.minWidth = 105
        table.addTableColumn(kindColumn); table.addTableColumn(pathColumn); table.addTableColumn(countColumn)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        countColumn.resizingMask = []
        kindColumn.resizingMask = []
        pathColumn.resizingMask = .autoresizingMask
        table.usesAlternatingRowBackgroundColors = true; table.rowHeight = 27
        table.allowsMultipleSelection = true; table.allowsEmptySelection = true
        table.dataSource = self; table.delegate = self
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        table.doubleAction = #selector(revealCandidate); table.target = self
        let scroll = GlassScrollView()
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder

        let openSettings = NSButton(title: L("搜索隐私设置…", "Search Privacy…"), target: self, action: #selector(openPrivacySettings))
        openSettings.bezelStyle = .rounded
        openSettings.toolTip = L("打开系统搜索隐私", "Open Search Privacy Settings")
        copyButton.toolTip = L("复制选中路径", "Copy Selected Paths")
        verifyButton.toolTip = L("检查索引结果", "Check Index Results")
        openSettings.keyEquivalent = ""
        selectButton.target = self; selectButton.action = #selector(selectAllCandidates)
        copyButton.target = self; copyButton.action = #selector(copyPaths)
        verifyButton.target = self; verifyButton.action = #selector(verify)
        let actions = NSStackView(views: [selectButton, copyButton, verifyButton, NSView(), openSettings])
        actions.orientation = .horizontal; actions.spacing = 8; actions.alignment = .centerY
        verificationLabel.font = .systemFont(ofSize: 12)
        verificationLabel.textColor = .secondaryLabelColor
        verificationLabel.stringValue = L("提示：选中所有需要排除的目录，打开系统设置 → 搜索隐私，再将选中行拖入列表。FinderX 不会将“未搜到结果”误报为已排除。", "Select the folders, open System Settings → Search Privacy, then drag the selected rows into its list. An empty index query is not proof of exclusion.")

        let stack = NSStackView(views: [title, detail, mode, modeControls, stateLabel, scroll, actions, verificationLabel])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            detail.widthAnchor.constraint(equalTo: stack.widthAnchor),
            modeControls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stateLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 170),
            actions.widthAnchor.constraint(equalTo: stack.widthAnchor),
            verificationLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    @objc private func updateState() {
        // Don't reload an off-screen candidate table on filesystem events.
        guard window?.isVisible == true else { return }
        let service = DeveloperIndexGuardService.shared
        let previous = Set(table.selectedRowIndexes.compactMap { candidates.indices.contains($0) ? candidates[$0].path : nil })
        candidates = isTool ? toolEntries.map(Row.tool) : isCustom ? service.customDirectories.map(Row.custom) : service.result.candidates.map(Row.automatic)
        let liveKeys = Set(service.customDirectories.map { Row.custom($0).key } + service.result.candidates.map { Row.automatic($0).key } + toolEntries.map { Row.tool($0).key })
        queryResults = queryResults.filter { liveKeys.contains($0.key) }
        table.reloadData()
        if !previous.isEmpty {
            table.selectRowIndexes(IndexSet(candidates.indices.filter { previous.contains(candidates[$0].path) }),
                                   byExtendingSelection: false)
        }
        let prior = selectedRoot
        roots = service.knownRoots
        rootsPopup.removeAllItems()
        if roots.isEmpty { rootsPopup.addItem(withTitle: L("尚未发现项目", "No project discovered")) }
        else {
            let watched = Set(AppSettings.shared.developerIndexGuardRoots)
            for path in roots {
                let name = URL(fileURLWithPath: path).lastPathComponent
                rootsPopup.addItem(withTitle: (watched.contains(path) ? "● " : "○ ") + name)
                rootsPopup.lastItem?.toolTip = path
            }
            if let prior, let index = roots.firstIndex(of: prior) { rootsPopup.selectItem(at: index) }
        }
        let state = service.result
        let monitoring = L(" · \(service.monitoredRoots.count) 个监听根", " · \(service.monitoredRoots.count) watched roots")
        let suffix = monitoring + (state.truncated ? L(" · 达到扫描预算，结果可能不完整", " · Scan budget reached; results may be incomplete") : "")
        if isTool {
            stateLabel.stringValue = toolTask != nil
                ? L("正在识别现有工具目录…", "Discovering existing tool paths…")
                : L("\(toolEntries.filter { $0.policy == .cache }.count) 个缓存候选 · \(toolEntries.filter { $0.policy != .cache }.count) 个需确认/仅查看 · 无后台监听",
                    "\(toolEntries.filter { $0.policy == .cache }.count) cache candidates · \(toolEntries.filter { $0.policy != .cache }.count) review/inspect only · no background watches")
        } else if isCustom {
            stateLabel.stringValue = L("\(candidates.count)/\(DeveloperIndexCustomDirectory.maximumCount) 个自定义候选 · 不自动扫描/监听这些目录 · 查询命中仅供参考",
                                       "\(candidates.count)/\(DeveloperIndexCustomDirectory.maximumCount) custom candidates · no automatic scans/watches · query hits are informational")
        } else {
        stateLabel.stringValue = !service.enabled
            ? L("发现已暂停；系统搜索隐私保持原样。请在系统增强设置中启用。", "Discovery paused; system Search Privacy is unchanged. Enable in System settings.")
            : service.isScanning
            ? L("正在后台识别开发缓存…", "Discovering development caches in the background…")
            : L("\(roots.count) 个开发目录 · \(candidates.count) 个排除候选 · 已检查 \(state.scannedEntries) 项 · \(state.inaccessible) 项不可访问\(suffix)",
                "\(roots.count) project roots · \(candidates.count) exclusion candidates · \(state.scannedEntries) entries checked · \(state.inaccessible) inaccessible\(suffix)")
        }
        rootSelectionChanged()
        updateSelection()
    }

    private var selectedRoot: String? {
        let index = rootsPopup.indexOfSelectedItem
        return roots.indices.contains(index) ? roots[index] : nil
    }

    private var selectedCandidates: [Row] {
        table.selectedRowIndexes.compactMap { candidates.indices.contains($0) ? candidates[$0] : nil }
    }

    @objc private func changeCandidateMode() {
        verificationID = UUID(); verificationTask?.cancel(); verificationTask = nil
        table.deselectAll(nil)
        renderCandidateMode()
        DeveloperIndexGuardService.shared.setManagerState(isCustom || isTool ? .other : .automatic)
        if isTool { refreshTools() } else { updateState() }
    }

    private func renderCandidateMode() {
        automaticControls.isHidden = isCustom || isTool; customControls.isHidden = !isCustom; toolControls.isHidden = !isTool
        selectButton.title = isTool ? L("选择有命中缓存", "Select Indexed Caches") : L("全选", "Select All")
        verificationLabel.stringValue = isTool
            ? L("建议先检查索引，选择有命中缓存；也可手选缓存。自定义工具路径需确认后加入自定义列表。虚拟机数据仅查看；宿主机挂载的数据库、日志可手动添加，源码保留。Docker 空闲节能在其自身设置中开启。",
                "Check index hits first, then select indexed caches or select cache rows manually. Review configured paths in Custom folders. VM data is inspect-only; add host-mounted database/log folders manually, preserve source. Enable Docker Resource Saver in Docker settings.")
            : isCustom
            ? L("可输入 ~/.claude、~/.codex 等路径。自定义列表只是候选，未自动加入系统搜索隐私；目录被替换后请重新选择确认。", "Enter paths such as ~/.claude or ~/.codex. Custom entries are candidates, not automatically applied system exclusions. Reselect a folder if replaced.")
            : L("选中需要排除的目录，打开系统搜索隐私并拖入。零命中不表示已确认排除。", "Select folders, open Search Privacy and drag them into the system list. Zero hits do not prove exclusion.")
    }

    #if DEBUG
    static func layoutAuditFixture() -> DeveloperIndexGuardWindowController {
        let controller = DeveloperIndexGuardWindowController()
        // Closing this isolated panel cannot change the shared service's manager state.
        controller.window?.delegate = nil
        return controller
    }

    func layoutAuditInstallCandidate(_ url: URL) {
        guard let item=DeveloperIndexCustomDirectory(url) else{return}
        candidates=[.custom(item)]
        table.reloadData()
    }

    func layoutAuditRenderMode(_ segment: Int) {
        mode.selectedSegment = segment
        renderCandidateMode()
        rootsPopup.removeAllItems()
        let name = String(repeating:"long-project-",count:14)
        let path = "/synthetic/" + name
        rootsPopup.addItem(withTitle: name)
        rootsPopup.lastItem?.toolTip = path
        rootsPopup.toolTip = path
        stateLabel.stringValue = L("发现 12 项候选目录；部分目录等待核验。", "12 candidate folders found; some still need verification.")
    }
    #endif

    @objc private func refreshTools() {
        guard toolTask == nil else { return }
        let id = UUID(); toolID = id
        toolTask = Task { [weak self] in
            let entries = await Task.detached(priority: .utility) { DeveloperToolInventory.discover() }.value
            guard let self, self.toolID == id, !Task.isCancelled else { return }
            self.toolEntries = entries; self.toolTask = nil; self.updateState()
        }
        updateState()
    }

    @objc private func chooseCustomFolders() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.title = L("选择自定义排除目录（支持隐藏目录）", "Choose Custom Folders (including hidden)")
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = true; panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            self.addCustomFolders(panel.urls)
        }
    }

    @objc private func enterCustomPath() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = L("输入自定义目录路径", "Enter a Custom Folder Path")
        alert.informativeText = L("支持绝对路径和 ~ 开头的隐藏目录。不会立即改变 macOS 索引配置。", "Absolute paths and ~ paths are supported, including hidden folders. macOS indexing is not changed automatically.")
        alert.addButton(withTitle: L("添加", "Add"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 385, height: 24))
        field.placeholderString = "~/.claude"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let input = (field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            guard input.hasPrefix("/") else {
                self.verificationLabel.stringValue = L("请输入存在的绝对目录路径或 ~/ 路径。", "Enter an existing absolute directory path or ~/ path.")
                return
            }
            self.addCustomFolders([URL(fileURLWithPath: input, isDirectory: true)])
        }
    }

    private func addCustomFolders(_ urls: [URL]) {
        let service = DeveloperIndexGuardService.shared
        let accepted = service.addCustomDirectories(urls)
        updateState()
        let rejected = urls.count - accepted
        verificationLabel.stringValue = L("已记录 \(accepted) 个候选，拒绝 \(rejected) 个（无效路径、软链、系统/卷根目录或数量上限）。未修改系统索引配置。",
                                          "Recorded \(accepted) candidates; rejected \(rejected) (invalid path, symlink, protected/volume root or limit). System indexing is unchanged.")
    }

    @objc private func removeCustomFolders() {
        guard isCustom else { return }
        DeveloperIndexGuardService.shared.removeCustomDirectories(Set(selectedCandidates.map(\.path)))
        updateState()
        verificationLabel.stringValue = L("已移除 FinderX 候选。系统搜索隐私列表中的既有排除项不受影响；若需恢复索引，请在系统中移除。", "FinderX candidates removed. Existing system Search Privacy entries are unchanged; remove them there to restore indexing.")
    }

    @objc private func rootSelectionChanged() {
        rootsPopup.toolTip = selectedRoot
        let watched = selectedRoot.map { AppSettings.shared.developerIndexGuardRoots.contains($0) } ?? false
        removeRootButton.isEnabled = selectedRoot != nil && watched
        pinRootButton.isEnabled = selectedRoot != nil && !watched
    }

    @objc private func pinRoot() {
        guard let path = selectedRoot else { return }
        if !DeveloperIndexGuardService.shared.addRoot(URL(fileURLWithPath: path, isDirectory: true)) {
            verificationLabel.stringValue = L("无法固定监听此目录：检查路径或根目录数量上限。", "Could not watch this root; check the path or root limit.")
        }
    }
    @objc private func removeRoot() {
        guard let path = selectedRoot else { return }
        DeveloperIndexGuardService.shared.removeRoot(path)
        verificationLabel.stringValue = L("已停止监听。此前系统搜索隐私列表中的排除项不受影响；恢复索引时请从系统列表移除对应目录。", "Watching stopped. Existing system Privacy entries were not changed; remove the corresponding folders there to restore indexing.")
    }
    @objc private func addRoot() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.title = L("选择开发项目或项目集合目录", "Choose Development Projects")
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            let service = DeveloperIndexGuardService.shared
            let rejected = panel.urls.filter { !service.addRoot($0) }.count
            if rejected > 0 {
                self.verificationLabel.stringValue = L("\(rejected) 个目录不符合本地开发根目录或数量要求。", "\(rejected) roots were rejected by the local project or root-limit checks.")
            }
        }
    }
    @objc private func rescan() { DeveloperIndexGuardService.shared.scanNow() }
    @objc private func selectAllCandidates() {
        table.selectRowIndexes(IndexSet(candidates.indices.filter { isBulkExclusionCandidate(candidates[$0]) }), byExtendingSelection: false)
        updateSelection()
    }

    @objc private func copyPaths() {
        let urls = selectedCandidates.compactMap { $0.validatedURL() }
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    @objc private func revealCandidate() {
        let row = table.clickedRow
        guard candidates.indices.contains(row), let url = candidates[row].validatedURL() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func openPrivacySettings() {
        let path: String
        if #available(macOS 26, *) { path = "x-apple.systempreferences:com.apple.Spotlight-Settings.extension" }
        else { path = "x-apple.systempreferences:com.apple.Siri-Settings.extension" }
        let opened = URL(string: path).map { NSWorkspace.shared.open($0) } ?? false
        if !opened, let fallback = URL(string: "x-apple.systempreferences:com.apple.preference.spotlight") {
            _ = NSWorkspace.shared.open(fallback)
        }
        // Explicit click brings this panel to the front as a source while System
        // Settings opens. It doesn't activate or control the other application's UI.
        window?.level = .floating
        verificationLabel.stringValue = L("在聚焦搜索设置中点击「搜索隐私」，把选中的行拖入列表。完成后可关闭本面板（不会自动修改系统设置）。", "Open Search Privacy in Spotlight Settings and drag the selected rows into the list. Close this panel when done; no system settings are changed automatically.")
    }

    @objc private func verify() {
        // Opt-in, bounded, sequential: avoid creating a new workload while optimizing indexing.
        let batch = selectedCandidates
        guard !batch.isEmpty, batch.count <= 8, verificationTask == nil else { return }
        let id = UUID(); verificationID = id
        verifyButton.isEnabled = false
        verificationLabel.stringValue = L("正在检查 Spotlight 当前查询结果…", "Checking current Spotlight query results…")
        verificationTask = Task { [weak self] in
            for candidate in batch {
                guard !Task.isCancelled else { return }
                let observation = await Task.detached(priority: .utility) {
                    guard let url = candidate.validatedURL() else { return DeveloperIndexQuery.Observation.unknown }
                    return DeveloperIndexQuery.probe(at: url)
                }.value
                guard let self, self.verificationID == id, !Task.isCancelled else { return }
                switch observation {
                case .count(let count): self.queryResults[candidate.key] = .hits(count, Date())
                case .present: self.queryResults[candidate.key] = .present(Date())
                case .unknown: self.queryResults[candidate.key] = .unavailable(Date())
                }
            }
            guard let self, self.verificationID == id, !Task.isCancelled else { return }
            self.verificationLabel.stringValue = L("已检查 \(batch.count) 个目录。表格显示命中数或已观察到命中；0 表示未观察到结果，不代表确认已排除。请以系统搜索隐私为准。",
                                                    "Checked \(batch.count) folders. The table shows a count or observed hit; zero means no observed results, not a confirmed exclusion. Search Privacy is authoritative.")
            self.verificationTask = nil
            self.updateState()
        }
    }

    private func isBulkExclusionCandidate(_ row: Row) -> Bool {
        guard row.canExport else { return false }
        guard isTool else { return true }
        switch queryResults[row.key] {
        case .hits(let count, let time): return count > 0 && Date().timeIntervalSince(time) < 600
        case .present(let time): return Date().timeIntervalSince(time) < 600
        default: return false
        }
    }

    private func updateSelection() {
        selectButton.isEnabled = candidates.contains(where: isBulkExclusionCandidate)
        copyButton.isEnabled = !selectedCandidates.isEmpty
        verifyButton.isEnabled = !selectedCandidates.isEmpty && selectedCandidates.count <= 8 && verificationTask == nil
        verifyButton.toolTip = L("一次最多检查 8 个目录", "Check up to 8 folders at a time")
        removeCustomButton.isEnabled = isCustom && !selectedCandidates.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int { candidates.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard candidates.indices.contains(row), let tableColumn else { return nil }
        let candidate = candidates[row]
        let column = tableColumn.identifier.rawValue
        let label = NSTextField(labelWithString: column == "kind" ? candidate.title : candidate.path)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = candidate.path
        label.font = .systemFont(ofSize: 12)
        if column == "kind", !candidate.canExport {
            label.textColor = .secondaryLabelColor
            label.toolTip = L("仅查询和复制路径，不作为批量排除项。", "Inspect or copy this path; not a bulk exclusion candidate.")
        }
        if column == "indexCount" {
            // Do not perform filesystem calls during table rendering; identities
            // are rechecked when the user queries or exports a directory.
            switch queryResults[candidate.key] {
            case .hits(let count, let time):
                label.stringValue = String(count)
                label.alignment = .right
                label.toolTip = L("查询时间：\(time.formatted())；0 不是已排除证明。", "Queried: \(time.formatted()); zero is not proof of exclusion.")
            case .present(let time):
                label.stringValue = L("有命中", "Hits found")
                label.toolTip = L("查询时间：\(time.formatted())；完整计数超时，但已观察到至少一个索引结果。", "Queried: \(time.formatted()); full count timed out, but at least one indexed result was observed.")
            case .unavailable(let time):
                label.stringValue = L("无法确认", "Unknown")
                label.toolTip = L("查询失败、超时或目录身份已变化：\(time.formatted())", "Query failed, timed out or folder changed: \(time.formatted())")
            case nil:
                label.stringValue = L("未检查", "Unchecked")
                label.textColor = .secondaryLabelColor
            }
        }
        return label
    }
    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard candidates.indices.contains(row), let url = candidates[row].exclusionURL() else { return nil }
        return url as NSURL
    }
}

/// User-triggered, path-scoped, bounded read-only query. A zero match count is
/// deliberately not translated into "excluded" since the store may still be updating.
enum DeveloperIndexQuery {
    enum Observation: Equatable, Sendable { case count(Int), present, unknown }
    private static let lock = NSLock()
    // Retain a child that did not exit within the termination budget; future
    // queries do not launch while it is still running.
    private static var unfinished: Process?
    private static func canStart() -> Bool {
        if unfinished?.isRunning == true { return false }
        unfinished = nil
        return true
    }
    // macOS 27 returned zero for FSName == "*" even in a known indexed repository.
    // ContentType wildcard was verified against an actual positive control.
    private static let predicate = "kMDItemContentType == \"*\""

    static func count(at url: URL, timeout: TimeInterval = 3) -> Int? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        guard canStart() else { return nil }
        return countQuery(at: url, timeout: timeout).value
    }

    static func probe(at url: URL, timeout: TimeInterval = 3, sampleTimeout: TimeInterval = 2) -> Observation {
        // Serial lock spans both stages, including termination. No global query,
        // no overlapping mdfind requests when the user switches selections.
        guard lock.try() else { return .unknown }
        defer { lock.unlock() }
        guard canStart() else { return .unknown }
        let result = countQuery(at: url, timeout: timeout)
        if let value = result.value { return .count(value) }
        guard result.stopped else { return .unknown }
        return firstHit(at: url, timeout: sampleTimeout) ? .present : .unknown
    }

    private static func process(at url: URL, count: Bool, output: Pipe, done: DispatchSemaphore) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = (count ? ["-count"] : []) + ["-onlyin", url.path, predicate]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in done.signal() }
        return process
    }

    private static func countQuery(at url: URL, timeout: TimeInterval) -> (value: Int?, stopped: Bool) {
        let pipe = Pipe()
        let done = DispatchSemaphore(value: 0)
        let child = process(at: url, count: true, output: pipe, done: done)
        do { try child.run() } catch { return (nil, true) }
        if done.wait(timeout: .now() + timeout) != .success {
            if child.isRunning { child.terminate() }
            let stopped = done.wait(timeout: .now() + 0.5) == .success
            if !stopped && child.isRunning { unfinished = child }
            return (nil, stopped)
        }
        guard child.terminationStatus == 0 else { return (nil, true) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let number = String(data: data, encoding: .utf8).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return (number.flatMap { $0 >= 0 ? $0 : nil }, true)
    }

    /// If a huge cache exceeds the exact count budget, observe at most a single
    /// byte of a path result; terminate our child immediately, retaining no paths.
    /// No first byte is not proof of zero and never changes the exclusion state.
    private static func firstHit(at url: URL, timeout: TimeInterval) -> Bool {
        let pipe = Pipe()
        let done = DispatchSemaphore(value: 0)
        let child = process(at: url, count: false, output: pipe, done: done)
        do { try child.run() } catch { return false }
        defer {
            if child.isRunning { child.terminate() }
            // Also close our pipe to avoid blocking the child on a full buffer.
            try? pipe.fileHandleForReading.close()
            if done.wait(timeout: .now() + 0.5) != .success && child.isRunning { unfinished = child }
        }
        let fd = pipe.fileHandleForReading.fileDescriptor
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let milliseconds = Int32(max(0, min(5, timeout)) * 1000)
        guard poll(&descriptor, 1, milliseconds) > 0, descriptor.revents & Int16(POLLIN) != 0 else { return false }
        var byte: UInt8 = 0
        // mdfind emits an absolute path for each match; only observe its leading slash.
        return read(fd, &byte, 1) == 1 && byte == 47
    }
}

@MainActor
final class DeveloperIndexGuardSettingsSection: NSView {
    private let enabledSwitch = NSSwitch()
    private let reminderSwitch = NSSwitch()
    private let status = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        enabledSwitch.target = self; enabledSwitch.action = #selector(changeEnabled)
        reminderSwitch.target = self; reminderSwitch.action = #selector(changeReminders)
        let manage = NSButton(title: L("管理索引候选…", "Manage Candidates…"), target: self, action: #selector(manageClicked))
        manage.bezelStyle = .rounded
        let controls = NSStackView(views: [manage, enabledSwitch])
        controls.orientation = .horizontal; controls.alignment = .centerY; controls.spacing = 8
        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: L("开发者索引优化（默认开启）", "Developer Index Guard (enabled by default)"),
                               subtitle: L("后台限量识别 Node、Rust、Python 虚拟环境、Maven、Gradle 构建缓存；另有按需共享缓存/容器发现、自定义隐藏目录。打开的开发项目会在本次会话自动刷新；固定根目录则跨启动监听，通过系统搜索隐私批量排除。不开关整盘索引，不更改真实文件。", "Bounded discovery of Node, Rust, Python environments, Maven and Gradle build caches; on-demand shared cache/VM inventory and custom hidden folders. Opened projects refresh in-session; pin roots to watch after relaunch. Exclude in Search Privacy without changing volume indexing or files."),
                               control: controls, searchAliases: "node_modules .git .claude .codex Go pip pnpm Docker Rust Cargo Maven Gradle cache Spotlight 索引 缓存"),
            SettingsUI.makeRow(title: L("新缓存发现提醒", "New Cache Discovery Alerts"),
                               subtitle: L("前台发现新候选才合并提示，复用灵动岛 HUD；不打断传输或其他提示。关闭提醒不会停止候选发现。", "Coalesced in-app HUD for newly discovered candidates; never interrupts transfers or other HUDs. Turning off alerts keeps discovery running."),
                               control: reminderSwitch),
            status
        ])
        status.font = .systemFont(ofSize: 12); status.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(status)
        let stack = NSStackView(views: [SettingsUI.makeSectionHeader(L("开发者系统压力", "Developer Resource Pressure")), card])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(sync), name: DeveloperIndexGuardService.didChange, object: nil)
        sync()
    }
    required init?(coder: NSCoder) { nil }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func sync() {
        let service = DeveloperIndexGuardService.shared
        enabledSwitch.state = service.enabled ? .on : .off
        reminderSwitch.state = AppSettings.shared.developerIndexGuardNotificationsEnabled ? .on : .off
        status.stringValue = service.enabled
            ? L("已启用候选发现 · \(service.result.candidates.count) 自动候选 · \(service.customDirectories.count) 自定义 · 并非系统已排除项", "Discovery enabled · \(service.result.candidates.count) automatic · \(service.customDirectories.count) custom · not confirmed system exclusions")
            : L("已暂停自动发现；\(service.customDirectories.count) 个自定义候选仍可管理。既有系统设置不变。", "Discovery paused; \(service.customDirectories.count) custom candidates remain available. System settings are unchanged.")
    }
    @objc private func changeEnabled() {
        AppSettings.shared.developerIndexGuardEnabled = enabledSwitch.state == .on
        DeveloperIndexGuardService.shared.syncRunningState()
        sync()
    }
    @objc private func changeReminders() {
        AppSettings.shared.developerIndexGuardNotificationsEnabled = reminderSwitch.state == .on
        DeveloperIndexGuardService.shared.refreshDiscoveryReminder()
        sync()
    }
    @objc private func manageClicked() { DeveloperIndexGuardWindowController.shared.present() }
}

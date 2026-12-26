import AppKit

/// NSWorkspace exposes application lifetime, not the task/turn lifecycle of a
/// third-party agent. This read-only indicator deliberately never claims an
/// active task, infers activity from CPU, or reads private agent history.
@MainActor
final class SpatialDockAgentProvider {
    var onChange: (([SpatialDockActivitySnapshot]) -> Void)?

    enum Product: String, CaseIterable, Hashable, Sendable {
        case codex = "com.openai.codex"
        case claude = "com.anthropic.claudefordesktop"
        case cursor = "com.todesktop.230313mzl4w4u92"
        case antigravity = "com.google.antigravity"

        var title: String {
            switch self {
            case .codex: return "Codex"
            case .claude: return "Claude"
            case .cursor: return "Cursor"
            case .antigravity: return "Antigravity"
            }
        }
    }

    /// Exact identifiers only: exclude general ChatGPT, terminals, editors,
    /// Electron/Node helpers and similarly named unverified apps.
    nonisolated static func runningProducts(bundleIDs: [String]) -> [Product] {
        let known = Set(bundleIDs.compactMap(Product.init(rawValue:)))
        return Product.allCases.filter { known.contains($0) }
    }

    private var tokens: [NSObjectProtocol] = []
    private var running = false
    private var generation: UInt64 = 0
    private var lastProducts: [Product] = []
    private var lastActivated: pid_t?

    func start() {
        guard !running else { return }
        running = true
        generation &+= 1
        let currentGeneration = generation
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didLaunchApplicationNotification,
                      NSWorkspace.didTerminateApplicationNotification,
                      NSWorkspace.didActivateApplicationNotification,
                      NSWorkspace.sessionDidBecomeActiveNotification] {
            tokens.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                let product = app?.bundleIdentifier.flatMap(Product.init(rawValue:))
                // Session reacquisition is a workspace-wide reconciliation;
                // otherwise ignore unrelated application events.
                guard product != nil || event == NSWorkspace.sessionDidBecomeActiveNotification else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.running, self.generation == currentGeneration else { return }
                    if event == NSWorkspace.didActivateApplicationNotification {
                        self.lastActivated = pid
                        return
                    }
                    self.refresh()
                }
            })
        }
        refresh(force: true)
    }

    func stop() {
        guard running else { return }
        running = false
        generation &+= 1
        let center = NSWorkspace.shared.notificationCenter
        for token in tokens { center.removeObserver(token) }
        tokens.removeAll()
        lastProducts.removeAll()
        lastActivated = nil
        onChange?([])
    }

    private func identifiedApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.bundleIdentifier.flatMap(Product.init(rawValue:)) != nil
        }
    }

    private func refresh(force: Bool = false) {
        let apps = identifiedApps()
        let products = Self.runningProducts(bundleIDs: apps.compactMap(\.bundleIdentifier))
        guard force || products != lastProducts else { return }
        lastProducts = products
        guard !products.isEmpty else { onChange?([]); return }
        let names = products.map(\.title).joined(separator: " · ")
        onChange?([SpatialDockActivitySnapshot(
            kind: .agent,
            title: L("\(products.count) 个 AI 应用已打开", "\(products.count) AI apps open"),
            detail: L("任务状态未知 · \(names)", "Task status unknown · \(names)"),
            symbol: "sparkles",
            progress: nil,
            active: false,
            urgency: false,
            shortLabel: L("\(products.count) 个应用", "\(products.count) AI apps"),
            compactDetail: L("任务未知","Tasks ?")
        )])
    }

    func open(_ kind: SpatialDockActivityKind) {
        guard kind == .agent else { return }
        // Explicit click only. Never launch a new agent or access conversations.
        let apps = identifiedApps()
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let target = apps.first { $0.processIdentifier == frontmostPID }
            ?? apps.first { $0.processIdentifier == lastActivated }
            ?? apps.sorted {
                ($0.bundleIdentifier ?? "", $0.processIdentifier) < ($1.bundleIdentifier ?? "", $1.processIdentifier)
            }.first
        guard let target,!target.isTerminated else {
            (NSApp.delegate as? AppDelegate)?.openSettingsMaintenance(.agents)
            return
        }
        target.activate(options: [])
    }
}

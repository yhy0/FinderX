import Foundation

/// Classification of already-observed executable labels, not causality or process-tree attribution.
/// No OS calls, filesystem lookups, subprocesses or additional telemetry.
struct DeveloperLoadSummary: Equatable {
    enum Group: Int, CaseIterable {
        case spotlight, quickLook, windowServer, sync, backup, fileEvents, compilers, agents, virtualization, unclassified

        var title: String {
            switch self {
            case .spotlight: return "Spotlight"
            case .quickLook: return "Quick Look"
            case .windowServer: return "WindowServer"
            case .sync: return L("同步 / 云服务", "Sync / cloud services")
            case .backup: return L("备份", "Backup")
            case .fileEvents: return "FSEvents"
            case .compilers: return L("编译 / 代码索引", "Build / code indexing")
            case .agents: return L("具名 AI Agent", "Named AI agents")
            case .virtualization: return L("虚拟化 / 容器", "Virtualization / containers")
            case .unclassified: return L("其他 / 未识别", "Other / unclassified")
            }
        }

        // Prefer the executable name over the UI display name, which may describe an app
        // rather than a worker. A bare name supplied by proc_name is a weaker but useful hint.
        static func classify(_ process: SystemProcessUsage) -> Group {
            let path = process.executablePath
            let name = ((path.isEmpty ? process.name : path) as NSString).lastPathComponent.lowercased()
            switch name {
            case "mds", "mds_stores", "mdworker", "mdworker_shared", "mdwrite", "mdsync": return .spotlight
            case "quicklookd", "quicklookuiservice", "quicklookthumbnailing", "com.apple.quicklook.thumbnailsagent",
                 "quicklooksatellite", "com.apple.quicklook.ui.helper", "com.apple.quicklook.thumbnailing.extension": return .quickLook
            case "windowserver": return .windowServer
            case "bird", "cloudd", "fileproviderd", "onedrive", "dropbox", "googledrivefs": return .sync
            case "backupd", "backupd-helper": return .backup
            case "fseventsd": return .fileEvents
            case "swift", "swiftc", "swift-frontend", "swift-driver", "swift-build", "swift-package",
                 "sourcekit-lsp", "sourcekitservice", "clang", "clang++", "clangd", "xcodebuild", "xcbuild",
                 "swift-build-tool", "rustc", "cargo", "rust-analyzer", "ninja", "cmake", "tsc", "go", "gopls", "javac", "gradle", "mvn", "pip", "pip3", "uv", "uvx": return .compilers
            case "codex", "claude", "gemini", "opencode", "aider": return .agents
            case "com.docker.backend", "com.docker.virtualization", "com.apple.virtualization.virtualmachine",
                 "qemu-system-aarch64", "qemu-system-x86_64", "vfkit", "lima", "limactl", "colima", "orbstack", "orb", "virtiofsd", "vmware-vmx": return .virtualization
            default: return .unclassified
            }
        }
    }

    struct Row: Equatable {
        let group: Group
        var count = 0
        var cpuPercent = 0.0  // 100% = one logical core
        var rssBytes: Int64 = 0 // sum of resident sizes (may overlap shared pages)
    }

    let rows: [Row]
    let observedCount: Int
    let totalCount: Int

    init(full: [SystemProcessUsage], topCPU: [SystemProcessUsage], topMemory: [SystemProcessUsage], totalCount: Int) {
        var rows = Group.allCases.map { Row(group: $0) }
        var seen = Set<Int32>()
        // The three slices are from the same process sample. Include top memory even
        // when CPU ordering has cut it from the 160-row list, and never double-count a PID.
        for slice in [full, topCPU, topMemory] {
            for process in slice where process.pid > 0 && seen.insert(process.pid).inserted {
                let index = Group.classify(process).rawValue
                rows[index].count += 1
                if process.cpuPercent.isFinite { rows[index].cpuPercent += max(0, process.cpuPercent) }
                let (sum, overflow) = rows[index].rssBytes.addingReportingOverflow(max(0, process.memoryBytes))
                rows[index].rssBytes = overflow ? Int64.max : sum
            }
        }
        self.rows = rows
        self.observedCount = seen.count
        self.totalCount = max(seen.count, totalCount)
    }

    init(snapshot: SystemTelemetrySnapshot) {
        self.init(full: snapshot.allProcesses, topCPU: snapshot.topCPUProcesses,
                  topMemory: snapshot.topMemoryProcesses, totalCount: snapshot.totalProcessCount)
    }
}

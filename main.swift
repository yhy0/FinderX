import AppKit
import Foundation

let args = CommandLine.arguments
if args.count == 2, args[1] == SpatialNativeDockLease.helperArgument {
    exit(SpatialNativeDockLease.runHelper(recoveryOnly: false))
}
if args.count == 2, args[1] == SpatialNativeDockLease.recoveryArgument {
    exit(SpatialNativeDockLease.runHelper(recoveryOnly: true))
}
if args.contains("--dry-run-junk") {
    let report = JunkCleanupScanner.dryRunSync()
    print("=== Finder X Junk Cleanup Dry-Run Preview ===")
    print("Total items: \(report.totalItems) | Total: \(FileItem.formattedSize(report.totalBytes)) | Default checked (safe): \(FileItem.formattedSize(report.recommendedBytes))")
    if !report.skippedRunningApps.isEmpty {
        print("Skipped running apps (\(report.skippedRunningApps.count)): \(report.skippedRunningApps.joined(separator: ", "))")
    }
    print("")
    for cat in report.categories {
        print("[\(cat.category.title)] \(cat.items.count) items · \(FileItem.formattedSize(cat.totalBytes))")
        for item in cat.items {
            let mark = item.defaultSelected ? "[x]" : "[ ]"
            let tag = item.safety == .safe ? "SAFE" : "REVIEW"
            let state = item.isCleanupSelectable ? "SELECTABLE" : "READ_ONLY"
            let size = item.cliPreview?.summaryText ?? (item.isPreviewOnly
                ? item.previewSpecificBytes.map { FileItem.formattedSize($0) } ?? "Unknown"
                : FileItem.formattedSize(item.bytes))
            print("  \(mark) [\(tag)] [\(state)] \(size) (\(item.fileCount) files) | \(item.name) -> \(item.url.path)")
            if let preview = item.cliPreview {
                print("    \(preview.statusText): \(preview.explanation)")
            } else if item.isPreviewOnly || item.isScopedCacheLeaf {
                print("    \(item.detail)")
            }
        }
    }
    exit(0)
}

if args.contains("--dry-run-orphans") {
    MainActor.assumeIsolated {
        let sema = DispatchSemaphore(value: 0)
        var found: [OrphanLeftoverItem] = []
        let ignored = Set(AppSettings.shared.ignoredOrphanPaths)
        AppUninstallerScanner.scanOrphanLeftovers(
            ignoredPaths: ignored,
            control: FileOperationCancellation(),
            progress: { _, _, _ in },
            completion: { items in
                found = items
                sema.signal()
            }
        )
        // Pump RunLoop briefly since completion dispatches to DispatchQueue.main
        while sema.wait(timeout: .now() + 0.05) == .timedOut {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        let totalBytes = found.reduce(Int64(0)) { $0 + $1.bytes }
        print("=== Finder X Orphan Leftovers Dry-Run Preview ===")
        print("Total candidates: \(found.count) | Total size: \(FileItem.formattedSize(totalBytes))")
        print("")
        for item in found {
            let grp = item.group == .library ? "LIB" : "HIDDEN"
            let daysStr = item.daysAgo().map { "\($0)d ago" } ?? "unknown"
            print("  [\(grp)] \(FileItem.formattedSize(item.bytes)) | \(daysStr) | \(item.locationLabel) | \(item.name) -> \(item.url.path)")
        }
        exit(0)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

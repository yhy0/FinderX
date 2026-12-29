import AppKit
import Foundation
import ApplicationServices
import CoreGraphics

let args = CommandLine.arguments
if args.count == 2, args[1] == SpatialNativeDockLease.helperArgument {
    exit(SpatialNativeDockLease.runHelper(recoveryOnly: false))
}
if args.count == 2, args[1] == SpatialNativeDockLease.recoveryArgument {
    exit(SpatialNativeDockLease.runHelper(recoveryOnly: true))
}
// Explicit, read-only native diagnostics. LaunchServices can run the signed
// bundle without starting the regular app, Dock lease, settings or polling.
// Counts only: no window titles, browser profiles or document content.
if args.count >= 3, args[1] == "--diagnose-dock-window-menu" {
    print("DOCK_MENU_DIAGNOSTIC capture=\(CGPreflightScreenCaptureAccess()) accessibility=\(AXIsProcessTrusted())")
    for bundle in args.dropFirst(2) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
              !app.isTerminated else { print("DOCK_MENU_DIAGNOSTIC bundle=\(bundle) notRunning"); continue }
        let pid = app.processIdentifier
        for iteration in 1...3 {
            let start = ProcessInfo.processInfo.systemUptime
            let result = SpatialDockWindowIndex.readMenuWindowCandidates(pid: pid, deadline: start + 0.7, shouldProceed: { true })
            print("DOCK_MENU_DIAGNOSTIC bundle=\(bundle) round=\(iteration) rows=\(result.rows.count) native=\(result.rows.filter(\.nativeMenuOnly).count) unmapped=\(result.rows.filter { $0.nativeMenuReference != nil }.count) partial=\(result.partial) ms=\(Int((ProcessInfo.processInfo.systemUptime-start)*1000))")
        }
    }
    exit(0)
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

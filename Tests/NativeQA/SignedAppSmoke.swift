import AppKit
import CoreGraphics
import Foundation
import Darwin

func hasVMEvidence() -> Bool {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname("kern.hv_vmm_present", &value, &size, nil, 0) == 0 && value == 1
}

// Both the script and this helper check the dedicated account guard.
// This is a disposable-VM signed-app lifecycle smoke, not permission E2E.
guard ProcessInfo.processInfo.environment["FINDERX_QA_DISPOSABLE_VM"] == "1",
      NSUserName() == "finderxqa", hasVMEvidence(),
      CommandLine.arguments.count == 2,
      let marker = try? String(contentsOf: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".finderx-disposable-qa-vm"), encoding: .utf8),
      marker.trimmingCharacters(in: .newlines) == "FinderX disposable QA VM" else {
    fputs("REFUSED: not a dedicated QA account\n", stderr)
    exit(64)
}
let workspace = NSWorkspace.shared
let identifier = "com.local.FinderX"
let target = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
let qaDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("FinderX-QA")
guard target.path.hasPrefix(qaDirectory.resolvingSymlinksInPath().path + "/"),
      Bundle(url: target)?.bundleIdentifier == identifier,
      NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else {
    fputs("REFUSED: expected staged bundle and no running FinderX\n", stderr)
    exit(64)
}
func wait(_ seconds: Double, _ predicate: () -> Bool) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    repeat {
        if predicate() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    } while ProcessInfo.processInfo.systemUptime < deadline
    return predicate()
}
var launched: NSRunningApplication?
var launchError: Error?
var launchFinished = false
let configuration = NSWorkspace.OpenConfiguration()
configuration.activates = true // Dedicated GUI VM only; this is a normal open request.
workspace.openApplication(at: target, configuration: configuration) { app, error in
    launched = app
    launchError = error
    launchFinished = true
}
guard wait(20, { launchFinished }), let app = launched, launchError == nil,
      app.bundleURL?.resolvingSymlinksInPath() == target else {
    fputs("FAIL: launch could not establish the exact FinderX process\n", stderr)
    exit(1)
}
let started = wait(20) { app.isFinishedLaunching && !app.isTerminated }
func hasWindow() -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    return windows.contains {
        guard ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier,
              ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              let bounds = $0[kCGWindowBounds as String] as? [String: Any],
              let width = bounds["Width"] as? NSNumber, let height = bounds["Height"] as? NSNumber else { return false }
        return width.doubleValue >= 300 && height.doubleValue >= 200
    }
}
let visibleWindow = started && wait(20) { hasWindow() || app.isTerminated } && !app.isTerminated && hasWindow()
// Always request graceful shutdown of this one identified process; never force-quit on timeout.
let exited = app.isTerminated || (app.terminate() && wait(20) { app.isTerminated })
print("FINDERX_SIGNED_SMOKE pid=\(app.processIdentifier) launch=\(started) visibleWindow=\(visibleWindow) gracefulExit=\(exited)")
if !started || !visibleWindow || !exited {
    fputs("FAIL: lifecycle not confirmed; inspect the disposable VM, no forced termination performed\n", stderr)
    exit(1)
}

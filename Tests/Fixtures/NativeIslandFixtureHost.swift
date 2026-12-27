#if FINDERX_NATIVE_ACTIVITYKIT
import AppKit
import ActivityKit

// The test links the actual coordinator and shared attributes, not Finder X's
// application entry point. No actual user file/transfer/setting is touched.
enum DebugLog {
    static func info(_ category: String, _ message: String) { print("\(category): \(message)") }
}

@available(macOS 27.3, *)
@MainActor
private final class FixtureDelegate: NSObject, NSApplicationDelegate {
    let foreground: Bool
    let result: URL
    let priorFrontPID: pid_t?
    private var window: NSWindow?
    init(foreground: Bool, result: URL) {
        self.foreground = foreground
        self.result = result
        priorFrontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if foreground {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Finder X isolated Live Activity QA"
            window.contentView = NSTextField(labelWithString: "Synthetic progress • exits automatically")
            window.center()
            window.makeKeyAndOrderFront(nil)
            self.window = window
            NSApp.activate(ignoringOtherApps: true)
        }
        Task { @MainActor in
            let c = NativeIslandProgressCoordinator(eligible: { _ in true })
            var lines: [String] = []
            func record(_ value: String) {
                lines.append(value)
                try? lines.joined(separator: "\n").write(to: result, atomically: true, encoding: .utf8)
            }
            if foreground {
                for _ in 0..<20 where !NSApp.isActive {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            record("foreground=\(NSApp.isActive)")
            record("authorization=\(ActivityAuthorizationInfo().areActivitiesEnabled)")
            let accepted = c.present(id: "fixture", symbol: "doc.zipper", fraction: 0.25,
                                     canCancel: true, onNativeDisplay: true, onLost: { _ in record("lost") })
            record("accepted=\(accepted)")
            if accepted {
                let a = Activity<FinderXNativeProgressAttributes>.activities.first
                record("created=\(a != nil) state=\(String(describing: a?.activityState)) percent=\(String(describing: a?.content.state.percent))")
                _ = c.present(id: "fixture", symbol: "doc.zipper", fraction: 0.58,
                              canCancel: false, onNativeDisplay: true, onLost: { _ in record("lost") })
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                let updated = Activity<FinderXNativeProgressAttributes>.activities.first
                record("updatedPercent=\(String(describing: updated?.content.state.percent)) canCancel=\(String(describing: updated?.content.state.canCancel))")
            }
            await c.finishForTermination()
            record("remaining=\(Activity<FinderXNativeProgressAttributes>.activities.count)")
            if foreground, NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
               let priorFrontPID, priorFrontPID != ProcessInfo.processInfo.processIdentifier {
                NSRunningApplication(processIdentifier: priorFrontPID)?.activate(options: [])
            }
            record("done=true")
            NSApp.terminate(nil)
        }
    }
}

@main
struct FixtureEntry {
    @MainActor static func main() {
        guard #available(macOS 27.3, *), CommandLine.arguments.count == 3 else { return }
        let foreground = CommandLine.arguments[1] == "--foreground"
        let app = NSApplication.shared
        app.setActivationPolicy(foreground ? .regular : .accessory)
        let delegate = FixtureDelegate(foreground: foreground, result: URL(fileURLWithPath: CommandLine.arguments[2]))
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
#endif

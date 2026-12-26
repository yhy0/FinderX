import AppKit
import CoreGraphics
import ApplicationServices
import XCTest
import SpaceBridge
@testable import FinderX

final class SpatialDockProcessMoveLiveTests: XCTestCase {
    @MainActor
    func testLiveExternalAppMovesBothWindowsThroughPinnedEntry() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_PROCESS_MOVE_LIVE"] == "1" else {
            throw XCTSkip("Opt-in temporary external application, two ordinary desktops required")
        }
        guard FinderXSupportsProcessSpaceAssignment() else { throw XCTSkip("Process assignment symbol unavailable") }
        let displays = NSScreen.screens.compactMap { screen in
            SpatialDockController.displayID(screen).map { SpatialDockDisplay(id: $0, bounds: CGDisplayBounds($0)) }
        }
        guard displays.count == 1,
              let desktop = SpatialDockSpaceScope.topology(displays: displays)?.first,
              desktop.isOrdinary,
              let remote = desktop.ordinaryIDs.first(where: { $0 != desktop.currentID }) else {
            throw XCTSkip("Single display with two ordinary desktops required")
        }
        let here = desktop.currentID
        let previous = NSWorkspace.shared.frontmostApplication
        func current() -> Bool {
            SpatialDockSpaceScope.topology(displays: displays)?.first?.currentID == here
        }
        func wait(_ seconds: Double, _ check: () -> Bool) -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            repeat {
                if check() { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.025))
            } while ProcessInfo.processInfo.systemUptime < deadline
            return check()
        }

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXProcessQA-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let bundle = temporary.appendingPathComponent("FinderXProcessQA.app")
        let executable = bundle.appendingPathComponent("Contents/MacOS/Fixture")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        let token = UUID().uuidString
        let info: [String: Any] = ["CFBundleIdentifier": "com.local.FinderX.ProcessQA.\(token)",
                                  "CFBundleName": "FinderX Process QA", "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let source = temporary.appendingPathComponent("Fixture.m")
        try """
        #import <AppKit/AppKit.h>
        int main(int argc, const char **argv) {
          @autoreleasepool {
            if (argc != 2) return 1;
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
            NSWindow *a = [[NSWindow alloc] initWithContentRect:NSMakeRect(80,180,360,240) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
            NSWindow *b = [[NSWindow alloc] initWithContentRect:NSMakeRect(480,180,360,240) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
            a.title=@"Unsigned draft A"; b.title=@"Unsigned draft B";
            [a orderFrontRegardless]; [b orderFrontRegardless];
            [[[NSString alloc] initWithFormat:@"%d %d", (int)a.windowNumber, (int)b.windowNumber]
              writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [NSApp run];
          }
          return 0;
        }
        """.write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/clang")
        compiler.arguments = ["-fobjc-arc", "-framework", "AppKit", source.path, "-o", executable.path]
        try compiler.run(); compiler.waitUntilExit()
        XCTAssertEqual(compiler.terminationStatus, 0)
        guard current(), compiler.terminationStatus == 0 else { throw XCTSkip("Desktop changed while preparing fixture") }
        let path = temporary.appendingPathComponent("ids")
        let child = Process()
        child.executableURL = executable
        child.arguments = [path.path]
        try child.run()
        defer {
            if child.isRunning { child.terminate(); child.waitUntilExit() }
            if current(), NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier {
                _ = previous?.activate(options: [])
            }
        }
        guard wait(3, { FileManager.default.fileExists(atPath: path.path) }), current() else {
            throw XCTSkip("Fixture not ready or desktop changed")
        }
        let ids = Set(try String(contentsOf: path, encoding: .utf8).split(separator: " ").compactMap { CGWindowID($0) })
        XCTAssertEqual(ids.count, 2)
        let pid = child.processIdentifier
        guard ids.count == 2, let app = NSRunningApplication(processIdentifier: pid),
              let identity = SpatialDockProcessIdentity.read(app),
              wait(2, { ids.allSatisfy { SpatialDockSpaceScope.spaces(for: [$0]) == Set([here]) } }), current() else {
            throw XCTSkip("Could not prove fixture ownership on starting desktop")
        }
        XCTAssertEqual(FinderXAssignProcessToSpace(pid, remote), 0)
        guard wait(2, { ids.allSatisfy { SpatialDockSpaceScope.spaces(for: [$0]) == Set([remote]) } }), current() else {
            XCTFail("Fixture did not reach remote ordinary desktop"); return
        }
        let index = SpatialDockWindowIndex()
        let interaction = index.beginInteraction()
        var result: SpatialDockPinnedHereResult?
        let started = ProcessInfo.processInfo.systemUptime
        index.openRunningPinnedAppHere(pid: pid, display: desktop.display, displays: displays,
                                      expectedIdentity: identity, token: interaction, expectedSpace: here,
                                      moveMode: .entireProcess, openOwnWindow: { XCTFail("External process must not create Finder X window"); return false },
                                      completion: { result = $0 })
        XCTAssertTrue(wait(3, { result != nil }), "Process move completion")
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - started)*1000)
        let arrived = ids.allSatisfy { SpatialDockSpaceScope.spaces(for: [$0]) == Set([here]) }
        let sameIDs = SpatialDockSpaceScope.processOwnedWindowIDs(pid: pid).map { ids.isSubset(of: $0) } == true
        let focused = wait(1, { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid })
        let visible = SpatialDockSpaceScope.windowMetadata(regularPIDs: [pid])?.visible.keys.contains(where: { ids.contains($0) }) == true
        print("SPATIAL_PROCESS_LIVE result=\(String(describing: result)) elapsedMs=\(elapsed) arrived=\(arrived) sameIDs=\(sameIDs) currentDesktopUnchanged=\(current()) frontmost=\(focused) visible=\(visible)")
        XCTAssertTrue(arrived)
        XCTAssertTrue(sameIDs)
        XCTAssertTrue(current())
        XCTAssertTrue(result == .focused || result == .movedHere)
        XCTAssertTrue(focused && visible, "App must be frontmost and have a visible original window")
    }
}

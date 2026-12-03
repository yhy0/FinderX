import AppKit
import ApplicationServices

private final class FinderMenuAnchor: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class FinderRightClickMenu {
    static let shared = FinderRightClickMenu()
    static let statusDidChange = Notification.Name("FinderX.finderRightClickStatusDidChange")

    var openPane: ((URL, [URL]) -> FilePaneViewController?)?
    private(set) var canReadFinderWindow = false
    var isRunning: Bool { tap != nil }

    private struct PendingClick {
        let target: FinderMenuTarget.Context
        let down: CGEvent
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var waitingForTrust: Timer?
    private var pending: PendingClick?
    private var activeMenu: NSMenu?
    private static let replayMarker: Int64 = 0x46494E4445525852
    private lazy var anchor: NSPanel = {
        let panel = FinderMenuAnchor(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }()

    private init() {}

    func refresh(requestAccessibility: Bool = false) {
        defer { NotificationCenter.default.post(name: Self.statusDidChange, object: nil) }
        guard AppSettings.shared.replacesFinderContextMenu else {
            stop()
            return
        }
        let trusted = requestAccessibility
            ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            : AXIsProcessTrusted()
        guard trusted else {
            if isRunning { stop() }
            if waitingForTrust == nil {
                waitingForTrust = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    DispatchQueue.main.async {
                        if AXIsProcessTrusted() { self?.refresh() }
                    }
                }
                waitingForTrust?.tolerance = 0.25
            }
            return
        }
        waitingForTrust?.invalidate()
        waitingForTrust = nil
        canReadFinderWindow = FinderMenuTarget.automationStatus(prompt: false) == noErr
        if tap == nil { startTap() }
    }

    func requestFinderAutomation() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let status = FinderMenuTarget.automationStatus(prompt: true)
            DispatchQueue.main.async {
                self?.refresh()
                if status == errAEEventNotPermitted,
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    func stop() {
        waitingForTrust?.invalidate()
        waitingForTrust = nil
        activeMenu?.cancelTracking()
        pending = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    private func startTap() {
        let mask = [CGEventType.rightMouseDown, .rightMouseUp, .leftMouseDown].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let menu = Unmanaged<FinderRightClickMenu>.fromOpaque(info).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    menu.shouldPass(type, event) ? Unmanaged.passUnretained(event) : nil
                }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return }

        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func shouldPass(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            pending = nil
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.replayMarker else { return true }
        if let menu = activeMenu, type == .leftMouseDown || type == .rightMouseDown {
            if FinderMenuTarget.process(at: event.location) == getpid() { return true }
            menu.cancelTracking()
        }
        switch type {
        case .rightMouseDown:
            pending = nil
            guard !event.flags.contains(.maskCommand), openPane != nil,
                  let target = FinderMenuTarget.read(at: event.location, canReadFinderWindow: canReadFinderWindow),
                  let copy = event.copy() else { return true }
            pending = PendingClick(target: target, down: copy)
            return false
        case .rightMouseUp:
            guard let click = pending else { return true }
            pending = nil
            guard let up = event.copy() else { return true }
            DispatchQueue.main.async { [weak self] in self?.present(click, up: up) }
            return false
        default:
            return true
        }
    }

    private func present(_ click: PendingClick, up: CGEvent) {
        guard isRunning, activeMenu == nil, let openPane,
              let directory = FinderMenuTarget.resolveDirectory(for: click.target) else {
            replay(click.down, up: up)
            return
        }
        let items = click.target.items.compactMap(FileItem.init(url:))
        guard items.count == click.target.items.count else {
            replay(click.down, up: up)
            return
        }
        let actions = FinderContextMenuActions(directory: directory, openPane: openPane)
        let menu = ContextMenuBuilder.buildMenu(for: items, handler: actions) {
            actions.reveal(click.target.items)
        }
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        anchor.setFrameOrigin(NSPoint(x: click.down.location.x, y: screenTop - click.down.location.y))
        anchor.makeKeyAndOrderFront(nil)
        activeMenu = menu
        defer {
            activeMenu = nil
            anchor.orderOut(nil)
        }
        menu.popUp(positioning: nil, at: .zero, in: anchor.contentView)
    }

    private func replay(_ down: CGEvent, up: CGEvent) {
        for event in [down, up] {
            event.setIntegerValueField(.eventSourceUserData, value: Self.replayMarker)
            event.post(tap: .cgSessionEventTap)
        }
    }
}

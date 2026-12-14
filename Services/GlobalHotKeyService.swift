import AppKit
import Carbon
import Foundation

/// Carbon-based global hotkey service with physical key-hold latch and wake re-registration.
/// Ported from Orbit's battle-tested HotKeyManager for Finder X.
@MainActor
final class GlobalHotKeyService {
    static let shared = GlobalHotKeyService()

    nonisolated private static let signature: OSType = 0x4658_484B // 'FXHK'

    private struct Registration {
        let id: UInt32
        let ref: EventHotKeyRef
        let shortcut: ClipboardShortcut
        let handler: @MainActor () -> Void
    }

    private var eventHandlerRef: EventHandlerRef?
    private var registrations: [String: Registration] = [:]
    private var keyByID: [UInt32: String] = [:]
    private var nextID: UInt32 = 1

    private var lastTriggerAt: [String: TimeInterval] = [:]
    private var wakeObservers: [NSObjectProtocol] = []
    private var pendingWakeReregisterWorkItem: DispatchWorkItem?
    private var lastWakeReregisterUptime: TimeInterval = 0
    private static let wakeReregisterDebounceSeconds: TimeInterval = 1.5
    private static let wakeReregisterCooldownSeconds: TimeInterval = 5.0

    private init() {
        installEventHandler()
        observeSystemWake()
    }

    @discardableResult
    func register(key: String, shortcut: ClipboardShortcut, handler: @escaping @MainActor () -> Void) -> Bool {
        unregister(key: key)
        guard shortcut.carbonModifiers != 0 || shortcut.keyCode != 0 else { return false }

        repeat { nextID &+= 1 } while nextID == 0
        let id = nextID
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?

        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode),
            shortcut.carbonModifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            DebugLog.warn("HotKey", "RegisterEventHotKey failed key=\(key) status=\(status)")
            return false
        }

        DebugLog.info("HotKey", "Registered key=\(key) id=\(id)")
        registrations[key] = Registration(id: id, ref: ref, shortcut: shortcut, handler: handler)
        keyByID[id] = key
        return true
    }

    func unregister(key: String) {
        guard let existing = registrations.removeValue(forKey: key) else { return }
        keyByID.removeValue(forKey: existing.id)
        lastTriggerAt.removeValue(forKey: key)
        UnregisterEventHotKey(existing.ref)
    }

    func unregisterAll() {
        for key in Array(registrations.keys) {
            unregister(key: key)
        }
    }

    func shutdown() {
        pendingWakeReregisterWorkItem?.cancel()
        pendingWakeReregisterWorkItem = nil
        unregisterAll()
        for token in wakeObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        wakeObservers.removeAll()
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
            eventHandlerRef = nil
        }
    }

    private func installEventHandler() {
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    UInt32(kEventParamDirectObject),
                    UInt32(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == GlobalHotKeyService.signature, let userData else {
                    return noErr
                }
                let service = Unmanaged<GlobalHotKeyService>.fromOpaque(userData).takeUnretainedValue()
                let kind = GetEventKind(event)
                GlobalHotKeyService.deliver(service, id: hotKeyID.id, kind: kind)
                return noErr
            },
            2,
            &specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
    }

    nonisolated private static func deliver(_ service: GlobalHotKeyService, id: UInt32, kind: UInt32) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                service.handleEvent(id: id, kind: kind)
            }
        } else {
            Task { @MainActor in
                service.handleEvent(id: id, kind: kind)
            }
        }
    }

    private func handleEvent(id: UInt32, kind: UInt32) {
        guard let key = keyByID[id], let reg = registrations[key] else { return }
        if kind == UInt32(kEventHotKeyReleased) {
            lastTriggerAt.removeValue(forKey: key)
            return
        }
        guard kind == UInt32(kEventHotKeyPressed) else { return }

        let now = ProcessInfo.processInfo.systemUptime
        if let prev = lastTriggerAt[key], now - prev < 0.25 {
            return
        }
        lastTriggerAt[key] = now
        reg.handler()
    }

    private func observeSystemWake() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleWakeReregistration()
                }
            }
            wakeObservers.append(token)
        }
    }

    private func scheduleWakeReregistration() {
        guard !registrations.isEmpty else { return }
        pendingWakeReregisterWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.reregisterAllIfNeeded()
            }
        }
        pendingWakeReregisterWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeReregisterDebounceSeconds, execute: workItem)
    }

    private func reregisterAllIfNeeded() {
        pendingWakeReregisterWorkItem = nil
        guard !registrations.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if lastWakeReregisterUptime > 0, now - lastWakeReregisterUptime < Self.wakeReregisterCooldownSeconds {
            return
        }
        lastWakeReregisterUptime = now
        reregisterAll()
    }

    private func reregisterAll() {
        DebugLog.info("HotKey", "Re-registering \(registrations.count) hotkeys after wake/session change")
        let snapshot = registrations.map { ($0.key, $0.value.shortcut, $0.value.handler) }
        unregisterAll()
        for (key, shortcut, handler) in snapshot {
            _ = register(key: key, shortcut: shortcut, handler: handler)
        }
    }
}

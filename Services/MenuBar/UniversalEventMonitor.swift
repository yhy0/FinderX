//
//  UniversalEventMonitor.swift
//  Orbit
//
//  Monitors events both locally (within the app) and globally (system-wide).
//  Used by the MenuBar module for hover/click/scroll triggers that need to
//  detect mouse activity anywhere on screen, not just inside Orbit's windows.
//

import AppKit

/// A type that monitors for local and global events.
@MainActor
final class UniversalEventMonitor {
    private let mask: NSEvent.EventTypeMask
    private let handler: (_ event: NSEvent) -> NSEvent?
    private var localMonitor: Any?
    private var globalMonitor: Any?

    init(mask: NSEvent.EventTypeMask, handler: @escaping (_ event: NSEvent) -> NSEvent?) {
        self.mask = mask
        self.handler = handler
    }

    func start() {
        guard localMonitor == nil else { return }
        // 回调已经在主线程。调用方不要再包 `Task { @MainActor }`，
        // 否则 mouseMoved 每秒上百个 Task，悬停/点击会偶尔丢。
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler)
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [handler] event in
            _ = handler(event)
        }
    }

    func stop() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
    }
}

import AppKit
import Foundation

/// One cheap change-count clock for independent clipboard consumers. It never reads
/// payloads; history and shelf retain separate enablement, privacy and self-write rules.
@MainActor
final class PasteboardChangeWatcher {
    static let shared = PasteboardChangeWatcher(readChangeCount: { NSPasteboard.general.changeCount })

    enum Consumer: Hashable { case history, shelf }
    private let readChangeCount: () -> Int
    private let schedulesTimer: Bool
    private var subscriptions: [Consumer: (Int) -> Void] = [:]
    private var timer: Timer?

    /// Injectable count source and optional manual clock support deterministic tests
    /// without reading or writing the user's clipboard.
    init(readChangeCount: @escaping () -> Int, schedulesTimer: Bool = true) {
        self.readChangeCount = readChangeCount
        self.schedulesTimer = schedulesTimer
    }

    func subscribe(_ consumer: Consumer, onTick: @escaping (Int) -> Void) -> Int {
        let baseline = readChangeCount()
        subscriptions[consumer] = onTick
        if schedulesTimer, timer == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = 0.12
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        return baseline
    }

    func unsubscribe(_ consumer: Consumer) {
        subscriptions.removeValue(forKey: consumer)
        if subscriptions.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    func tick() {
        guard !subscriptions.isEmpty else { return }
        let count = readChangeCount()
        // Callbacks may unsubscribe/restart as part of their failure recovery.
        for consumer in [Consumer.history, .shelf] {
            subscriptions[consumer]?(count)
        }
    }
}

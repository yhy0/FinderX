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

/// A pasteboard provider can take seconds to produce promised data. Only
/// immutable values leave the read queue. The board itself is resolved by
/// name on that queue and is never captured in a cross-thread closure.
struct PasteboardSnapshot: Sendable {
    let typeRawValues: [String]
    let fileURLs: [URL]
    let pngData: Data?
    let tiffData: Data?
    let plainString: String?
    let rtfData: Data?

    @MainActor private static var queue = DispatchQueue(label: "com.local.FinderX.pasteboard.payload", qos: .userInitiated)

    @MainActor static func resetAfterStall() {
        queue = DispatchQueue(label: "com.local.FinderX.pasteboard.payload", qos: .userInitiated)
    }

    @MainActor static func request(name: NSPasteboard.Name, changeCount: Int, excluding ignored: Set<String>,
                                   includeText: Bool, includeImages: Bool, cancellation: FileOperationCancellation,
                                   completion: @escaping @Sendable (Self?) -> Void) {
        let rawName = name.rawValue
        queue.async {
            guard !cancellation.isCancelled else { return }
            let snapshot = autoreleasepool {
                read(name: rawName, changeCount: changeCount, excluding: ignored,
                     includeText: includeText, includeImages: includeImages, cancellation: cancellation)
            }
            if !cancellation.isCancelled { completion(snapshot) }
        }
    }

    private static func read(name: String, changeCount: Int, excluding ignored: Set<String>,
                             includeText: Bool, includeImages: Bool, cancellation: FileOperationCancellation) -> Self? {
        let board = NSPasteboard(name: NSPasteboard.Name(name))
        // Verify ownership around lazy reads so a later copy cannot be
        // attributed to an earlier app or inherit an earlier privacy decision.
        func current() -> Bool { !cancellation.isCancelled && board.changeCount == changeCount }
        guard current(), let types = board.types, !types.isEmpty else { return nil }
        let rawTypes = types.map(\.rawValue)
        guard ignored.isDisjoint(with: rawTypes), current() else { return nil }
        let files: [URL]
        if types.contains(.fileURL), let urls = board.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            files = urls.map(\.standardizedFileURL)
        } else { files = [] }

        var png: Data?, tiff: Data?, text: String?, rtf: Data?
        if includeImages, files.count <= 1, types.contains(.png) || types.contains(.tiff) {
            guard current() else { return nil }
            if types.contains(.png) { png = board.data(forType: .png) }
            if png?.isEmpty != false, types.contains(.tiff), current() { tiff = board.data(forType: .tiff) }
        }
        if includeText, files.isEmpty, png?.isEmpty != false, current() {
            text = board.string(forType: .string)
            if text != nil, types.contains(.rtf), current() { rtf = board.data(forType: .rtf) }
        }
        guard current() else { return nil }
        return Self(typeRawValues: rawTypes, fileURLs: files, pngData: png, tiffData: tiff, plainString: text, rtfData: rtf)
    }
}

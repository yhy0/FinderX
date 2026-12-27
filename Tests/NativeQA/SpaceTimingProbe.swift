// Read-only diagnostic. Run only while the user explicitly performs their own
// desktop switches. Never activates applications, synthesizes input, enumerates
// windows, prints Space/display IDs, or reads screen contents.
import AppKit
import Darwin
import Foundation

private func refuse(_ message: String) -> Never {
    fputs("REFUSED: \(message)\n", stderr)
    exit(64)
}
guard ProcessInfo.processInfo.environment["FINDERX_SPACE_TIMING_READ_ONLY"] == "1" else {
    refuse("set FINDERX_SPACE_TIMING_READ_ONLY=1 for a passive timing probe")
}
let seconds = CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 30
guard seconds.isFinite, seconds >= 1, seconds <= 120 else { refuse("duration must be 1...120 seconds") }

typealias Connection = @convention(c) () -> UInt32
typealias Managed = @convention(c) (UInt32) -> Unmanaged<CFArray>?
guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
      let connectionSymbol = dlsym(library, "SLSMainConnectionID") ?? dlsym(library, "CGSMainConnectionID"),
      let managedSymbol = dlsym(library, "SLSCopyManagedDisplaySpaces") ?? dlsym(library, "CGSCopyManagedDisplaySpaces") else {
    refuse("native managed-Space metadata unavailable")
}
let connection = unsafeBitCast(connectionSymbol, to: Connection.self)
let managed = unsafeBitCast(managedSymbol, to: Managed.self)

@MainActor final class SpaceTimingProbe {
    private let clock = ISO8601DateFormatter()
    private let start = ProcessInfo.processInfo.systemUptime
    private let queryQueue = DispatchQueue(label: "FinderX.QA.SpaceTiming", qos: .utility)
    private var pending = false
    private var previous: [String: UInt64]?
    private var times: [Double] = []
    private var eventSequence = 0
    private var topologySequence = 0

    init() {
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        clock.timeZone = TimeZone.current
    }

    private func emit(_ event: String, at: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // Keep absolute time for correlation with production spaceProbe /
        // spaceCommit logs. The local monotonic clock orders events precisely.
        let ms = (at - start) * 1000
        let eventDate = Date().addingTimeInterval(at - ProcessInfo.processInfo.systemUptime)
        print("\(clock.string(from: eventDate)) +\(String(format: "%.1f", ms))ms \(event)")
        fflush(stdout)
    }

    func notification() {
        eventSequence += 1
        emit("workspace_notification sequence=\(eventSequence)")
    }

    func sample() {
        guard !pending else { return }
        pending = true
        queryQueue.async { [weak self] in
            let t0 = ProcessInfo.processInfo.systemUptime
            var identity: [String: UInt64]?
            if let rows = managed(connection())?.takeRetainedValue() as? [[String: Any]], !rows.isEmpty {
                let pairs = rows.compactMap { row -> (String, UInt64)? in
                    guard let key = row["Display Identifier"] as? String,
                          let value = (row["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber,
                          value.uint64Value != 0 else { return nil }
                    return (key, value.uint64Value)
                }
                if pairs.count == rows.count && Set(pairs.map(\.0)).count == pairs.count {
                    identity = Dictionary(uniqueKeysWithValues: pairs)
                }
            }
            let observedAt = ProcessInfo.processInfo.systemUptime
            let resolvedIdentity = identity
            DispatchQueue.main.async { self?.received(resolvedIdentity, start: t0, observedAt: observedAt) }
        }
    }

    private func received(_ identity: [String: UInt64]?, start: TimeInterval, observedAt: TimeInterval) {
        pending = false
        times.append((observedAt - start) * 1000)
        guard let identity else { return }
        defer { previous = identity }
        guard let previous, identity != previous else { return }
        topologySequence += 1
        emit("native_identity_changed sequence=\(topologySequence)", at: observedAt)
    }

    func summary() {
        let values = times.sorted()
        guard !values.isEmpty else { return }
        let p95 = values[min(values.count-1, Int(ceil(Double(values.count) * 0.95))-1)]
        print(String(format: "SPACE_TIMING_READ_ONLY samples=%d p50=%.2fms p95=%.2fms max=%.2fms native_changes=%d workspace_notifications=%d",
                     values.count, values[values.count/2], p95, values.last!, topologySequence, eventSequence))
    }
}

MainActor.assumeIsolated {
    let probe = SpaceTimingProbe()
    let center = NSWorkspace.shared.notificationCenter
    let observer = center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { probe.notification() }
    }
    let timer = Timer(timeInterval: 0.16, repeats: true) { _ in MainActor.assumeIsolated { probe.sample() } }
    timer.tolerance = 0.03
    RunLoop.main.add(timer, forMode: .common)
    probe.sample()
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    timer.invalidate()
    center.removeObserver(observer)
    probe.summary()
}

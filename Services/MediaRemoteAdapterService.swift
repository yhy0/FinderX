import AppKit
import Foundation

/// Universal macOS Now Playing bridge inspired by Boring Notch's MediaRemoteAdapter.
/// Supports:
/// 1. Bundled `MediaRemoteAdapter.framework` + `mediaremote-adapter.pl` via `/usr/bin/perl` (real-time NDJSON stream)
/// 2. Built-in zero-dependency `osascript -l JavaScript` (`MRNowPlayingRequest` / `MediaRemote.framework`),
///    which runs under Apple-signed `/usr/bin/osascript` and works on macOS 15.4+ without external binaries.
struct MediaRemoteSnapshot: Equatable, Sendable {
    let title: String
    let artist: String
    let playing: Bool
    let duration: Double?
    let position: Double?
    let bundleIdentifier: String?
    let appName: String?
    let artworkData: Data?
    let updatedAt: TimeInterval

    static func parseJSON(_ data: Data, now: TimeInterval = ProcessInfo.processInfo.systemUptime, wallNow: Date = Date()) -> MediaRemoteSnapshot? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Support both direct payload (osascript / get) and MediaRemoteAdapter stream envelope `{ type: "data", payload: {...} }`.
        let payload: [String: Any]
        if let inner = raw["payload"] as? [String: Any] {
            payload = inner
        } else {
            payload = raw
        }
        return parsePayload(payload, now: now, wallNow: wallNow)
    }

    static func parsePayload(_ payload: [String: Any], now: TimeInterval = ProcessInfo.processInfo.systemUptime, wallNow: Date = Date()) -> MediaRemoteSnapshot? {
        guard let titleRaw = payload["title"] as? String else { return nil }
        let title = titleRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = (payload["artist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let playing: Bool
        // QQ Music 11.12 leaves kMRMediaRemoteNowPlayingInfoPlaybackRate at 1
        // after pausing (elapsed time also resets to 0), so the rate alone
        // reports a paused player as playing. MRNowPlayingRequest.localIsPlaying
        // is the system Now Playing application's real transport state; prefer
        // it whenever the bridge supplies it.
        if let live = payload["applicationIsPlaying"] as? Bool {
            playing = live
        } else if let flag = payload["playing"] as? Bool {
            playing = flag
        } else if let rate = (payload["playbackRate"] as? NSNumber)?.doubleValue {
            playing = rate > 0.01
        } else {
            playing = false
        }

        let rawDuration = (payload["duration"] as? NSNumber)?.doubleValue
        let duration = rawDuration.flatMap { $0.isFinite && $0 > 0 && $0 <= 86_400 ? $0 : nil }
        var position = (payload["elapsedTimeNow"] as? NSNumber)?.doubleValue
        if position == nil, let rawElapsed = (payload["elapsedTime"] as? NSNumber)?.doubleValue, rawElapsed.isFinite, rawElapsed >= 0 {
            if playing, let eventDate = Self.parseTimestamp(payload["timestamp"]) {
                let delta = wallNow.timeIntervalSince(eventDate)
                if delta >= 0 {
                    let adjusted = rawElapsed + delta
                    if let duration {
                        position = min(duration, adjusted)
                    } else {
                        position = adjusted
                    }
                } else {
                    position = rawElapsed
                }
            } else {
                position = rawElapsed
            }
        }
        if let p = position, (!p.isFinite || p < 0 || (duration.map { p > $0 + 2 } ?? false)) {
            position = nil
        }

        let bundleID = (payload["bundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBundleID = (bundleID?.isEmpty == false) ? bundleID : nil

        var appName = (payload["appName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if appName == nil || appName?.isEmpty == true, let bid = resolvedBundleID {
            appName = Self.resolveAppName(bundleID: bid)
        }

        var artworkData: Data?
        if let b64 = payload["artworkData"] as? String, !b64.isEmpty, b64.count <= 3_000_000 {
            artworkData = Data(base64Encoded: b64)
        }

        return MediaRemoteSnapshot(
            title: String(title.prefix(180)),
            artist: String(artist.prefix(120)),
            playing: playing,
            duration: duration,
            position: position,
            bundleIdentifier: resolvedBundleID,
            appName: appName.flatMap { $0.isEmpty ? nil : String($0.prefix(64)) },
            artworkData: artworkData,
            updatedAt: now
        )
    }

    private static func parseTimestamp(_ raw: Any?) -> Date? {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFrac.date(from: trimmed) { return date }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            if let date = iso.date(from: trimmed) { return date }
            return nil
        }
        if let num = (raw as? NSNumber)?.doubleValue, num.isFinite {
            // Heuristic: Unix epoch seconds (> 1e9) vs CFAbsoluteTime seconds.
            if num > 1_000_000_000 {
                return Date(timeIntervalSince1970: num)
            } else if num > 100_000_000 {
                return Date(timeIntervalSinceReferenceDate: num)
            }
        }
        return nil
    }

    private static func resolveAppName(bundleID: String) -> String? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let name = running.localizedName, !name.isEmpty {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return nil
    }
}

enum MediaRemotePollingPolicy {
    static let activeInterval: TimeInterval = 1.5
    static let nativeProviderInterval: TimeInterval = 4.0
    static let pausedInterval: TimeInterval = 12.0
    static let idleBackoffSchedule: [TimeInterval] = [4.0, 10.0, 20.0, 30.0]

    static func interval(for snapshot: MediaRemoteSnapshot?, consecutiveEmptyProbes: Int, hasAudioWake: Bool = true) -> TimeInterval {
        let adaptive: TimeInterval
        if let snapshot {
            let native = snapshot.bundleIdentifier.map { id in
                SpatialMediaSource.knownApps.contains { $0.bundleID.caseInsensitiveCompare(id) == .orderedSame }
            } ?? false
            // A native provider already has notifications or a cheap AX
            // read. Do not spin up a duplicate osascript at the faster rate.
            adaptive = snapshot.playing ? (native ? nativeProviderInterval : activeInterval) : pausedInterval
        }
        else { adaptive = idleBackoffSchedule[max(0, min(consecutiveEmptyProbes, idleBackoffSchedule.count - 1))] }
        // Without a working event source, keep compatibility polling responsive.
        return hasAudioWake ? adaptive : min(adaptive, 10)
    }
}

/// Accepted skip is not proof of a song change. Keep a bounded follow-up
/// window when a fallback process samples before the player publishes.
struct MediaRemoteSkipConfirmation {
    private var previous: MediaRemoteSnapshot?
    private var deadline: TimeInterval?
    private var retries = 0

    mutating func accepted(previous: MediaRemoteSnapshot?, at now: TimeInterval) {
        self.previous = previous
        deadline = now + 1.0
        retries = 3
    }
    mutating func shouldRetry(snapshot: MediaRemoteSnapshot?, at now: TimeInterval) -> Bool {
        guard let deadline, now < deadline, retries > 0 else {
            self = .init(); return false
        }
        if let snapshot, let previous {
            // A different live player is not a confirmation of the original
            // command. Let it publish normally and stop this confirmation.
            if snapshot.bundleIdentifier?.lowercased() != previous.bundleIdentifier?.lowercased() ||
                snapshot.title != previous.title || snapshot.artist != previous.artist {
                self = .init(); return false
            }
        } else if snapshot != nil {
            self = .init(); return false
        }
        retries -= 1
        return true
    }
}

private final class LockedPipeBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var isClosed = false
    private let maxBytes: Int

    init(maxBytes: Int = 4 * 1024 * 1024) {
        self.maxBytes = maxBytes
    }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, data.count < maxBytes else { return }
        let remaining = maxBytes - data.count
        data.append(chunk.prefix(remaining))
    }

    func finishAndTake() -> Data {
        lock.lock()
        defer { lock.unlock() }
        isClosed = true
        return data
    }
}

/// Worker-side lease prevents a queued command surviving a disabled/restarted session.
private final class MediaRemoteCommandGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64?
    func activate(_ value: UInt64) { lock.withLock { generation = value } }
    func invalidate() { lock.withLock { generation = nil } }
    func permits(_ value: UInt64) -> Bool { lock.withLock { generation == value } }
}

@MainActor
final class MediaRemoteAdapterService {
    static let shared = MediaRemoteAdapterService()

    var onSnapshot: ((MediaRemoteSnapshot?) -> Void)?

    private let workerQueue = DispatchQueue(label: "com.local.FinderX.mediaRemoteAdapter", qos: .utility)
    private var isRunning = false
    private var streamProcess: Process?
    private var streamReadBuffer = Data()
    private var lastStreamPayload: [String: Any] = [:]
    private var probeInFlight = false
    private var lastProbeAt: TimeInterval = -.infinity
    private var consecutiveEmptyProbes = 0
    private var generation: UInt64 = 0
    private var lastPublished: MediaRemoteSnapshot?
    private let audioWake = MediaRemoteAudioWakeMonitor()
    private var audioWakeStarted = false
    private var audioWakeAvailable = false
    private var wakeWork: DispatchWorkItem?
    private var probeAgain = false
    private var forceNextPublication = false
    private var skipConfirmation = MediaRemoteSkipConfirmation()
    private var confirmationWork: DispatchWorkItem?
    private var lastChangeDiagnosticAt: TimeInterval = -.infinity
    private let commandGate = MediaRemoteCommandGate()

    private struct BundledAdapter {
        let scriptURL: URL
        let frameworkURL: URL
    }

    private var bundledAdapter: BundledAdapter? {
        // Strictly allow only app-bundle-embedded adapter resources; never execute external scripts from user-writable directories.
        guard let res = Bundle.main.resourceURL?.standardizedFileURL.resolvingSymlinksInPath() else { return nil }
        let fm = FileManager.default
        let roots = [
            res.appendingPathComponent("MediaRemoteAdapter", isDirectory: true),
            res
        ]
        for root in roots {
            let script = root.appendingPathComponent("mediaremote-adapter.pl").resolvingSymlinksInPath()
            let framework = root.appendingPathComponent("MediaRemoteAdapter.framework").resolvingSymlinksInPath()
            guard script.path.hasPrefix(res.path + "/"),
                  framework.path.hasPrefix(res.path + "/"),
                  fm.fileExists(atPath: script.path),
                  fm.fileExists(atPath: framework.path) else { continue }
            return BundledAdapter(scriptURL: script, frameworkURL: framework)
        }
        return nil
    }

    private init() {}

    func start() {
        guard !isRunning else { return }
        isRunning = true
        consecutiveEmptyProbes = 0
        generation &+= 1
        commandGate.activate(generation)
        if let adapter = bundledAdapter {
            startPerlStream(adapter: adapter)
        } else {
            startFallback()
        }
    }

    private func startFallback() {
        guard isRunning, streamProcess == nil else { return }
        if !audioWakeStarted {
            audioWakeStarted = true
            let epoch = generation
            audioWake.start(onWake: { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isRunning, self.generation == epoch else { return }
                    self.requestAudioWake()
                }
            }, availability: { [weak self] available in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isRunning, self.generation == epoch else { return }
                    self.audioWakeAvailable = available
                }
            })
        }
        probeNow(force: true)
    }

    private func requestAudioWake() {
        guard isRunning, streamProcess == nil else { return }
        if probeInFlight { probeAgain = true; return }
        guard wakeWork == nil else { return }
        let delay = max(0, 1.2 - (ProcessInfo.processInfo.systemUptime - lastProbeAt))
        let epoch = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.generation == epoch else { return }
            self.wakeWork = nil
            self.probeNow(force: true)
        }
        wakeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        generation &+= 1
        commandGate.invalidate()
        audioWake.stop(); audioWakeStarted = false; audioWakeAvailable = false
        wakeWork?.cancel(); wakeWork = nil
        confirmationWork?.cancel(); confirmationWork = nil
        skipConfirmation = .init()
        lastChangeDiagnosticAt = -.infinity
        probeAgain = false
        forceNextPublication = false
        terminateStreamProcess()
        probeInFlight = false
        lastProbeAt = -.infinity
        consecutiveEmptyProbes = 0
        lastPublished = nil
    }

    /// Invoked on existing Dock/media reconciliation ticks when the bundled perl stream is unavailable.
    /// Uses adaptive backoff when idle/paused to avoid unnecessary osascript process spawns.
    func probeIfNeeded(interval: TimeInterval? = nil) {
        guard isRunning, streamProcess == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let adaptive = MediaRemotePollingPolicy.interval(for: lastPublished, consecutiveEmptyProbes: consecutiveEmptyProbes, hasAudioWake: audioWakeAvailable)
        let effectiveInterval = interval.map { max($0, adaptive) } ?? adaptive
        guard now - lastProbeAt >= effectiveInterval else { return }
        probeNow(force: false)
    }

    func probeNow(force: Bool = false) {
        guard isRunning, streamProcess == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if force {
            consecutiveEmptyProbes = 0
        } else if now - lastProbeAt < 1.2 {
            return
        }
        guard !probeInFlight else {
            if force { probeAgain = true }
            return
        }
        probeInFlight = true
        lastProbeAt = now
        let currentGen = generation
        workerQueue.async { [weak self] in
            let queryStarted = ProcessInfo.processInfo.systemUptime
            let snapshot = Self.queryViaOSAScript()
            let queryFinished = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning, self.generation == currentGen else { return }
                self.probeInFlight = false
                if snapshot == nil {
                    self.consecutiveEmptyProbes = min(self.consecutiveEmptyProbes + 1, 16)
                } else {
                    self.consecutiveEmptyProbes = 0
                }
                // Prior to a new verified track, the old snapshot is still
                // valid. A transient nil during skip must not flash an empty
                // widget or reset its currently displayed metadata.
                let retry = self.skipConfirmation.shouldRetry(snapshot: snapshot, at: ProcessInfo.processInfo.systemUptime)
                if snapshot != nil || !retry {
                    let last = self.lastPublished
                    let changed = last?.title != snapshot?.title || last?.artist != snapshot?.artist ||
                        last?.bundleIdentifier != snapshot?.bundleIdentifier || last?.playing != snapshot?.playing
                    self.publishIfChanged(snapshot)
                    let delivered = ProcessInfo.processInfo.systemUptime
                    if changed, DebugLog.isEnabled, delivered - self.lastChangeDiagnosticAt >= 0.5 {
                        self.lastChangeDiagnosticAt = delivered
                        // Metadata comparison stays in memory; never log its content.
                        DebugLog.info("Media", "playbackChange source=remote trigger=fallback queueMs=\(Int(max(0,queryStarted-now)*1000)) readMs=\(Int(max(0,queryFinished-queryStarted)*1000)) deliverMs=\(Int(max(0,delivered-queryFinished)*1000)) totalMs=\(Int(max(0,delivered-now)*1000))")
                    }
                }
                if retry {
                    self.probeAgain = false
                    self.scheduleSkipConfirmationProbe()
                } else if self.probeAgain {
                    self.probeAgain = false
                    self.requestAudioWake()
                }
            }
        }
    }

    private func scheduleSkipConfirmationProbe() {
        guard isRunning, streamProcess == nil else { return }
        confirmationWork?.cancel()
        let epoch = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.generation == epoch else { return }
            self.confirmationWork = nil
            self.probeNow(force: true)
        }
        confirmationWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    func sendCommand(_ command: SpatialMediaCommand, expectedBundleID: String?, completion: @escaping @MainActor (Bool) -> Void) {
        // Unknown identity is read-only metadata. Never send a global command
        // on behalf of a capsule which cannot identify the displayed player.
        guard isRunning, let target = expectedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !target.isEmpty else { completion(false); return }
        let epoch = generation, gate = commandGate
        workerQueue.async { [weak self] in
            guard gate.permits(epoch) else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            // Even if the bundled stream exists, use a single live-target
            // check+dispatch operation (not separate perl get and send processes).
            let result = Self.sendCommandViaOSAScript(command, expectedBundleID: target)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning, self.generation == epoch else { completion(false); return }
                self.forceNextPublication = true
                completion(result == .ok)
                guard self.isRunning, self.generation == epoch else { return }
                // Do not wait on the 1.2s audio-wake throttle after explicit
                // transport. Verify once immediately, then retry boundedly
                // if a successful skip has not appeared in the metadata.
                if result == .ok, command == .next || command == .previous {
                    self.skipConfirmation.accepted(previous: self.lastPublished, at: ProcessInfo.processInfo.systemUptime)
                }
                self.wakeWork?.cancel(); self.wakeWork = nil
                self.confirmationWork?.cancel(); self.confirmationWork = nil
                self.probeNow(force: true)
            }
        }
    }

    // MARK: - Bundled MediaRemoteAdapter Perl Stream

    private func startPerlStream(adapter: BundledAdapter) {
        terminateStreamProcess()
        let currentGen = generation
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [adapter.scriptURL.path, adapter.frameworkURL.path, "stream"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning, self.generation == currentGen else { return }
                self.consumeStreamChunk(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning, self.generation == currentGen else { return }
                self.streamProcess = nil
                // Fall back to lightweight JXA bridge if the perl stream exits unexpectedly.
                self.startFallback()
            }
        }

        do {
            try proc.run()
            try? pipe.fileHandleForWriting.close()
            streamProcess = proc
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
            streamProcess = nil
            startFallback()
        }
    }

    private func terminateStreamProcess() {
        if let proc = streamProcess {
            if let pipe = proc.standardOutput as? Pipe {
                pipe.fileHandleForReading.readabilityHandler = nil
            }
            if proc.isRunning {
                proc.terminate()
            }
            streamProcess = nil
        }
        streamReadBuffer.removeAll(keepingCapacity: false)
        lastStreamPayload.removeAll(keepingCapacity: false)
    }

    private func consumeStreamChunk(_ chunk: Data) {
        streamReadBuffer.append(chunk)
        let newline: UInt8 = 0x0A
        while let idx = streamReadBuffer.firstIndex(of: newline) {
            let line = streamReadBuffer.prefix(upTo: idx)
            streamReadBuffer.removeSubrange(...idx)
            guard !line.isEmpty else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            let isDiff = (obj["diff"] as? Bool) ?? false
            let incoming = (obj["payload"] as? [String: Any]) ?? obj
            if !isDiff && incoming.isEmpty {
                lastStreamPayload.removeAll(keepingCapacity: false)
                publishIfChanged(nil)
                continue
            }
            if isDiff {
                for (key, value) in incoming {
                    if value is NSNull {
                        lastStreamPayload.removeValue(forKey: key)
                    } else {
                        lastStreamPayload[key] = value
                    }
                }
            } else {
                lastStreamPayload = incoming
            }
            if lastStreamPayload.isEmpty {
                publishIfChanged(nil)
            } else if let snapshot = MediaRemoteSnapshot.parsePayload(lastStreamPayload) {
                publishIfChanged(snapshot)
            }
        }
        if streamReadBuffer.count > 4 * 1024 * 1024 {
            streamReadBuffer.removeAll(keepingCapacity: false)
        }
    }

    private func publishIfChanged(_ snapshot: MediaRemoteSnapshot?) {
        let force = forceNextPublication
        forceNextPublication = false
        if !force, let last = lastPublished, let next = snapshot,
           last.title == next.title,
           last.artist == next.artist,
           last.playing == next.playing,
           last.bundleIdentifier == next.bundleIdentifier,
           last.duration == next.duration,
           (last.position == nil && next.position == nil) ||
           (last.position != nil && next.position != nil && abs((last.position ?? 0) - (next.position ?? 0)) < 1.5),
           last.artworkData == next.artworkData {
            return
        }
        if !force, lastPublished == nil && snapshot == nil { return }
        lastPublished = snapshot
        onSnapshot?(snapshot)
    }

    // MARK: - Zero-Dependency Apple-Signed osascript Bridge (macOS 15.4+ Compatible)

    enum CommandDispatchResult: Equatable, Sendable {
        case ok
        case mismatch
        case failed
    }

    nonisolated private static func queryViaOSAScript() -> MediaRemoteSnapshot? {
        let script = #"""
        ObjC.import("Foundation");
        const bundle = $.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/MediaRemote.framework");
        if (!bundle || !bundle.load) { "{}"; }
        else {
            const reqCls = $.NSClassFromString("MRNowPlayingRequest");
            if (!reqCls) { "{}"; }
            else {
                const item = reqCls.localNowPlayingItem;
                if (!item || item.isNil()) { "{}"; }
                else {
                    const info = item.nowPlayingInfo;
                    const dict = info && !info.isNil() ? info : null;
                    const str = (k) => {
                        if (!dict) return "";
                        const v = dict.objectForKey(k);
                        return v && !v.isNil() ? ObjC.unwrap(v.description) : "";
                    };
                    const num = (k) => {
                        if (!dict) return null;
                        const v = dict.objectForKey(k);
                        return v && !v.isNil() ? Number(ObjC.unwrap(v)) : null;
                    };
                    let title = str("kMRMediaRemoteNowPlayingInfoTitle");
                    let artist = str("kMRMediaRemoteNowPlayingInfoArtist");
                    let duration = num("kMRMediaRemoteNowPlayingInfoDuration");
                    let elapsed = num("kMRMediaRemoteNowPlayingInfoElapsedTime");
                    let rate = num("kMRMediaRemoteNowPlayingInfoPlaybackRate");
                    let playing = (rate !== null) ? (rate > 0.01) : false;
                    let applicationIsPlaying = (() => {
                        try {
                            const live = reqCls.localIsPlaying;
                            if (live === true || live === false) return live;
                            if (typeof live === "number") return live !== 0;
                        } catch (e) {}
                        return null;
                    })();
                    let bundleIdentifier = "";
                    let appName = "";
                    try {
                        const path = reqCls.localNowPlayingPlayerPath;
                        if (path && !path.isNil()) {
                            const client = path.client;
                            if (client && !client.isNil()) {
                                const bid = client.bundleIdentifier;
                                if (bid && !bid.isNil()) bundleIdentifier = ObjC.unwrap(bid);
                                const dname = client.displayName;
                                if (dname && !dname.isNil()) appName = ObjC.unwrap(dname);
                            }
                        }
                    } catch (e) {}
                    let artworkData = "";
                    try {
                        if (dict) {
                            const art = dict.objectForKey("kMRMediaRemoteNowPlayingInfoArtworkData");
                            if (art && !art.isNil() && art.length > 0 && art.length <= 1500000) {
                                artworkData = ObjC.unwrap(art.base64EncodedStringWithOptions(0));
                            }
                        }
                    } catch (e) {}
                    JSON.stringify({
                        title: title,
                        artist: artist,
                        duration: duration,
                        elapsedTime: elapsed,
                        playbackRate: rate,
                        playing: playing,
                        applicationIsPlaying: applicationIsPlaying,
                        bundleIdentifier: bundleIdentifier,
                        appName: appName,
                        artworkData: artworkData
                    });
                }
            }
        }
        """#
        guard let output = runProcess(executable: "/usr/bin/osascript", arguments: ["-l", "JavaScript", "-e", script], timeout: 2.5) else {
            return nil
        }
        return MediaRemoteSnapshot.parseJSON(output)
    }

    /// Builds a JXA command script that verifies the live system Now Playing client's
    /// bundle identifier right before dispatching the MediaRemote command.
    nonisolated static func buildCommandJXA(_ command: SpatialMediaCommand, expectedBundleID: String?) -> String? {
        let actionSnippet: String
        switch command {
        case .toggle:
            actionSnippet = """
            ObjC.bindFunction("MRMediaRemoteSendCommand", ["bool", ["unsigned int", "id"]]);
            $.MRMediaRemoteSendCommand(2, null) ? "ok" : "fail";
            """
        case .next:
            actionSnippet = """
            ObjC.bindFunction("MRMediaRemoteSendCommand", ["bool", ["unsigned int", "id"]]);
            $.MRMediaRemoteSendCommand(4, null) ? "ok" : "fail";
            """
        case .previous:
            actionSnippet = """
            ObjC.bindFunction("MRMediaRemoteSendCommand", ["bool", ["unsigned int", "id"]]);
            $.MRMediaRemoteSendCommand(5, null) ? "ok" : "fail";
            """
        case .seek(let seconds):
            guard seconds.isFinite, seconds >= 0, seconds <= 86_400 else { return nil }
            let formatted = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), seconds)
            actionSnippet = """
            ObjC.bindFunction("MRMediaRemoteSetElapsedTime", ["void", ["double"]]);
            $.MRMediaRemoteSetElapsedTime(\(formatted));
            "ok";
            """
        }

        guard let trimmedExpected = expectedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedExpected.isEmpty,
              let encoded = try? JSONSerialization.data(withJSONObject: [trimmedExpected], options: []),
              let arr = String(data: encoded, encoding: .utf8), arr.count >= 2 else { return nil }
        let expectedJSON = String(arr.dropFirst().dropLast())

        return """
        ObjC.import("Foundation");
        const bundle = $.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/MediaRemote.framework");
        if (!bundle || !bundle.load) { "fail"; }
        else {
            const expectedBID = \(expectedJSON);
            let targetMatched = false;
            if (expectedBID !== null) {
                try {
                    const reqCls = $.NSClassFromString("MRNowPlayingRequest");
                    const path = reqCls ? reqCls.localNowPlayingPlayerPath : null;
                    const client = (path && !path.isNil()) ? path.client : null;
                    const bid = (client && !client.isNil()) ? client.bundleIdentifier : null;
                    const liveBID = (bid && !bid.isNil()) ? String(ObjC.unwrap(bid)).toLowerCase() : "";
                    targetMatched = (liveBID.length > 0 && liveBID === expectedBID.toLowerCase());
                } catch (e) {
                    targetMatched = false;
                }
            }
            if (!targetMatched) { "mismatch"; }
            else {
                \(actionSnippet)
            }
        }
        """
    }

    nonisolated private static func sendCommandViaOSAScript(_ command: SpatialMediaCommand, expectedBundleID: String?) -> CommandDispatchResult {
        guard let script = buildCommandJXA(command, expectedBundleID: expectedBundleID) else {
            return .failed
        }
        guard let out = runProcess(executable: "/usr/bin/osascript", arguments: ["-l", "JavaScript", "-e", script], timeout: 2.0),
              let text = String(data: out, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return .failed
        }
        if text == "ok" { return .ok }
        if text == "mismatch" { return .mismatch }
        return .failed
    }

    nonisolated static func runProcess(executable: String, arguments: [String], timeout: TimeInterval) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice

        let buffer = LockedPipeBuffer(maxBytes: 4 * 1024 * 1024)
        let eof = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let readerHandle = outPipe.fileHandleForReading
        let writerHandle = outPipe.fileHandleForWriting

        // Drain stdout via readabilityHandler to avoid pipe-buffer deadlocks and
        // never close a FileHandle concurrently while another thread blocks in availableData.
        readerHandle.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                eof.signal()
            } else {
                buffer.append(chunk)
            }
        }

        proc.terminationHandler = { _ in done.signal() }
        do {
            try proc.run()
            // Close the parent's write end immediately so EOF is delivered as soon as the child exits.
            try? writerHandle.close()
        } catch {
            readerHandle.readabilityHandler = nil
            try? readerHandle.close()
            try? writerHandle.close()
            return nil
        }

        let waitResult = done.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            if proc.isRunning { proc.terminate() }
            if done.wait(timeout: .now() + 0.3) == .timedOut, proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
                _ = done.wait(timeout: .now() + 0.3)
            }
            readerHandle.readabilityHandler = nil
            _ = buffer.finishAndTake()
            try? readerHandle.close()
            return nil
        }

        let eofResult = eof.wait(timeout: .now() + 0.5)
        readerHandle.readabilityHandler = nil
        let outputData = buffer.finishAndTake()
        try? readerHandle.close()
        guard eofResult == .success, proc.terminationStatus == 0 else { return nil }
        return outputData
    }
}

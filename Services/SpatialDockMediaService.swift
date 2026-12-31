import AppKit
import ApplicationServices
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum SpatialMediaSource: String, CaseIterable, Codable, Sendable {
    case music, spotify, qqMusic, system

    static var knownApps: [SpatialMediaSource] { [.music, .spotify, .qqMusic] }
    var isKnownApp: Bool { self != .system }

    /// Keep the selection order explicit for older Swift type checkers and
    /// ensure opening a displayed track cannot select an unrelated player.
    static func openTarget(displayed: Self?, recent: Self?, running: [Self], frontmostBundleID: String?) -> Self {
        if let displayed { return displayed }
        if let recent, recent == .system || running.contains(recent) { return recent }
        if let frontmostBundleID, let frontmost = running.first(where: { $0.bundleID == frontmostBundleID }) {
            return frontmost
        }
        if let first = running.first { return first }
        return recent ?? .music
    }
    var bundleID: String {
        switch self {
        case .music: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        case .qqMusic: return "com.tencent.QQMusicMac"
        case .system: return ""
        }
    }
    var title: String {
        switch self {
        case .music: return "Apple Music"
        case .spotify: return "Spotify"
        case .qqMusic: return "QQ 音乐"
        case .system: return L("正在播放", "Now Playing")
        }
    }
}
enum SpatialMediaCommand: Equatable, Sendable {
    case toggle, previous, next, seek(Double)
}
enum SpatialMediaArtwork {
    static func thumbnail(_ bytes: Data?) -> Data? {
        guard let bytes, !bytes.isEmpty, bytes.count <= 2*1024*1024,
              let input=CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              let properties=CGImageSourceCopyPropertiesAtIndex(input,0,nil) as? [CFString:Any],
              let width=properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height=properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.intValue>0,height.intValue>0,width.intValue<=8192,height.intValue<=8192,
              let image=CGImageSourceCreateThumbnailAtIndex(input,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:96,
                kCGImageSourceShouldCacheImmediately:true
              ] as CFDictionary) else { return nil }
        let result=NSMutableData()
        guard let out=CGImageDestinationCreateWithData(result,UTType.png.identifier as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(out,image,nil)
        guard CGImageDestinationFinalize(out),result.length <= 160*1024 else { return nil }
        return result as Data
    }
}

struct SpatialMediaTrack: Equatable, Sendable {
    let source: SpatialMediaSource
    let title: String
    let artist: String
    let playing: Bool
    let duration: Double?
    let position: Double?
    let updatedAt: TimeInterval
    var artwork: Data? = nil
    var appName: String? = nil
    var appBundleID: String? = nil

    var displaySourceName: String {
        if let appName, !appName.isEmpty { return appName }
        return source.title
    }

    var resolvedBundleID: String? {
        if let appBundleID = appBundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !appBundleID.isEmpty { return appBundleID }
        return source.bundleID.isEmpty ? nil : source.bundleID
    }

    /// A universal track with no verified app identity is display-only.
    var hasVerifiedTransport: Bool { source != .system || resolvedBundleID != nil }

    func targetsSamePlayer(as other: Self) -> Bool {
        guard source == other.source, hasVerifiedTransport, other.hasVerifiedTransport else { return false }
        if source != .system { return true }
        guard let a = resolvedBundleID, let b = other.resolvedBundleID else { return false }
        return a.caseInsensitiveCompare(b) == .orderedSame
    }

    func matchesTransportTrack(_ other: Self) -> Bool {
        targetsSamePlayer(as: other) && title == other.title && artist == other.artist
    }

    func canPerform(_ command: SpatialMediaCommand) -> Bool {
        guard hasVerifiedTransport else { return false }
        if case .seek(let seconds) = command {
            return source != .qqMusic && seconds.isFinite && seconds >= 0 &&
                duration.map { $0 > 0 && seconds <= $0 + 1 } == true && position != nil
        }
        return true
    }

    func estimatedPosition(at now: TimeInterval) -> Double? {
        guard let position, let duration, duration > 0 else { return nil }
        return min(duration,max(0,position + (playing ? max(0,now-updatedAt) : 0)))
    }

    func settingPlayback(_ playing: Bool, at now: TimeInterval) -> Self {
        guard self.playing != playing else { return self }
        return Self(source: source, title: title, artist: artist, playing: playing, duration: duration,
                    position: estimatedPosition(at: now), updatedAt: now, artwork: artwork,
                    appName: appName, appBundleID: appBundleID)
    }

    /// Notifications are metadata, never commands. Allowlisted provider, bounded
    /// text and sane timing; missing timestamps are not invented.
    static func event(source: SpatialMediaSource, title: String, artist: String, state: String,
                      durationMS: Double?, positionMS: Double?, now: TimeInterval, artwork: Data? = nil,
                      appName: String? = nil, appBundleID: String? = nil) -> Self? {
        let state = state.lowercased()
        guard state == "playing" || state == "paused", !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let duration = durationMS.flatMap { $0.isFinite && $0 > 0 && $0 <= 86_400_000 ? $0/1000 : nil }
        let position = positionMS.flatMap { p in
            p.isFinite && p >= 0 && duration.map { p/1000 <= $0 + 2 } == true ? p/1000 : nil
        }
        return Self(source: source, title: String(title.prefix(180)), artist: String(artist.prefix(120)),
                    playing: state == "playing", duration: duration, position: position, updatedAt: now,
                    artwork: artwork, appName: appName, appBundleID: appBundleID)
    }
}

struct SpatialMediaState {
    static let pauseGrace: TimeInterval = 8
    private(set) var tracks: [SpatialMediaSource: SpatialMediaTrack] = [:]
    private var activityAt: [SpatialMediaSource: TimeInterval] = [:]
    mutating func receive(_ track: SpatialMediaTrack?, source: SpatialMediaSource) {
        guard let track else { tracks[source] = nil; activityAt[source] = nil; return }
        guard track.source == source else { return }
        guard let old = tracks[source] else { tracks[source] = track; activityAt[source] = track.updatedAt; return }
        guard track.updatedAt >= old.updatedAt else { return }
        // A late artist lookup is metadata enrichment, not a song change.
        // Different players (bundleID) must never inherit each other's artwork or clock,
        // even when playing a track with the same title and artist.
        let samePlayer: Bool
        if source == .system {
            let oldBID = old.appBundleID?.lowercased() ?? ""
            let newBID = track.appBundleID?.lowercased() ?? ""
            samePlayer = oldBID == newBID
        } else {
            samePlayer = true
        }
        let sameSong = samePlayer && old.title == track.title &&
            (old.artist == track.artist || old.artist.isEmpty || track.artist.isEmpty)
        guard sameSong else { tracks[source] = track; activityAt[source] = track.updatedAt; return }
        if track.playing != old.playing { activityAt[source] = track.updatedAt }
        // A play/pause notification often lacks the artwork and clock. Freeze
        // the known position at the event, never advance it while paused.
        let artist = track.artist.isEmpty ? old.artist : track.artist
        let duration = track.duration ?? old.duration
        let position = track.position ?? old.estimatedPosition(at: track.updatedAt)
        let appName = track.appName ?? old.appName
        let appBundleID = track.appBundleID ?? old.appBundleID
        if track.playing == old.playing, artist == old.artist, duration == old.duration,
           appName == old.appName, appBundleID == old.appBundleID,
           track.position == nil || (!track.playing && position == old.position),
           track.artwork == nil || track.artwork == old.artwork { return }
        tracks[source] = SpatialMediaTrack(source: source, title: track.title, artist: artist,
            playing: track.playing, duration: duration, position: position.map { min($0, duration ?? $0) },
            updatedAt: track.updatedAt, artwork: track.artwork ?? old.artwork,
            appName: appName, appBundleID: appBundleID)
    }
    func activityTimestamp(for track: SpatialMediaTrack) -> TimeInterval { activityAt[track.source] ?? track.updatedAt }
    func active(now: TimeInterval, keepsPaused: Bool = false) -> SpatialMediaTrack? {
        func precedes(_ lhs: SpatialMediaTrack, _ rhs: SpatialMediaTrack) -> Bool {
            let left = activityAt[lhs.source] ?? lhs.updatedAt
            let right = activityAt[rhs.source] ?? rhs.updatedAt
            return left == right ? lhs.source.rawValue < rhs.source.rawValue : left < right
        }
        let playing = tracks.values.filter(\.playing).max(by: precedes)
        return playing ?? tracks.values.filter { keepsPaused || now-(activityAt[$0.source] ?? $0.updatedAt) <= Self.pauseGrace }.max(by: precedes)
    }
}

enum SpatialMediaPollingPolicy {
    /// The existing Dock recovery tick is enough. A pinned music slot also
    /// reconciles a stopped/unknown player, so a missed notification cannot
    /// strand an otherwise running provider behind the idle placeholder.
    static func shouldProbe(_ source: SpatialMediaSource, track: SpatialMediaTrack?, keepsPaused: Bool,
                            lastAttempt: TimeInterval, now: TimeInterval) -> Bool {
        guard source.isKnownApp && source != .qqMusic else { return false }
        if track?.playing == true { return now - lastAttempt >= 8 }
        return keepsPaused && now - lastAttempt >= 10
    }
}

enum SpatialMediaRecoveryPolicy {
    // QQ can switch songs without changing CoreAudio output and without
    // emitting AX notifications. Recover only while the player is relevant.
    static let activeTick: TimeInterval = 0.5
    static let idleTick: TimeInterval = 2
    static func tick(qqOutput: Bool?, qqPlaying: Bool, remotePlaying: Bool) -> TimeInterval {
        qqOutput == true || qqPlaying || remotePlaying ? activeTick : idleTick
    }
    static func qqInterval(playing: Bool, output: Bool?, hasVisiblePausedTrack: Bool) -> TimeInterval {
        if playing || output == true { return 0.45 }
        return hasVisiblePausedTrack ? 1.4 : 9
    }
    static func changedSongOrPlayback(_ before: SpatialMediaTrack?, _ after: SpatialMediaTrack) -> Bool {
        before?.source != after.source || before?.title != after.title ||
            before?.artist != after.artist || before?.playing != after.playing ||
            before?.resolvedBundleID != after.resolvedBundleID
    }
}

/// All surfaces share one demand-driven recovery clock and player event feed.
/// Audio samples never leave the player.
@MainActor
final class SpatialDockMediaService {
    static let shared = SpatialDockMediaService()
    private struct Subscriber {
        var keepsPaused: Bool
        let callback: (SpatialMediaTrack?, SpatialMediaSource?) -> Void
    }
    private var state = SpatialMediaState()
    private var subscribers: [UUID: Subscriber] = [:]
    private var keepsPaused: Bool { subscribers.values.contains(where: \.keepsPaused) }
    private var eventSubscribers: [UUID: (SpatialMediaTrack) -> Void] = [:]
    private var distributed: [NSObjectProtocol] = []
    private var terminated: NSObjectProtocol?
    private var qqWorkspaceObservers: [NSObjectProtocol] = []
    private var qqTarget: (pid:pid_t, identity:SpatialDockProcessIdentity)?
    private var qqOutput: Bool?
    private var qqReceivedSignal = false
    private var qqProbeEpoch: UInt64 = 0
    private var qqRefreshWork: DispatchWorkItem?
    private var qqShouldPublishEvent = false
    private var qqReading = false
    private var qqReadAgain = false
    private var qqTrackConfirmation = SpatialQQMusicPolicy.TrackChangeConfirmation()
    private var lastQQProbe: TimeInterval = -.infinity
    private var lastQQDiscovery: TimeInterval = -.infinity
    private var qqContinuity = SpatialQQMusicPolicy.Continuity()
    /// Last system Now Playing transport state while QQ Music was the Now
    /// Playing application. nil when the feed belongs to another player.
    private var qqRemotePlaying: Bool?
    private var runningSources: Set<SpatialMediaSource> = []
    private var preferredRunningSource: SpatialMediaSource?
    private var lastRunningDiscovery: TimeInterval = -.infinity
    private var runningSourceHint: SpatialMediaSource? {
        if let preferredRunningSource, runningSources.contains(preferredRunningSource) { return preferredRunningSource }
        return SpatialMediaSource.knownApps.first { runningSources.contains($0) }
    }
    private func refreshRunningSources() {
        lastRunningDiscovery = ProcessInfo.processInfo.systemUptime
        runningSources = Set(SpatialMediaSource.knownApps.filter { source in
            NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).contains { !$0.isTerminated }
        })
        if let preferredRunningSource, !runningSources.contains(preferredRunningSource) { self.preferredRunningSource = nil }
    }
    private var scriptReadAt: [SpatialMediaSource: TimeInterval] = [:]
    private var scriptInFlight: Set<SpatialMediaSource> = []
    private var pauseExpiry: DispatchWorkItem?
    private var generation: UInt64 = 0
    private var seedRequested = false
    private var eventRecoveryTimer: Timer?
    private var recoveryTickInterval: TimeInterval?
    private var lastMediaDiagnosticAt: [SpatialMediaSource: TimeInterval] = [:]
    private let scriptQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.media", qos: .utility)
    private let qqQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.qqMusic", qos: .userInitiated)
    private let qqControls = SpatialQQMusicControls()
    private lazy var qqAudio = SpatialQQMusicAudioMonitor(queue:qqQueue)
    private init() {}

    /// Cached event-backed snapshot: the idle notch never starts its own poll.
    func currentTrack(keepsPaused:Bool = false)->SpatialMediaTrack? {
        state.active(now:ProcessInfo.processInfo.systemUptime,keepsPaused:keepsPaused)
    }

    @discardableResult
    func subscribe(keepsPaused: Bool = false, _ callback: @escaping (SpatialMediaTrack?, SpatialMediaSource?) -> Void) -> UUID {
        let token = UUID(); subscribers[token] = Subscriber(keepsPaused: keepsPaused, callback: callback)
        startIfNeeded()
        syncEventRecoveryTimer()
        seedIfNeeded()
        publish()
        return token
    }
    func setKeepsPaused(_ value: Bool, for token: UUID) {
        guard let existing = subscribers[token], existing.keepsPaused != value else { return }
        subscribers[token]?.keepsPaused = value
        if value {
            scheduleQQRefresh(event: false)
            for source in SpatialMediaSource.knownApps where source != .qqMusic {
                refreshScript(source, includeArtwork: state.tracks[source]?.artwork == nil)
            }
            MediaRemoteAdapterService.shared.probeNow(force: true)
        }
        publish()
    }
    @discardableResult
    func subscribeEvents(_ callback: @escaping (SpatialMediaTrack) -> Void) -> UUID {
        let token = UUID(); eventSubscribers[token] = callback; startIfNeeded(); syncEventRecoveryTimer(); return token
    }
    func unsubscribe(_ token: UUID) {
        subscribers.removeValue(forKey: token); eventSubscribers.removeValue(forKey: token)
        if subscribers.isEmpty {
            seedRequested = false
            pauseExpiry?.cancel(); pauseExpiry = nil
            if eventSubscribers.isEmpty { stop() }
            // A HUD-only demand still needs the verified playback strip
            // cache/listener while QQ is playing; reset only on full stop.
        }
        syncEventRecoveryTimer()
    }

    private func syncEventRecoveryTimer() {
        #if DEBUG
        if isRecoveryFixture { return }
        #endif
        guard !subscribers.isEmpty || !eventSubscribers.isEmpty else {
            eventRecoveryTimer?.invalidate(); eventRecoveryTimer = nil; recoveryTickInterval = nil
            return
        }
        let qqPlaying = state.tracks[.qqMusic]?.playing == true
        let interval = SpatialMediaRecoveryPolicy.tick(
            qqOutput: qqOutput, qqPlaying: qqPlaying,
            remotePlaying: state.tracks[.system]?.playing == true)
        guard eventRecoveryTimer == nil || interval != recoveryTickInterval else { return }
        eventRecoveryTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcilePlayback() }
        }
        // The clock is independent of window/Dock discovery, including when
        // menus or mouse tracking temporarily run in a non-default mode.
        timer.tolerance = interval == SpatialMediaRecoveryPolicy.activeTick ? 0.04 : 0.25
        RunLoop.main.add(timer, forMode: .common)
        eventRecoveryTimer = timer; recoveryTickInterval = interval
    }

    private func startIfNeeded() {
        guard distributed.isEmpty else { return }
        refreshRunningSources()
        let dnc = DistributedNotificationCenter.default()
        for (source, name) in [(SpatialMediaSource.music,"com.apple.Music.playerInfo"),(.spotify,"com.spotify.client.PlaybackStateChanged")] {
            let token = dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                let title = note.userInfo?["Name"] as? String ?? ""
                let artist = note.userInfo?["Artist"] as? String ?? ""
                let playerState = note.userInfo?["Player State"] as? String ?? ""
                let duration = (note.userInfo?["Total Time"] as? NSNumber)?.doubleValue ?? (note.userInfo?["Duration"] as? NSNumber)?.doubleValue
                let position = (note.userInfo?["PositionMilliseconds"] as? NSNumber)?.doubleValue
                let artwork=(note.userInfo?["Artwork"] as? Data) ?? (note.userInfo?["Artwork Data"] as? Data)
                Task { @MainActor in
                    self?.receive(source: source, title: title, artist: artist, playerState: playerState,
                                  duration: duration, position: position, artwork: artwork)
                }
            }
            distributed.append(token)
        }
        terminated = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object:nil, queue:.main) { [weak self] note in
            let bundle = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor in
                guard let self else { return }
                if let source = SpatialMediaSource.knownApps.first(where: { $0.bundleID == bundle }) {
                    self.refreshRunningSources()
                    if source == .qqMusic { self.stopQQ(); self.startQQIfRunning() }
                    else { self.state.receive(nil, source: source) }
                    self.publish()
                } else if let bundle, self.state.tracks[.system]?.appBundleID == bundle {
                    self.state.receive(nil, source: .system)
                    self.publish()
                }
            }
        }
        let ws=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didActivateApplicationNotification] {
            qqWorkspaceObservers.append(ws.addObserver(forName:name,object:nil,queue:.main){[weak self] note in
                let bundle=(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                guard let source = SpatialMediaSource.knownApps.first(where: { $0.bundleID == bundle }) else { return }
                Task { @MainActor in
                    guard let self,!self.distributed.isEmpty else{return}
                    self.runningSources.insert(source)
                    self.preferredRunningSource = source
                    self.publish()
                    if source != .qqMusic {
                        guard !self.subscribers.isEmpty,
                              name == NSWorkspace.didLaunchApplicationNotification ||
                              ProcessInfo.processInfo.systemUptime - (self.scriptReadAt[source] ?? -.infinity) >= 2 else { return }
                        self.refreshScript(source, includeArtwork: self.state.tracks[source]?.artwork == nil)
                        return
                    }
                    self.startQQIfRunning()
                    if self.qqOutput==true || self.state.tracks[.qqMusic]?.playing==true || !self.subscribers.isEmpty {
                        self.scheduleQQRefresh(event:true)
                    }
                }
            })
        }
        startQQIfRunning()
        MediaRemoteAdapterService.shared.onSnapshot = { [weak self] snapshot in
            self?.receiveMediaRemoteSnapshot(snapshot)
        }
        MediaRemoteAdapterService.shared.start()
    }

    private func startQQIfRunning() {
        guard !distributed.isEmpty else{return}
        lastQQDiscovery = ProcessInfo.processInfo.systemUptime
        let apps=NSRunningApplication.runningApplications(withBundleIdentifier:SpatialMediaSource.qqMusic.bundleID).filter{!$0.isTerminated}
        guard apps.count==1,let app=apps.first,let identity=SpatialDockProcessIdentity.read(app) else {
            if qqTarget != nil {stopQQ()};return
        }
        if let qqTarget,qqTarget.pid==app.processIdentifier,qqTarget.identity==identity {return}
        if qqTarget != nil {stopQQ()}
        let pid=app.processIdentifier
        qqTarget=(pid,identity);qqOutput=nil;qqReceivedSignal=false
        let current=generation
        qqAudio.start(pid:pid){[weak self] output in
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==current,!self.distributed.isEmpty,self.qqTarget?.pid==pid,
                      self.qqTarget?.identity==identity else{return}
                let isEvent=self.qqReceivedSignal
                self.qqReceivedSignal=true;self.qqOutput=output
                self.syncEventRecoveryTimer()
                if output==true || self.state.tracks[.qqMusic] != nil || !self.subscribers.isEmpty {
                    self.scheduleQQRefresh(event:isEvent)
                }
            }
        }
    }

    private func stopQQ() {
        qqProbeEpoch &+= 1
        qqRefreshWork?.cancel();qqRefreshWork=nil;qqShouldPublishEvent=false
        qqReading = false; qqReadAgain = false; qqTrackConfirmation = .init()
        if qqTarget != nil {
            qqAudio.stop()
            qqQueue.async { [qqControls] in qqControls.reset() }
        }
        lastQQProbe = -.infinity; qqContinuity = .init()
        qqRemotePlaying = nil
        qqTarget=nil;qqOutput=nil;qqReceivedSignal=false
        if state.tracks[.qqMusic] != nil {state.receive(nil,source:.qqMusic);publish()}
    }

    func qqControlChanged(pid: pid_t) {
        guard pid == qqTarget?.pid, !subscribers.isEmpty || !eventSubscribers.isEmpty else { return }
        scheduleQQRefresh(event: true)
    }

    /// CoreAudio can stay active for gapless playback; some versions of QQ
    /// also omit AX change notifications. This clock belongs to the media
    /// service, not to a particular Dock or control-center window.
    private func reconcilePlayback() {
        guard !subscribers.isEmpty || !eventSubscribers.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Launch notifications may arrive before the app has an identity,
        // or be missed across sleep. Use the existing tick to repair a
        // missing target, without enumerating apps on every refresh.
        if qqTarget == nil, now - lastQQDiscovery >= 12 { startQQIfRunning() }
        if now - lastRunningDiscovery >= 12 {
            let previous = runningSourceHint
            refreshRunningSources()
            if previous != runningSourceHint { publish() }
        }
        let playing = state.tracks[.qqMusic]?.playing == true
        let qqInterval = SpatialMediaRecoveryPolicy.qqInterval(
            playing: playing, output: qqOutput,
            hasVisiblePausedTrack: keepsPaused && state.tracks[.qqMusic] != nil)
        if qqTarget != nil, qqRefreshWork == nil, !qqReading,
           now - lastQQProbe >= qqInterval {
            scheduleQQRefresh(event: false)
        }
        for source in SpatialMediaSource.knownApps {
            let track = state.tracks[source]
            if SpatialMediaPollingPolicy.shouldProbe(source, track: track, keepsPaused: keepsPaused,
                                                     lastAttempt: scriptReadAt[source] ?? -.infinity, now: now) {
                refreshScript(source, includeArtwork: track == nil)
            }
        }
        MediaRemoteAdapterService.shared.probeIfNeeded()
    }

    private func scheduleQQRefresh(event: Bool, retry: Bool = false) {
        guard let target = qqTarget, !distributed.isEmpty else { return }
        qqShouldPublishEvent = qqShouldPublishEvent || event
        // A burst of AX and audio events shares the pending read. Never
        // postpone its deadline indefinitely or build a queue of stale reads.
        guard qqRefreshWork == nil else { return }
        if qqReading { qqReadAgain = true; return }
        qqProbeEpoch &+= 1
        let epoch = qqProbeEpoch, current = generation
        let scheduledAt = ProcessInfo.processInfo.systemUptime
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == current, self.qqProbeEpoch == epoch else { return }
            self.qqRefreshWork = nil
            self.qqReading = true
            let emit = self.qqShouldPublishEvent
            self.qqShouldPublishEvent = false
            // Event consumers also display song metadata. Only avoid AX
            // strip discovery for event-only quiet/unknown output.
            let needsMetadata = !self.subscribers.isEmpty || self.qqOutput == true ||
                self.state.tracks[.qqMusic]?.playing == true
            self.lastQQProbe = ProcessInfo.processInfo.systemUptime
            self.qqQueue.async { [weak self, qqControls = self.qqControls] in
                let queryStarted = ProcessInfo.processInfo.systemUptime
                var playback = SpatialQQMusicPolicy.Playback()
                let app = NSRunningApplication(processIdentifier: target.pid)
                let sameProcess = app?.bundleIdentifier == SpatialMediaSource.qqMusic.bundleID &&
                    app.flatMap(SpatialDockProcessIdentity.read) == target.identity
                if sameProcess {
                    if needsMetadata { playback = qqControls.read(pid: target.pid) }
                    else { playback.action = SpatialQQMusicMenu.readToggle(pid: target.pid) }
                }
                let queryFinished = ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.async { [weak self, playback] in
                    guard let self, self.generation == current, self.qqProbeEpoch == epoch,
                          self.qqTarget?.pid == target.pid, self.qqTarget?.identity == target.identity else { return }
                    self.qqReading = false
                    guard sameProcess else {
                        self.startQQIfRunning()
                        return
                    }
                    defer {
                        if self.qqReadAgain {
                            self.qqReadAgain = false
                            self.scheduleQQRefresh(event: false)
                        }
                    }
                    let output = self.qqOutput
                    let previous = self.state.tracks[.qqMusic]
                    let now = ProcessInfo.processInfo.systemUptime
                    // Audio changes often precede the UI. Allow one follow-up
                    // read without tearing down the controls in between.
                    let mismatch = (output == true && playback.action == .play) ||
                                   (output == false && playback.action == .pause)
                    let waitingForSong = self.qqTrackConfirmation.shouldRetry(song: playback.song, at: now)
                    if waitingForSong || self.qqContinuity.awaitingConfirmation(playback.action, at: now) ||
                        (!retry && emit && (playback.action == nil || mismatch)) {
                        self.scheduleQQRefresh(event: emit, retry: true)
                        return
                    }
                    self.receiveQQPlayback(playback, output: output, previous: previous, now: now, emit: emit)
                    if let track = self.state.tracks[.qqMusic],
                       SpatialMediaRecoveryPolicy.changedSongOrPlayback(previous, track) {
                        self.logMediaChange(source: .qqMusic, trigger: emit ? "event" : "recovery",
                                            scheduledAt: scheduledAt, queryStarted: queryStarted,
                                            queryFinished: queryFinished)
                    }
                }
            }
        }
        qqRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (retry ? 0.22 : 0.06), execute: work)
    }

    private func receiveQQPlayback(_ playback: SpatialQQMusicPolicy.Playback, output: Bool?,
                                   previous: SpatialMediaTrack?, now: TimeInterval, emit: Bool) {
        let resolved = qqContinuity.resolve(playback, output: output, previous: previous,
                                            now: now, keepsPaused: keepsPaused)
        let track = SpatialQQRemotePlaybackPolicy.reconcile(resolved, remotePlaying: qqRemotePlaying)
        guard track != previous else { return }
        state.receive(track, source: .qqMusic)
        if let track, emit || SpatialMediaRecoveryPolicy.changedSongOrPlayback(previous, track) {
            for callback in Array(eventSubscribers.values) { callback(track) }
        }
        publish()
    }

    #if DEBUG
    // Detached service fixture exercises the same state/publication entry as
    // a scheduled AX read. It installs no system observers or player commands.
    static func recoveryFixture(_ subscriber: @escaping (SpatialMediaTrack?, SpatialMediaSource?) -> Void,
                                event: @escaping (SpatialMediaTrack) -> Void) -> SpatialDockMediaService {
        let fixture = SpatialDockMediaService()
        fixture.isRecoveryFixture = true
        fixture.subscribers[UUID()] = Subscriber(keepsPaused: true, callback: subscriber)
        fixture.eventSubscribers[UUID()] = event
        return fixture
    }
    private var isRecoveryFixture = false
    func recoveryFixtureReceiveQQ(_ playback: SpatialQQMusicPolicy.Playback, output: Bool?, at now: TimeInterval) {
        receiveQQPlayback(playback, output: output, previous: state.tracks[.qqMusic], now: now, emit: false)
    }
    func recoveryFixtureReceiveRemote(_ snapshot: MediaRemoteSnapshot?) {
        receiveMediaRemoteSnapshot(snapshot)
    }
    var recoveryFixtureQQTrack: SpatialMediaTrack? { state.tracks[.qqMusic] }
    var recoveryFixtureSystemTrack: SpatialMediaTrack? { state.tracks[.system] }
    #endif

    private func seedIfNeeded() {
        guard !seedRequested, !subscribers.isEmpty else { return }
        seedRequested = true
        if qqTarget != nil { scheduleQQRefresh(event: false) }
        for source in SpatialMediaSource.knownApps where source != .qqMusic {
            refreshScript(source, includeArtwork: true)
        }
        MediaRemoteAdapterService.shared.probeNow(force: true)
    }

    /// Only query an already-authorized, running player. Discard replies that
    /// raced a newer notification or a relaunch of the same bundle.
    private func refreshScript(_ source: SpatialMediaSource, includeArtwork: Bool) {
        guard source.isKnownApp, source != .qqMusic,
              !subscribers.isEmpty || !eventSubscribers.isEmpty,
              !scriptInFlight.contains(source) else { return }
        // Count absent or unauthorized players as attempts as well. Avoid
        // re-enumerating them on every 2-second Dock refresh.
        scriptReadAt[source] = ProcessInfo.processInfo.systemUptime
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).first,
              let identity = SpatialDockProcessIdentity.read(app), scriptInFlight.insert(source).inserted else { return }
        let current = generation, old = state.tracks[source]
        let scheduledAt = ProcessInfo.processInfo.systemUptime
        scriptQueue.async { [weak self] in
            let queryStarted = ProcessInfo.processInfo.systemUptime
            let result = Self.canAutomateWithoutPrompt(source) ? Self.query(source, includeArtwork: includeArtwork) : nil
            let queryFinished = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                self.scriptInFlight.remove(source)
                guard !self.subscribers.isEmpty || !self.eventSubscribers.isEmpty,
                      let result, SpatialDockProcessIdentity.read(app) == identity else { return }
                guard self.state.tracks[source] == old else {
                    // If a different track arrived while the script was busy,
                    // give it one chance to obtain its own clock and cover.
                    if let latest = self.state.tracks[source],
                       latest.title != old?.title || latest.artist != old?.artist {
                        self.refreshScript(source, includeArtwork: latest.artwork == nil)
                    }
                    return
                }
                guard case .track(let result) = result else {
                    if old != nil { self.state.receive(nil, source: source); self.publish() }
                    return
                }
                if let old, old.title == result.title, old.artist == result.artist, old.playing == result.playing,
                   old.duration == result.duration, result.artwork == nil || old.artwork == result.artwork,
                   let position = old.estimatedPosition(at: result.updatedAt),
                   let actual = result.position, abs(position - actual) < 1 { return }
                self.state.receive(result, source: source)
                let changed = SpatialMediaRecoveryPolicy.changedSongOrPlayback(old, result)
                if changed {
                    for callback in Array(self.eventSubscribers.values) { callback(result) }
                }
                self.publish()
                if changed {
                    self.logMediaChange(source: source, trigger: "script",
                                        scheduledAt: scheduledAt, queryStarted: queryStarted,
                                        queryFinished: queryFinished)
                }
            }
        }
    }

    private func stop() {
        generation &+= 1; seedRequested=false
        scriptInFlight.removeAll(); scriptReadAt.removeAll()
        lastMediaDiagnosticAt.removeAll()
        runningSources.removeAll(); preferredRunningSource = nil; lastRunningDiscovery = -.infinity
        for token in distributed { DistributedNotificationCenter.default().removeObserver(token) }
        distributed.removeAll()
        if let terminated { NSWorkspace.shared.notificationCenter.removeObserver(terminated); self.terminated = nil }
        for token in qqWorkspaceObservers {NSWorkspace.shared.notificationCenter.removeObserver(token)}
        qqWorkspaceObservers.removeAll()
        MediaRemoteAdapterService.shared.onSnapshot = nil
        MediaRemoteAdapterService.shared.stop()
        stopQQ()
        pauseExpiry?.cancel(); pauseExpiry = nil
        state = SpatialMediaState()
    }

    /// Receives universal Now Playing updates from MediaRemoteAdapterService
    /// (NetEase Cloud Music, browsers, YouTube Music, IINA, VLC, etc.).
    private func receiveMediaRemoteSnapshot(_ snapshot: MediaRemoteSnapshot?) {
        #if DEBUG
        let fixtureActive = isRecoveryFixture
        #else
        let fixtureActive = false
        #endif
        guard !distributed.isEmpty || fixtureActive else { return }
        guard let snapshot else {
            if state.tracks[.system] != nil {
                state.receive(nil, source: .system)
                publish()
            }
            return
        }
        let remoteQQ = snapshot.bundleIdentifier.map {
            SpatialMediaSource.qqMusic.bundleID.caseInsensitiveCompare($0) == .orderedSame
        } ?? false
        qqRemotePlaying = remoteQQ ? snapshot.playing : nil
        // Avoid duplicating tracks already handled natively by Apple Music, Spotify, or QQ Music.
        if let bid = snapshot.bundleIdentifier,
           let known = SpatialMediaSource.knownApps.first(where: { $0.bundleID.caseInsensitiveCompare(bid) == .orderedSame }),
           let existing = state.tracks[known] {
            if known == .qqMusic, let corrected = SpatialQQRemotePlaybackPolicy.reconcile(existing, remotePlaying: qqRemotePlaying),
               corrected != existing {
                state.receive(corrected, source: .qqMusic)
                for callback in Array(eventSubscribers.values) { callback(corrected) }
                if state.tracks[.system] != nil { state.receive(nil, source: .system) }
                publish()
                return
            }
            // A system feed identifying the same app can expose a new track
            // before its native notification. Keep native transport/metadata
            // authoritative; immediately verify rather than suppress the hint.
            if existing.title != snapshot.title || existing.playing != snapshot.playing ||
                (!snapshot.artist.isEmpty && existing.artist != snapshot.artist) {
                if known == .qqMusic { scheduleQQRefresh(event: true) }
                else { refreshScript(known, includeArtwork: false) }
            }
            if state.tracks[.system] != nil {
                state.receive(nil, source: .system)
                publish()
            }
            return
        }
        let old = state.tracks[.system]
        let sameSystemIdentity = (old?.appBundleID?.lowercased() ?? "") == (snapshot.bundleIdentifier?.lowercased() ?? "")
            && old?.title == snapshot.title
            && old?.artist == snapshot.artist
        let track = SpatialMediaTrack(
            source: .system,
            title: snapshot.title,
            artist: snapshot.artist,
            playing: snapshot.playing,
            duration: snapshot.duration,
            position: snapshot.position,
            updatedAt: snapshot.updatedAt,
            artwork: sameSystemIdentity ? old?.artwork : nil,
            appName: snapshot.appName,
            appBundleID: snapshot.bundleIdentifier
        )
        let changedSongOrState = old == nil || !sameSystemIdentity || old?.playing != track.playing
        let changedPosition = old?.estimatedPosition(at: track.updatedAt).flatMap { before in track.position.map { abs($0 - before) > 2 } } ?? false
        state.receive(track, source: .system)
        if changedSongOrState || changedPosition {
            for callback in Array(eventSubscribers.values) { callback(track) }
        }
        publish()
        if let rawArtwork = snapshot.artworkData, state.tracks[.system]?.artwork == nil {
            let current = generation
            let expectedBID = track.appBundleID?.lowercased() ?? ""
            scriptQueue.async { [weak self] in
                guard let thumb = SpatialMediaArtwork.thumbnail(rawArtwork) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == current, var active = self.state.tracks[.system],
                          (active.appBundleID?.lowercased() ?? "") == expectedBID,
                          active.title == track.title, active.artist == track.artist else { return }
                    active.artwork = thumb
                    self.state.receive(active, source: .system)
                    self.publish()
                }
            }
        }
    }

    private func receive(source: SpatialMediaSource, title: String, artist: String, playerState: String,
                         duration: Double?, position: Double?, artwork: Data?) {
        guard !distributed.isEmpty else { return }
        let raw = playerState.lowercased()
        guard ["playing","paused","stopped"].contains(raw) else { return }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty else {
            state.receive(nil,source:source); publish(); return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let old = state.tracks[source]
        let track: SpatialMediaTrack?
        if raw != "stopped", title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            track = old?.settingPlayback(raw == "playing", at: now)
        } else {
            track = SpatialMediaTrack.event(source: source, title: title,
                artist: artist.isEmpty && title == old?.title ? (old?.artist ?? "") : artist, state: raw,
                durationMS: duration, positionMS: position, now: now)
        }
        state.receive(track,source:source)
        if let track { for callback in Array(eventSubscribers.values) { callback(track) } }
        publish()
        if let track, SpatialMediaRecoveryPolicy.changedSongOrPlayback(old, track) {
            logMediaChange(source: source, trigger: "notification",
                           scheduledAt: now, queryStarted: now, queryFinished: now)
        }
        if raw != "stopped", state.tracks[source]?.position == nil || (source == .music && artwork == nil && state.tracks[source]?.artwork == nil) {
            refreshScript(source, includeArtwork: artwork == nil && state.tracks[source]?.artwork == nil)
        }
        if let track, let artwork, artwork.count<=2*1024*1024, state.tracks[source]?.artwork == nil {
            let current=generation
            scriptQueue.async { [weak self] in
                guard let thumbnail=SpatialMediaArtwork.thumbnail(artwork) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.generation==current,var active=self.state.tracks[source],
                          active.title==track.title,active.artist==track.artist else { return }
                    active.artwork=thumbnail; self.state.receive(active,source:source); self.publish()
                }
            }
        }
    }

    /// Record only bounded stage timings on actual playback changes. No
    /// title, artist, app identity, artwork, or user data is written.
    private func logMediaChange(source: SpatialMediaSource, trigger: String, scheduledAt: TimeInterval,
                                queryStarted: TimeInterval, queryFinished: TimeInterval) {
        guard DebugLog.isEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - (lastMediaDiagnosticAt[source] ?? -.infinity) >= 0.5 else { return }
        lastMediaDiagnosticAt[source] = now
        DebugLog.info("Media", "playbackChange source=\(source.rawValue) trigger=\(trigger) queueMs=\(Int(max(0,queryStarted-scheduledAt)*1000)) readMs=\(Int(max(0,queryFinished-queryStarted)*1000)) deliverMs=\(Int(max(0,now-queryFinished)*1000)) totalMs=\(Int(max(0,now-scheduledAt)*1000))")
    }

    private func publish() {
        syncEventRecoveryTimer()
        guard !subscribers.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let active = state.active(now: now)
        let retained = active ?? state.active(now: now, keepsPaused: true)
        for subscriber in Array(subscribers.values) {
            let track = subscriber.keepsPaused ? retained : active
            // A running app is only a source hint: it cannot imply a track,
            // paused state, waveform or enabled controls without verification.
            subscriber.callback(track, subscriber.keepsPaused && track == nil ? runningSourceHint : nil)
        }
        pauseExpiry?.cancel(); pauseExpiry = nil
        if let active, !active.playing, subscribers.values.contains(where: { !$0.keepsPaused }) {
            let work = DispatchWorkItem { [weak self] in self?.publish() }
            pauseExpiry = work
            let delay = max(0.05, SpatialMediaState.pauseGrace + 0.05 - (now - state.activityTimestamp(for: active)))
            DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
        }
    }

    /// Only a direct UI invocation calls this. The Apple Events permission
    /// prompt, if required, belongs to this user action. Unsupported commands
    /// do not send fake global media keys or launch an inactive player.
    func perform(_ command: SpatialMediaCommand, source: SpatialMediaSource, expectedBundleID: String? = nil, completion: @escaping @MainActor (Bool) -> Void) {
        if source == .system {
            // Use the identity carried by the actual rendered control. Do not
            // replace a missing target with whichever player is active now.
            guard !distributed.isEmpty,
                  let targetBID = expectedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !targetBID.isEmpty,
                  let track = state.tracks[.system], track.canPerform(command),
                  track.resolvedBundleID?.caseInsensitiveCompare(targetBID) == .orderedSame else {
                completion(false); return
            }
            let current = generation
            MediaRemoteAdapterService.shared.sendCommand(command, expectedBundleID: targetBID) { [weak self] accepted in
                // Acceptance is not confirmation of playback state. The
                // adapter schedules a fresh authoritative snapshot instead.
                completion(accepted && self?.generation == current)
            }
            return
        }
        if source == .qqMusic {
            guard let target=qqTarget,!distributed.isEmpty else {completion(false);return}
            if case .seek=command {completion(false);return}
            let current=generation
            qqQueue.async {[weak self] in
                let result=SpatialQQMusicMenu.perform(command,pid:target.pid,expected:target.identity)
                DispatchQueue.main.async {[weak self] in
                    if result.success,let self,self.generation==current,self.qqTarget?.pid==target.pid,self.qqTarget?.identity==target.identity {
                        // Use the exact action QQ accepted, then verify against
                        // the strip. Its audio stream need not stop on pause.
                        if let action = result.toggle, let old = self.state.tracks[.qqMusic] {
                            let now = ProcessInfo.processInfo.systemUptime
                            self.qqContinuity.accepted(action, at: now)
                            let track = old.settingPlayback(action == .play, at: now)
                            if old != track {
                                self.state.receive(track, source: .qqMusic)
                                for callback in Array(self.eventSubscribers.values) { callback(track) }
                                self.publish()
                            }
                        } else if command == .previous || command == .next {
                            self.qqTrackConfirmation.accepted(previous: self.state.tracks[.qqMusic],
                                                              at: ProcessInfo.processInfo.systemUptime)
                        }
                        self.scheduleQQRefresh(event:true)
                    }
                    completion(result.success)
                }
            }
            return
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).first,
              let identity = SpatialDockProcessIdentity.read(app),
              let action = Self.scriptCommand(command) else { completion(false); return }
        let current = generation, old = state.tracks[source]
        scriptQueue.async { [weak self] in
            guard SpatialDockProcessIdentity.read(app) == identity else {
                DispatchQueue.main.async { completion(false) }; return
            }
            let script = "if application id \"\(source.bundleID)\" is running then\n tell application id \"\(source.bundleID)\" to \(action)\nend if"
            var error: NSDictionary?
            let result = NSAppleScript(source:script)?.executeAndReturnError(&error)
            let success = error == nil && result != nil
            let fresh = success ? Self.query(source,includeArtwork:command == .next || command == .previous) : nil
            DispatchQueue.main.async { [weak self] in
                if let self, self.generation == current, !self.distributed.isEmpty, let fresh,
                   SpatialDockProcessIdentity.read(app) == identity {
                    switch fresh {
                    case .track(let track):
                        if self.state.tracks[source] == old || self.state.tracks[source]?.title == track.title {
                            let changed = self.state.tracks[source] != track
                            self.state.receive(track, source: source)
                            if changed { for callback in Array(self.eventSubscribers.values) { callback(track) } }
                        }
                    case .stopped:
                        if self.state.tracks[source] == old { self.state.receive(nil, source: source) }
                    }
                    self.publish()
                }
                completion(success)
            }
        }
    }

    nonisolated static func scriptCommand(_ command: SpatialMediaCommand) -> String? {
        switch command {
        case .toggle: return "playpause"
        case .previous: return "previous track"
        case .next: return "next track"
        case .seek(let seconds):
            guard seconds.isFinite, seconds >= 0, seconds <= 86_400 else { return nil }
            return "set player position to " + String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),seconds)
        }
    }

    nonisolated private static func canAutomateWithoutPrompt(_ source: SpatialMediaSource) -> Bool {
        guard source != .qqMusic else{return false}
        var desc = AEDesc()
        let bytes = Array(source.bundleID.utf8)
        let status = bytes.withUnsafeBytes { AECreateDesc(typeApplicationBundleID, $0.baseAddress, $0.count, &desc) }
        guard status == noErr else { return false }
        defer { AEDisposeDesc(&desc) }
        return AEDeterminePermissionToAutomateTarget(&desc, typeWildCard, typeWildCard, false) == noErr
    }

    private enum PlayerRead: Sendable { case stopped, track(SpatialMediaTrack) }

    nonisolated private static func query(_ source: SpatialMediaSource, includeArtwork:Bool=false) -> PlayerRead? {
        guard source != .qqMusic,!NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty else { return nil }
        let script = """
        if application id "\(source.bundleID)" is running then
            tell application id "\(source.bundleID)"
                set playbackStateText to player state as text
                if playbackStateText is "stopped" then return {"stopped"}
                return {playbackStateText, name of current track, artist of current track, duration of current track as text, player position as text}
            end tell
        end if
        """
        var error: NSDictionary?
        guard let value = NSAppleScript(source:script)?.executeAndReturnError(&error), error == nil,
              let raw = value.atIndex(1)?.stringValue else { return nil }
        if raw.lowercased() == "stopped" { return .stopped }
        guard let title = value.atIndex(2)?.stringValue else { return nil }
        let timestamp = ProcessInfo.processInfo.systemUptime
        let duration = value.atIndex(4)?.stringValue.flatMap(Double.init).map { source == .music ? $0*1000 : $0 }
        let position = value.atIndex(5)?.stringValue.flatMap(Double.init).map { $0*1000 }
        let artwork:Data?
        if includeArtwork && source == .music && raw.lowercased()=="playing" {
            let coverScript="if application id \"com.apple.Music\" is running then\n tell application id \"com.apple.Music\" to return raw data of artwork 1 of current track\nend if"
            var coverError:NSDictionary?
            let cover=NSAppleScript(source:coverScript)?.executeAndReturnError(&coverError)
            artwork=coverError == nil ? SpatialMediaArtwork.thumbnail(cover?.data) : nil
        } else { artwork=nil }
        return SpatialMediaTrack.event(source:source,title:title,artist:value.atIndex(3)?.stringValue ?? "",
                                        state:raw,durationMS:duration,positionMS:position,now:timestamp,artwork:artwork).map(PlayerRead.track)
    }
}

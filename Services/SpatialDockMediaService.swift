import AppKit
import ApplicationServices
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum SpatialMediaSource: String, CaseIterable, Codable, Sendable {
    case music, spotify, qqMusic
    var bundleID: String {
        switch self {
        case .music: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        case .qqMusic: return "com.tencent.QQMusicMac"
        }
    }
    var title: String {
        switch self {
        case .music: return "Apple Music"
        case .spotify: return "Spotify"
        case .qqMusic: return "QQ 音乐"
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

    func estimatedPosition(at now: TimeInterval) -> Double? {
        guard let position, let duration, duration > 0 else { return nil }
        return min(duration,max(0,position + (playing ? max(0,now-updatedAt) : 0)))
    }

    /// Notifications are metadata, never commands. Allowlisted provider, bounded
    /// text and sane timing; missing timestamps are not invented.
    static func event(source: SpatialMediaSource, title: String, artist: String, state: String,
                      durationMS: Double?, positionMS: Double?, now: TimeInterval, artwork: Data? = nil) -> Self? {
        let state = state.lowercased()
        guard state == "playing" || state == "paused", !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let duration = durationMS.flatMap { $0.isFinite && $0 > 0 && $0 <= 86_400_000 ? $0/1000 : nil }
        let position = positionMS.flatMap { p in
            p.isFinite && p >= 0 && duration.map { p/1000 <= $0 + 2 } == true ? p/1000 : nil
        }
        return Self(source: source, title: String(title.prefix(180)), artist: String(artist.prefix(120)),
                    playing: state == "playing", duration: duration, position: position, updatedAt: now,artwork:artwork)
    }
}

struct SpatialMediaState {
    private(set) var tracks: [SpatialMediaSource: SpatialMediaTrack] = [:]
    mutating func receive(_ track: SpatialMediaTrack?, source: SpatialMediaSource) {
        var value=track
        if let old=tracks[source],old.title==value?.title,old.artist==value?.artist,value?.artwork==nil {
            value?.artwork=old.artwork
        }
        tracks[source]=value
    }
    func active(now: TimeInterval) -> SpatialMediaTrack? {
        let playing = tracks.values.filter(\.playing).max { $0.updatedAt < $1.updatedAt }
        return playing ?? tracks.values.filter { now-$0.updatedAt <= 8 }.max { $0.updatedAt < $1.updatedAt }
    }
}

/// Two consumers share one event listener set: the existing transient HUD and
/// the optional Spatial Dock. No recurring media polling or private MediaRemote.
/// QQ Music uses public CoreAudio output-change notifications + its own native
/// accessibility playback menu; it does not invent unsupported track metadata.
@MainActor
final class SpatialDockMediaService {
    static let shared = SpatialDockMediaService()
    private var state = SpatialMediaState()
    private var subscribers: [UUID: (SpatialMediaTrack?) -> Void] = [:]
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
    private var pauseExpiry: DispatchWorkItem?
    private var generation: UInt64 = 0
    private var seedRequested = false
    private let scriptQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.media", qos: .utility)
    private lazy var qqAudio = SpatialQQMusicAudioMonitor(queue:scriptQueue)
    private init() {}

    @discardableResult
    func subscribe(_ callback: @escaping (SpatialMediaTrack?) -> Void) -> UUID {
        let token = UUID(); subscribers[token] = callback
        startIfNeeded()
        seedIfNeeded()
        callback(state.active(now: ProcessInfo.processInfo.systemUptime))
        return token
    }
    @discardableResult
    func subscribeEvents(_ callback: @escaping (SpatialMediaTrack) -> Void) -> UUID {
        let token = UUID(); eventSubscribers[token] = callback; startIfNeeded(); return token
    }
    func unsubscribe(_ token: UUID) {
        subscribers.removeValue(forKey: token); eventSubscribers.removeValue(forKey: token)
        if subscribers.isEmpty && eventSubscribers.isEmpty { stop() }
    }

    private func startIfNeeded() {
        guard distributed.isEmpty else { return }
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
                if let source = SpatialMediaSource.allCases.first(where: { $0.bundleID == bundle }) {
                    if source == .qqMusic { self?.stopQQ(); self?.startQQIfRunning() }
                    else { self?.state.receive(nil, source: source); self?.publish() }
                }
            }
        }
        let ws=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didActivateApplicationNotification] {
            qqWorkspaceObservers.append(ws.addObserver(forName:name,object:nil,queue:.main){[weak self] note in
                let bundle=(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                guard bundle==SpatialMediaSource.qqMusic.bundleID else{return}
                Task { @MainActor in
                    guard let self,!self.distributed.isEmpty else{return}
                    self.startQQIfRunning()
                    // App activation can repair an unavailable/stale AX menu,
                    // but never spins a metadata polling timer.
                    if self.qqOutput==true || self.state.tracks[.qqMusic]?.playing==true {
                        self.scheduleQQRefresh(event:true)
                    }
                }
            })
        }
        startQQIfRunning()
    }

    private func startQQIfRunning() {
        guard !distributed.isEmpty else{return}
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
                // Idle QQ Music at startup should not trigger AX reads, an
                // invented paused track, or an activity card.
                if output==true || self.state.tracks[.qqMusic] != nil {
                    self.scheduleQQRefresh(event:isEvent)
                }
            }
        }
    }

    private func stopQQ() {
        qqProbeEpoch &+= 1
        qqRefreshWork?.cancel();qqRefreshWork=nil;qqShouldPublishEvent=false
        if qqTarget != nil {qqAudio.stop()}
        qqTarget=nil;qqOutput=nil;qqReceivedSignal=false
        if state.tracks[.qqMusic] != nil {state.receive(nil,source:.qqMusic);publish()}
    }

    private func scheduleQQRefresh(event:Bool, retry:Bool=false) {
        guard let target=qqTarget,!distributed.isEmpty else{return}
        qqShouldPublishEvent=qqShouldPublishEvent || event
        qqProbeEpoch &+= 1
        let epoch=qqProbeEpoch,current=generation,output=qqOutput
        qqRefreshWork?.cancel()
        let work=DispatchWorkItem{[weak self] in
            guard let self,self.generation==current,self.qqProbeEpoch==epoch else{return}
            self.qqRefreshWork=nil
            self.scriptQueue.async {[weak self] in
                // AX can be unavailable without granting permission; don't
                // request it. If it becomes available a subsequent real audio
                // change or activation will query again.
                let action:SpatialQQMusicPolicy.Toggle?
                if let app=NSRunningApplication(processIdentifier:target.pid),
                   SpatialDockProcessIdentity.read(app)==target.identity {
                    action=SpatialQQMusicMenu.readToggle(pid:target.pid)
                }else{action=nil}
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.generation==current,self.qqProbeEpoch==epoch,
                          self.qqTarget?.pid==target.pid,self.qqTarget?.identity==target.identity else{return}
                    let previous=self.state.tracks[.qqMusic]
                    let track=SpatialQQMusicPolicy.track(output:output,action:action,previous:previous,now:ProcessInfo.processInfo.systemUptime)
                    // Audio state is often delivered just before the menu title
                    // updates. Retry at most once for a real event, never poll.
                    if !retry && (action==nil || (output==true && action == .play) || (output != true && action == .pause)) {
                        self.scheduleQQRefresh(event:false,retry:true);return
                    }
                    let emit=self.qqShouldPublishEvent
                    self.qqShouldPublishEvent=false
                    guard track != previous else{return}
                    self.state.receive(track,source:.qqMusic)
                    if emit,let track {for callback in Array(self.eventSubscribers.values){callback(track)}}
                    self.publish()
                }
            }
        }
        qqRefreshWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+(retry ? 0.30:0.14),execute:work)
    }

    private func seedIfNeeded() {
        guard !seedRequested, !subscribers.isEmpty else { return }
        seedRequested = true
        // Only the persistent Dock needs initial player state. The existing
        // transient HUD remains notification-only. Never prompt on a seed.
        let current = generation
        for source in SpatialMediaSource.allCases where source != .qqMusic && !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty {
            scriptQueue.async { [weak self] in
                guard Self.canAutomateWithoutPrompt(source), let track = Self.query(source, includeArtwork:true) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == current, !self.distributed.isEmpty, self.state.tracks[source] == nil else { return }
                    self.state.receive(track,source:source); self.publish()
                }
            }
        }
    }
    private func stop() {
        generation &+= 1; seedRequested=false
        for token in distributed { DistributedNotificationCenter.default().removeObserver(token) }
        distributed.removeAll()
        if let terminated { NSWorkspace.shared.notificationCenter.removeObserver(terminated); self.terminated = nil }
        for token in qqWorkspaceObservers {NSWorkspace.shared.notificationCenter.removeObserver(token)}
        qqWorkspaceObservers.removeAll()
        stopQQ()
        pauseExpiry?.cancel(); pauseExpiry = nil
        state = SpatialMediaState()
    }

    private func receive(source: SpatialMediaSource, title: String, artist: String, playerState: String,
                         duration: Double?, position: Double?, artwork: Data?) {
        guard !distributed.isEmpty else { return }
        let raw = playerState.lowercased()
        guard ["playing","paused","stopped"].contains(raw) else { return }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty else {
            state.receive(nil,source:source); publish(); return
        }
        let track = SpatialMediaTrack.event(source: source,title:title,artist:artist,state:raw,
                                            durationMS:duration,positionMS:position,now:ProcessInfo.processInfo.systemUptime)
        state.receive(track,source:source)
        if let track { for callback in Array(eventSubscribers.values) { callback(track) } }
        publish()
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

    private func publish() {
        let now = ProcessInfo.processInfo.systemUptime
        let active = state.active(now: now)
        for callback in Array(subscribers.values) { callback(active) }
        pauseExpiry?.cancel(); pauseExpiry = nil
        if let active, !active.playing {
            let work = DispatchWorkItem { [weak self] in self?.publish() }
            pauseExpiry = work
            DispatchQueue.main.asyncAfter(deadline:.now()+max(0.05,8.05-(now-active.updatedAt)),execute:work)
        }
    }

    /// Only a direct UI invocation calls this. The Apple Events permission
    /// prompt, if required, belongs to this user action. Unsupported commands
    /// do not send fake global media keys or launch an inactive player.
    func perform(_ command: SpatialMediaCommand, source: SpatialMediaSource, completion: @escaping @MainActor (Bool) -> Void) {
        if source == .qqMusic {
            guard let target=qqTarget,!distributed.isEmpty else {completion(false);return}
            if case .seek=command {completion(false);return}
            let current=generation
            scriptQueue.async {[weak self] in
                let success=SpatialQQMusicMenu.perform(command,pid:target.pid,expected:target.identity)
                DispatchQueue.main.async {[weak self] in
                    if success,let self,self.generation==current,self.qqTarget?.pid==target.pid,self.qqTarget?.identity==target.identity {
                        self.scheduleQQRefresh(event:true)
                    }
                    completion(success)
                }
            }
            return
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty,
              let action = Self.scriptCommand(command) else { completion(false); return }
        let current = generation
        scriptQueue.async { [weak self] in
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty else {
                DispatchQueue.main.async { completion(false) }; return
            }
            let script = "if application id \"\(source.bundleID)\" is running then\n tell application id \"\(source.bundleID)\" to \(action)\nend if"
            var error: NSDictionary?
            let result = NSAppleScript(source:script)?.executeAndReturnError(&error)
            let success = error == nil && result != nil
            let fresh = success ? Self.query(source,includeArtwork:command == .next || command == .previous) : nil
            DispatchQueue.main.async { [weak self] in
                if let self, self.generation == current, !self.distributed.isEmpty, let fresh {
                    self.state.receive(fresh,source:source); self.publish()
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

    nonisolated private static func query(_ source: SpatialMediaSource, includeArtwork:Bool=false) -> SpatialMediaTrack? {
        guard source != .qqMusic,!NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty else { return nil }
        let script = "if application id \"\(source.bundleID)\" is running then\n tell application id \"\(source.bundleID)\" to return {player state as text, name of current track, artist of current track, duration of current track as text, player position as text}\nend if"
        var error: NSDictionary?
        guard let value = NSAppleScript(source:script)?.executeAndReturnError(&error), error == nil,
              let raw = value.atIndex(1)?.stringValue, let title = value.atIndex(2)?.stringValue else { return nil }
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
                                        state:raw,durationMS:duration,positionMS:position,now:ProcessInfo.processInfo.systemUptime,artwork:artwork)
    }
}

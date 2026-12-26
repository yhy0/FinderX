import AppKit
import ApplicationServices
import CoreAudio

/// QQ Music for Mac exposes actual playback actions through its own native
/// Accessibility menu, but does not provide AppleScript terminology or a
/// public cross-process now-playing metadata API. Do not infer its song title
/// or seek position from an app/window name.
enum SpatialQQMusicPolicy {
    enum Toggle: Equatable, Sendable { case play, pause }

    static func toggle(for title: String) -> Toggle? {
        switch title.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "播放", "Play": return .play
        case "暂停", "暫停", "Pause": return .pause
        default: return nil // "播放/暂停" gives no current-state evidence.
        }
    }

    static func commandMatches(_ command: SpatialMediaCommand, title: String) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        switch command {
        case .toggle: return toggle(for: title) != nil
        case .previous: return ["上一首","Previous","Previous Track"].contains(title)
        case .next: return ["下一首","Next","Next Track"].contains(title)
        case .seek: return false
        }
    }

    /// Only positively corroborated output + the app's state-specific Pause
    /// action create a playing pill. A generic Play action does not distinguish
    /// paused from stopped, so only retain a previously playing pill for the
    /// ordinary pause grace period. Never invent song metadata or timeline.
    static func track(output: Bool?, action: Toggle?, previous: SpatialMediaTrack?, now: TimeInterval) -> SpatialMediaTrack? {
        let playing: Bool
        switch (output, action) {
        case (true?, .pause?): playing = true
        case (_, .play?):
            guard let previous, previous.source == .qqMusic else { return nil }
            playing = false
        default: return nil
        }
        // Repeated audio/device/workspace notifications must not promote the
        // generic QQ source over another active player or extend pause grace.
        if let previous, previous.source == .qqMusic, previous.playing == playing { return previous }
        return SpatialMediaTrack(source: .qqMusic, title: SpatialMediaSource.qqMusic.title,
                                 artist: "", playing: playing, duration: nil, position: nil, updatedAt: now)
    }
}

enum SpatialQQMusicMenu {
    private static func copy(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        _ = AXUIElementSetMessagingTimeout(element, 0.10)
        return (copy(element,kAXChildrenAttribute) as? [AXUIElement] ?? [])
    }
    private static func text(_ element: AXUIElement, _ key: String) -> String {
        copy(element,key) as? String ?? ""
    }

    /// Never recurse into private or unrelated application data. Only the
    /// exact player PID's top-level playback-control menu is inspected.
    private static func resolve(pid: pid_t, command: SpatialMediaCommand) -> (AXUIElement, String)? {
        guard AXIsProcessTrusted(),
              let running = NSRunningApplication(processIdentifier:pid),
              !running.isTerminated, running.bundleIdentifier == SpatialMediaSource.qqMusic.bundleID,
              let identity = SpatialDockProcessIdentity.read(running) else { return nil }
        if case .seek = command { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.55
        let app = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(app,0.10)
        guard let raw = copy(app,kAXMenuBarAttribute),CFGetTypeID(raw) == AXUIElementGetTypeID() else {return nil}
        let bar = raw as! AXUIElement
        let menus = children(bar)
        guard menus.count <= 20 else { return nil }
        var controls: [AXUIElement] = []
        for menu in menus {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            _ = AXUIElementSetMessagingTimeout(menu,0.10)
            if ["播放控制","Playback Control","Playback"].contains(text(menu,kAXTitleAttribute)) { controls.append(menu) }
        }
        guard controls.count == 1, let control = controls.first,
              let inner = children(control).first, text(inner,kAXRoleAttribute) == kAXMenuRole else { return nil }
        let items = children(inner)
        guard items.count <= 24 else { return nil }
        var matches: [(AXUIElement,String)] = []
        for item in items {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            _ = AXUIElementSetMessagingTimeout(item,0.10)
            let title = text(item,kAXTitleAttribute)
            guard SpatialQQMusicPolicy.commandMatches(command,title:title),
                  text(item,kAXRoleAttribute) == kAXMenuItemRole,
                  (copy(item,kAXEnabledAttribute) as? NSNumber)?.boolValue == true else { continue }
            var actions: CFArray?
            guard AXUIElementCopyActionNames(item,&actions) == .success,
                  (actions as? [String])?.contains(kAXPressAction) == true else { continue }
            matches.append((item,title))
        }
        guard matches.count == 1, SpatialDockProcessIdentity.read(running) == identity else {return nil}
        return matches[0]
    }

    static func readToggle(pid:pid_t) -> SpatialQQMusicPolicy.Toggle? {
        resolve(pid:pid,command:.toggle).flatMap { SpatialQQMusicPolicy.toggle(for:$0.1) }
    }

    /// Only explicit UI commands invoke AXPress. No simulated global media
    /// keys, process launch, activation, permission prompts, or fake seek.
    static func perform(_ command: SpatialMediaCommand, pid:pid_t, expected:SpatialDockProcessIdentity) -> Bool {
        guard let (item,_) = resolve(pid:pid,command:command),
              let app = NSRunningApplication(processIdentifier:pid),
              SpatialDockProcessIdentity.read(app) == expected,
              app.bundleIdentifier == SpatialMediaSource.qqMusic.bundleID else { return false }
        return AXUIElementPerformAction(item,kAXPressAction as CFString) == .success
    }
}

/// Public CoreAudio process-property listener, not a process tap or recording.
/// All HAL reads/listener mutations happen on the existing utility media queue.
/// The system-list listener exists only while QQ Music is running; it lets us
/// attach to the process audio object on demand without a recurring timer.
final class SpatialQQMusicAudioMonitor: @unchecked Sendable {
    private let queue: DispatchQueue
    private var pid: pid_t?
    private var object: AudioObjectID = kAudioObjectUnknown
    private var listListener: AudioObjectPropertyListenerBlock?
    private var outputListener: AudioObjectPropertyListenerBlock?
    private var callback: (@Sendable (Bool?) -> Void)?
    private var lastOutput: Bool?
    private var hasOutput = false

    init(queue:DispatchQueue) { self.queue = queue }

    func start(pid:pid_t, callback:@escaping @Sendable (Bool?) -> Void) {
        queue.async { [self] in
            stopNow()
            self.pid=pid; self.callback=callback
            guard #available(macOS 14.2,*) else { publish(nil);return }
            let block:AudioObjectPropertyListenerBlock = { [weak self] _,_ in self?.bind() }
            var address=Self.listAddress
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&address,queue,block) == noErr {
                listListener=block
            }
            bind()
        }
    }

    func stop() { queue.async { [self] in stopNow() } }

    private static var listAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyProcessObjectList,
                                   mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    }
    private static var outputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:kAudioProcessPropertyIsRunningOutput,
                                   mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    }

    private func bind() {
        guard #available(macOS 14.2,*), var pid else { publish(nil);return }
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslatePIDToProcessObject,
                                               mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var current=AudioObjectID(kAudioObjectUnknown)
        var size=UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,UInt32(MemoryLayout<pid_t>.size),&pid,&size,&current) == noErr else {
            removeOutput();publish(nil);return
        }
        if current != object {
            removeOutput();object=current
            if object != kAudioObjectUnknown {
                var outputAddress=Self.outputAddress
                let block:AudioObjectPropertyListenerBlock = { [weak self] _,_ in self?.readOutput() }
                if AudioObjectAddPropertyListenerBlock(object,&outputAddress,queue,block) == noErr {
                    outputListener=block
                }
            }
        }
        readOutput()
    }

    private func readOutput() {
        guard pid != nil, object != kAudioObjectUnknown else { publish(nil);return }
        var output:UInt32=0
        var size=UInt32(MemoryLayout<UInt32>.size)
        var address=Self.outputAddress
        let status=AudioObjectGetPropertyData(object,&address,0,nil,&size,&output)
        publish(status == noErr ? output != 0 : nil)
    }

    private func publish(_ value:Bool?) {
        guard !hasOutput || value != lastOutput else { return }
        hasOutput=true;lastOutput=value;callback?(value)
    }

    private func removeOutput() {
        if let outputListener,object != kAudioObjectUnknown {
            var address=Self.outputAddress
            _ = AudioObjectRemovePropertyListenerBlock(object,&address,queue,outputListener)
        }
        outputListener=nil;object=kAudioObjectUnknown
    }

    private func stopNow() {
        callback=nil;pid=nil
        removeOutput()
        if let listListener {
            var address=Self.listAddress
            _ = AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&address,queue,listListener)
        }
        listListener=nil;lastOutput=nil;hasOutput=false
    }
}

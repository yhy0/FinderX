import AppKit
import ApplicationServices
import CoreAudio
import OSLog

/// QQ Music's native playback strip publishes a labelled accessibility value
/// even when the app's menu only lists the transport actions.
enum SpatialQQMusicPolicy {
    enum Toggle: Equatable, Sendable { case play, pause }

    struct Song: Equatable, Sendable {
        let title: String
        let artist: String
    }

    struct Playback: Equatable, Sendable {
        var action: Toggle?
        var song: Song?
    }

    static func toggle(for title: String) -> Toggle? {
        switch title.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "播放", "继续播放", "繼續播放", "开始播放", "Play", "Resume": return .play
        case "暂停", "暫停", "暂停播放", "暫停播放", "Pause": return .pause
        default: return nil
        }
    }

    /// Parse only a labelled song in the playback strip. The title itself can
    /// contain hyphens, colons, version tags and other punctuation.
    static func song(from label: String) -> Song? {
        guard label.utf8.count <= 4096 else { return nil }
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        for (name, singer) in [("歌曲名", "歌手名"), ("歌名", "歌手"), ("歌曲名称", "歌手名称"),
                               ("歌曲名稱", "歌手名稱"), ("歌曲", "歌手"), ("Song", "Artist"), ("Title", "Artist")] {
            guard text.hasPrefix(name), let colon = text.dropFirst(name.count).first, colon == ":" || colon == "：" else { continue }
            let payload = text.dropFirst(name.count + 1)
            // Match the whole field marker. "The Artist" and "歌手" can
            // themselves be part of the artist's name.
            guard let separator = [singer + "：", singer + ":"]
                .compactMap({ payload.range(of: $0, options: .backwards) })
                .max(by: { $0.lowerBound < $1.lowerBound }) else { continue }
            var title = payload[..<separator.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if title.hasSuffix("-") { title = title.dropLast().trimmingCharacters(in: .whitespacesAndNewlines) }
            let artist = payload[separator.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !title.contains("\n"), !artist.contains("\n") else { return nil }
            return Song(title: String(title.prefix(180)), artist: String(artist.prefix(120)))
        }
        return nil
    }

    static func isPlaybackStrip(role: String?, names: [String]) -> Bool {
        // Some QQ builds expose this native panel as a layout area/pane
        // instead of a group. Its exact playback-strip name is still required.
        guard role == kAXGroupRole || role == kAXToolbarRole ||
              role == "AXLayoutArea" || role == "AXPane" || role == "AXPanel" || role == "AXSplitGroup" else { return false }
        return names.contains(where: isPlaybackStripName)
    }

    static func isPlaybackStripName(_ name: String) -> Bool {
        ["播放控制栏", "播放控制欄", "播放控制工具栏", "播放控制工具欄", "Playback Controls", "Playback Bar"]
            .contains(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// QQ 11.11.1 can expose its exact named native playback pane with a
    /// nonstandard role. Permit that narrowly on the verified QQMianWindow,
    /// never on a web/list/outline/table content container or another window.
    static func isCompatiblePlaybackStrip(role: String?, names: [String], verifiedMain: Bool) -> Bool {
        if isPlaybackStrip(role: role, names: names) { return true }
        guard verifiedMain, names.contains(where: isPlaybackStripName) else { return false }
        let disallowed: Set<String> = ["AXWebArea", "AXList", "AXTable", "AXOutline", "AXScrollArea", "AXRow",
                                       "AXMenu", "AXMenuItem", "AXTextArea", "AXTextField", "AXButton", "AXStaticText",
                                       "AXBrowser", "AXWindow", "AXApplication"]
        return role.map { !disallowed.contains($0) } ?? true
    }

    /// Only called inside a verified native playback strip. A wrapper or a
    /// button can publish the same explicitly labelled song as static text.
    static func allowsSongLabel(role: String?) -> Bool {
        role == kAXStaticTextRole || role == kAXGroupRole || role == kAXButtonRole || role == kAXTextFieldRole
    }

    /// In the exact verified native playback strip, QQ can report both
    /// its text and transport buttons as AXUnknown. The explicit labelled
    /// song/artist and localized play/pause text are still required. Never
    /// descend into unknown children or accept content/list/web containers.
    static func allowsDirectPlaybackControl(role: String?) -> Bool {
        guard let role else { return true }
        return ["AXUnknown", "AXPanel", "AXPane", "AXGroup", "AXToolbar", "AXStaticText", "AXTextField", "AXButton", "AXText"].contains(role)
    }

    // QQ 11.12 exposes its current-play card inside the main window's web
    // shell. Its title and artist are two static text slots (the title may
    // have one wrapper), also published as one matching help string by their
    // immediate container.
    // Unlike a generic web result or playlist row, require all three fields.
    static func webSong(title: String, artist: String, help: String) -> Song? {
        guard title.utf8.count <= 1024, artist.utf8.count <= 1024, help.utf8.count <= 4096 else { return nil }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty,
              !title.contains("\n"), !artist.contains("\n"),
              help.trimmingCharacters(in: .whitespacesAndNewlines) == "\(title) - \(artist)" else { return nil }
        return Song(title: String(title.prefix(180)), artist: String(artist.prefix(120)))
    }

    static func webPlayback(songs: [Song], actions: [Toggle], hasNext: Bool, hasProgress: Bool) -> Playback? {
        guard songs.count == 1, actions.count == 1, hasNext, hasProgress else { return nil }
        return Playback(action: actions[0], song: songs[0])
    }

    static func webCardName(_ name: String) -> Bool {
        ["当前播放", "當前播放", "Now Playing"].contains(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func webProgressName(_ name: String) -> Bool {
        ["播放进度", "播放進度", "Playback Progress"].contains(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func webCardBounds(_ frame: CGRect, window: CGRect) -> Bool {
        guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite,
              window.width >= 300, window.height >= 240, frame.width >= 150,
              frame.height >= 60, frame.height <= min(200, window.height * 0.55) else { return false }
        // The compact current-play group lives in the bottom of the verified
        // QQ main window, not a song row at the top or in another window.
        return frame.minY >= window.maxY - 220 && frame.maxY <= window.maxY + 2 &&
               frame.maxY >= window.maxY - 120 && frame.minX >= window.minX - 2 && frame.maxX <= window.maxX + 2
    }

    static func webTraversalRole(_ role: String?) -> Bool {
        // Only geometry-bearing structural containers. Never descend into
        // lists, tables, outlines, lyrics, text, or interactive elements.
        ["AXGroup", "AXToolbar", "AXPane", "AXLayoutArea", "AXScrollArea", "AXWebArea"].contains(role ?? "")
    }

    static func allowsPlaybackWrapper(role: String?) -> Bool {
        role == kAXGroupRole || role == kAXToolbarRole
    }

    /// QQ places the playback strip at the edge of its main window. Look at
    /// the tail and head alternately; a busy content area must not consume the
    /// entire probe budget before the bottom controls are considered.
    /// The verified QQMianWindow build places its direct playback panel
    /// around two thirds through the native child list. Start near that
    /// region, then fall back to both edges. This is only a search order:
    /// no control is trusted without its role and exact label.
    static func playbackPanelOrder(count: Int, limit: Int) -> [Int] {
        guard count > 0, limit > 0 else { return [] }
        let center = min(count - 1, count * 2 / 3)
        let candidates = [center, center - 1, center + 1, center - 2, center + 2] +
            edgeOrder(count: count, limit: limit)
        var seen = Set<Int>()
        return Array(candidates.filter { (0..<count).contains($0) && seen.insert($0).inserted }.prefix(limit))
    }

    /// In the live native strip, song text is the fifth child and
    /// play/pause is the second. These indices are priorities only; labels
    /// and roles must still verify before they supply metadata or actions.
    static func playbackControlOrder(count: Int, limit: Int) -> [Int] {
        guard count > 0, limit > 0 else { return [] }
        var seen = Set<Int>()
        return Array(([4, 1] + Array(0..<min(count, limit)))
            .filter { (0..<count).contains($0) && seen.insert($0).inserted }.prefix(limit))
    }

    static func edgeOrder(count: Int, limit: Int) -> [Int] {
        guard count > 0, limit > 0 else { return [] }
        var result: [Int] = []
        var front = 0, back = count - 1
        while front <= back && result.count < limit {
            result.append(back); back -= 1
            if front <= back && result.count < limit { result.append(front); front += 1 }
        }
        return result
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

    static func track(output: Bool?, action: Toggle?, previous: SpatialMediaTrack?, now: TimeInterval,
                      song: Song? = nil, keepsPaused: Bool = false) -> SpatialMediaTrack? {
        let old = previous.flatMap { $0.source == .qqMusic ? $0 : nil }
        let playing: Bool
        switch action {
        case .pause where output == true || song != nil || old != nil:
            // The explicit pause button beside a real or previously verified
            // song is sufficient when CoreAudio is late or switches devices.
            // Without any existing track, don't invent an active player.
            playing = true
        case .play where old != nil || (keepsPaused && song != nil):
            playing = false
        case nil where old?.playing == true && output == true && song != nil:
            // The title can change before the transport is re-created. A
            // confirmed stream may update its metadata during that gap.
            playing = true
        default:
            return nil
        }
        let title = song?.title ?? old?.title ?? SpatialMediaSource.qqMusic.title
        let artist = song?.artist ?? old?.artist ?? ""
        if let old, old.playing == playing, old.title == title, old.artist == artist { return old }
        return SpatialMediaTrack(source: .qqMusic, title: title, artist: artist, playing: playing,
                                 duration: nil, position: nil, updatedAt: now)
    }

    /// AXPress may succeed before the new song is published. When a queue
    /// is paused the next ordinary probe is slow, so give accepted skips a
    /// bounded verification window rather than relying on playback polling.
    struct TrackChangeConfirmation {
        private var previous: Song?
        private var deadline: TimeInterval?

        mutating func accepted(previous: SpatialMediaTrack?, at now: TimeInterval) {
            self.previous = previous.map { Song(title: $0.title, artist: $0.artist) }
            deadline = now + 1
        }

        mutating func shouldRetry(song: Song?, at now: TimeInterval) -> Bool {
            guard let deadline else { return false }
            if now < deadline, song == nil || song == previous { return true }
            self.deadline = nil
            previous = nil
            return false
        }
    }

    /// Missing AX controls can mean a window rebuild, a device switch or a
    /// timeout. Only stop advancing the last track after sustained silence.
    struct Continuity {
        private var silentSince: TimeInterval?
        private var expected: (playing: Bool, until: TimeInterval)?

        /// AXPress can return while the playback strip still exposes the
        /// previous button. Allow a short verification window, then accept
        /// the player's actual state even if the command had no effect.
        mutating func accepted(_ action: Toggle, at now: TimeInterval) {
            expected = (action == .play, now + 0.5)
            silentSince = nil
        }

        func awaitingConfirmation(_ action: Toggle?, at now: TimeInterval) -> Bool {
            guard let expected, now < expected.until else { return false }
            return action.map { ($0 == .pause) != expected.playing } ?? true
        }

        mutating func resolve(_ playback: Playback, output: Bool?, previous: SpatialMediaTrack?,
                              now: TimeInterval, keepsPaused: Bool) -> SpatialMediaTrack? {
            if awaitingConfirmation(playback.action, at: now) { return previous }
            expected = nil
            if let track = SpatialQQMusicPolicy.track(output: output, action: playback.action, previous: previous,
                                                     now: now, song: playback.song, keepsPaused: keepsPaused) {
                silentSince = nil
                return track
            }
            guard let previous, previous.source == .qqMusic else { silentSince = nil; return nil }
            guard previous.playing, output != true else { silentSince = nil; return previous }
            let since = silentSince ?? now
            silentSince = since
            return now - since >= 3 ? previous.settingPlayback(false, at: now) : previous
        }
    }
}

/// QQ Music's accessibility play/pause label and MediaRemote playbackRate can
/// both keep reporting playback after the player has paused. The system Now
/// Playing transport state (MRNowPlayingRequest.localIsPlaying) does not.
/// When that feed identifies QQ Music itself and reports paused, a QQ track
/// that still claims to be playing is corrected to paused. A remote "playing"
/// report never promotes a QQ track, so the verified AX state stays in charge
/// of resuming.
enum SpatialQQRemotePlaybackPolicy {
    static func reconcile(_ track: SpatialMediaTrack?, remotePlaying: Bool?) -> SpatialMediaTrack? {
        guard let track, track.source == .qqMusic, track.playing, remotePlaying == false else { return track }
        return track.settingPlayback(false, at: track.updatedAt)
    }
}

/// All AX reads and listener changes are confined to the QQ serial queue.
/// Inspect explicitly named native playback strips, or the exact verified
/// main window's bottom current-play web card. Never read playlist/library
/// text or other applications' window contents.
final class SpatialQQMusicControls: @unchecked Sendable {
    private var toggle: AXUIElement?
    private var label: AXUIElement?
    private var observer: AXObserver?
    private var pid: pid_t?
    private var strip: AXUIElement?
    private var nativeWindow: AXUIElement?
    private var webCard: AXUIElement?
    private var webWindow: AXUIElement?
    private var observedControls: [AXUIElement] = []
    private var lastStripProbe: TimeInterval = -.infinity
    private var lastDiscovery: TimeInterval = -.infinity
    private var lastDiagnostic: String?
    private static let qaEnabled = CommandLine.arguments.contains("--finderx-qq-metadata-qa")
    private static let qaLogger = Logger(subsystem: "com.local.FinderX", category: "QQMetadataQA")

    private func diagnostic(_ message: String) {
        guard Self.qaEnabled, lastDiagnostic != message else { return }
        lastDiagnostic = message
        Self.qaLogger.notice("\(message, privacy: .public)")
    }

    private static func prepare(_ element: AXUIElement, deadline: TimeInterval) -> Bool {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return false }
        AXUIElementSetMessagingTimeout(element, Float(min(remaining, 0.12)))
        return true
    }

    private static func attribute(_ element: AXUIElement, _ key: String, deadline: TimeInterval) -> CFTypeRef? {
        guard prepare(element, deadline: deadline) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    static func attributeText(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let text = value as? NSAttributedString { return text.string }
        return nil
    }

    private static func text(_ element: AXUIElement, _ key: String, deadline: TimeInterval) -> String? {
        attributeText(attribute(element, key, deadline: deadline))
    }

    private static let names = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXHelpAttribute]

    private static func first<Value>(_ element: AXUIElement, keys: [String] = names,
                                     deadline: TimeInterval, parse: (String) -> Value?) -> Value? {
        // Do not use AXUIElementCopyMultipleAttributeValues here. QQ can
        // return incomplete batched attributes without an error.
        for key in keys {
            if let value = text(element, key, deadline: deadline), let result = parse(value) { return result }
        }
        return nil
    }

    private func current(pid: pid_t) -> SpatialQQMusicPolicy.Playback? {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.32
        guard let label, let strip, let nativeWindow,
              Self.elements(nativeWindow, deadline: deadline).prefix(40).contains(where: { CFEqual(strip, $0) }),
              let song = Self.first(label, deadline: deadline, parse: SpatialQQMusicPolicy.song) else { return nil }
        let action = toggle.flatMap { Self.first($0, deadline: deadline, parse: SpatialQQMusicPolicy.toggle) } ?? SpatialQQMusicMenu.readToggle(pid: pid)
        return .init(action: action, song: song)
    }

    private func probeStrip(_ group: AXUIElement, pid: pid_t, deadline: TimeInterval) -> (SpatialQQMusicPolicy.Playback?, Int) {
        let controls = Self.attribute(group, kAXChildrenAttribute, deadline: deadline) as? [AXUIElement] ?? []
        var pending = SpatialQQMusicPolicy.playbackControlOrder(count: controls.count, limit: 28).map { (controls[$0], 0) }
        var cursor = 0
        var song: SpatialQQMusicPolicy.Song?
        var action: SpatialQQMusicPolicy.Toggle?
        var labelElement: AXUIElement?
        var toggleElement: AXUIElement?
        // Direct controls before descendants. Only descend into structural
        // wrappers in this exact, named playback strip; never lists/web.
        while cursor < pending.count, cursor < 36, ProcessInfo.processInfo.systemUptime < deadline {
            let (control, depth) = pending[cursor]; cursor += 1
            let role = Self.text(control, kAXRoleAttribute, deadline: deadline)
            let exactDirect = depth == 0 && SpatialQQMusicPolicy.allowsDirectPlaybackControl(role: role)
            if labelElement == nil, SpatialQQMusicPolicy.allowsSongLabel(role: role) || exactDirect,
               let parsed = Self.first(control, deadline: deadline, parse: SpatialQQMusicPolicy.song) {
                song = parsed; labelElement = control
            }
            if toggleElement == nil, role == kAXButtonRole || exactDirect,
               let parsed = Self.first(control, deadline: deadline, parse: SpatialQQMusicPolicy.toggle) {
                action = parsed; toggleElement = control
            }
            // A confirmed title is enough; avoid exhausting the budget to
            // find transport. Its exact state can come from the native menu.
            if labelElement != nil && (toggleElement != nil || cursor >= 2) { break }
            if depth < 2, SpatialQQMusicPolicy.allowsPlaybackWrapper(role: role), pending.count < 36,
               let nested = Self.attribute(control, kAXChildrenAttribute, deadline: deadline) as? [AXUIElement] {
                pending.append(contentsOf: nested.prefix(min(10, 36 - pending.count)).map { ($0, depth + 1) })
            }
        }
        guard let labelElement, let song else {
            if let toggleElement { toggle = toggleElement }
            return (action.map { .init(action: $0) }, controls.count)
        }
        label = labelElement
        if let toggleElement { toggle = toggleElement }
        webCard = nil; webWindow = nil
        // Cache the label independently from the menu or native pause button.
        observeIfChanged(pid: pid, controls: [labelElement] + (toggle.map { [$0] } ?? []))
        return (.init(action: action ?? SpatialQQMusicMenu.readToggle(pid: pid), song: song), controls.count)
    }

    private static func frame(_ element: AXUIElement, deadline: TimeInterval) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute, deadline: deadline),
              CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, kAXSizeAttribute, deadline: deadline),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        let result = CGRect(origin: point, size: dimensions)
        return result.isNull || result.isInfinite ? nil : result
    }

    private static func elements(_ element: AXUIElement, deadline: TimeInterval) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute, deadline: deadline) as? [AXUIElement] ?? []
    }

    private struct WebObservation {
        let playback: SpatialQQMusicPolicy.Playback
        let controls: [AXUIElement]
    }

    private static func webTextLeaf(_ element: AXUIElement, deadline: TimeInterval) -> AXUIElement? {
        let role = text(element, kAXRoleAttribute, deadline: deadline)
        if role == kAXStaticTextRole { return element }
        // QQ wraps its scrolling title in a single group. Permit exactly
        // one static-text child; never flatten arbitrary groups or text.
        guard role == kAXGroupRole else { return nil }
        let children = elements(element, deadline: deadline)
        guard children.count == 1, text(children[0], kAXRoleAttribute, deadline: deadline) == kAXStaticTextRole else { return nil }
        return children[0]
    }

    private static func inspectWebCard(_ card: AXUIElement, window: CGRect,
                                       deadline: TimeInterval) -> WebObservation? {
        guard text(card, kAXRoleAttribute, deadline: deadline) == kAXGroupRole,
              let bounds = frame(card, deadline: deadline),
              SpatialQQMusicPolicy.webCardBounds(bounds, window: window),
              first(card, deadline: deadline, parse: { SpatialQQMusicPolicy.webCardName($0) ? true : nil }) == true else { return nil }
        let children = elements(card, deadline: deadline)
        guard (4...16).contains(children.count) else { return nil }
        var metadata: [(SpatialQQMusicPolicy.Song, [AXUIElement])] = []
        var actions: [(SpatialQQMusicPolicy.Toggle, AXUIElement)] = []
        var foundNext = false, foundProgress = false
        for child in children {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            let role = text(child, kAXRoleAttribute, deadline: deadline)
            if role == kAXButtonRole {
                if let action = first(child, deadline: deadline, parse: SpatialQQMusicPolicy.toggle) { actions.append((action, child)) }
                if first(child, deadline: deadline, parse: { SpatialQQMusicPolicy.commandMatches(.next, title: $0) ? true : nil }) == true { foundNext = true }
            } else if role == kAXGroupRole {
                let nested = elements(child, deadline: deadline)
                if first(child, deadline: deadline, parse: { SpatialQQMusicPolicy.webProgressName($0) ? true : nil }) == true {
                    foundProgress = nested.prefix(5).contains { text($0, kAXRoleAttribute, deadline: deadline) == kAXSliderRole }
                    continue
                }
                // Only inspect a two-slot container in this already named
                // card. A nearby recommended song never supplies metadata.
                guard let help = text(child, kAXHelpAttribute, deadline: deadline), !help.isEmpty,
                      nested.count == 2,
                      let titleElement = webTextLeaf(nested[0], deadline: deadline),
                      let artistElement = webTextLeaf(nested[1], deadline: deadline),
                      let title = text(titleElement, kAXValueAttribute, deadline: deadline),
                      let artist = text(artistElement, kAXValueAttribute, deadline: deadline),
                      let song = SpatialQQMusicPolicy.webSong(title: title, artist: artist, help: help) else { continue }
                metadata.append((song, [titleElement, artistElement]))
            }
        }
        guard let playback = SpatialQQMusicPolicy.webPlayback(songs: metadata.map { $0.0 }, actions: actions.map { $0.0 },
                                                              hasNext: foundNext, hasProgress: foundProgress) else { return nil }
        return WebObservation(playback: playback, controls: metadata[0].1 + [actions[0].1])
    }

    private func rememberWebCard(_ card: AXUIElement, window: AXUIElement, observation: WebObservation, pid: pid_t) -> SpatialQQMusicPolicy.Playback {
        webCard = card; webWindow = window
        strip = nil; nativeWindow = nil; label = nil; toggle = nil
        observeIfChanged(pid: pid, controls: observation.controls)
        diagnostic("trust=true exactWebCard=true song=true toggle=true")
        // Web controls supply only metadata/state. Explicit user transport
        // remains on the existing verified native menu action path.
        return observation.playback
    }

    private static func isCurrentWebWindow(_ window: AXUIElement, pid: pid_t, deadline: TimeInterval) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        if let raw = attribute(app, kAXMainWindowAttribute, deadline: deadline),
           CFGetTypeID(raw) == AXUIElementGetTypeID() { return CFEqual(window, raw) }
        // A hidden or background player may not have a main-window result.
        // Still require the same verified window to be enumerated, never a
        // detached handle retained from an earlier page or window generation.
        let windows = attribute(app, kAXWindowsAttribute, deadline: deadline) as? [AXUIElement] ?? []
        return windows.prefix(12).contains { CFEqual(window, $0) }
    }

    private func readWebCard(window: AXUIElement, pid: pid_t) -> SpatialQQMusicPolicy.Playback? {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65
        guard Self.text(window, kAXIdentifierAttribute, deadline: deadline) == "QQMianWindow",
              let bounds = Self.frame(window, deadline: deadline) else { return nil }
        // Only explore bounded structural containers touching the bottom of
        // the main window. We deliberately skip playlist/list/outline/table
        // subtrees and never inspect arbitrary text labels. A web-area path
        // must actually be observed before accepting the current-play card.
        var queue = Self.elements(window, deadline: deadline).prefix(24).map { ($0, 1, false) }
        var cursor = 0
        var matches: [(AXUIElement, WebObservation)] = []
        while cursor < queue.count, cursor < 90, ProcessInfo.processInfo.systemUptime < deadline {
            let (node, depth, inWeb) = queue[cursor]; cursor += 1
            let role = Self.text(node, kAXRoleAttribute, deadline: deadline)
            guard SpatialQQMusicPolicy.webTraversalRole(role),
                  !(role == "AXScrollArea" && (depth == 1 || inWeb)),
                  let frame = Self.frame(node, deadline: deadline),
                  frame.maxY >= bounds.maxY - 220, frame.minY <= bounds.maxY else { continue }
            let webPath = inWeb || role == "AXWebArea"
            if webPath, role == kAXGroupRole, SpatialQQMusicPolicy.webCardBounds(frame, window: bounds),
               let observation = Self.inspectWebCard(node, window: bounds, deadline: deadline) {
                matches.append((node, observation))
                if matches.count > 1 { return nil }
                continue
            }
            if depth < 10, queue.count < 90 {
                let children = Self.elements(node, deadline: deadline)
                queue.append(contentsOf: children.prefix(min(24, 90 - queue.count)).map { ($0, depth + 1, webPath) })
            }
        }
        guard matches.count == 1, cursor == queue.count else { return nil }
        return rememberWebCard(matches[0].0, window: window, observation: matches[0].1, pid: pid)
    }

    func read(pid: pid_t) -> SpatialQQMusicPolicy.Playback {
        guard AXIsProcessTrusted() else {
            reset(); diagnostic("trust=false windows=0 strip=false song=false")
            return .init()
        }
        if self.pid != pid { reset(); self.pid = pid }
        if let value = current(pid: pid) { return value }
        if let webCard, let webWindow {
            let deadline = ProcessInfo.processInfo.systemUptime + 0.35
            if Self.isCurrentWebWindow(webWindow, pid: pid, deadline: deadline),
               Self.text(webWindow, kAXIdentifierAttribute, deadline: deadline) == "QQMianWindow",
               let bounds = Self.frame(webWindow, deadline: deadline),
               let observation = Self.inspectWebCard(webCard, window: bounds, deadline: deadline) {
                return rememberWebCard(webCard, window: webWindow, observation: observation, pid: pid)
            }
            self.webCard = nil; self.webWindow = nil
        }
        label = nil
        let now = ProcessInfo.processInfo.systemUptime
        var cachedAction: SpatialQQMusicPolicy.Toggle?
        // Retry a still-existing native strip without resetting the deadline
        // for a full rediscovery. Otherwise an empty strip could indefinitely
        // starve detection of a replacement native/web card.
        if let strip, now - lastStripProbe >= 1.2 {
            lastStripProbe = now
            if let nativeWindow, Self.elements(nativeWindow, deadline: now + 0.14).prefix(40).contains(where: { CFEqual(strip, $0) }) {
                let (value, count) = probeStrip(strip, pid: pid, deadline: now + 0.50)
                diagnostic("trust=true cachedStrip=true children=\(count) song=\(value?.song != nil) toggle=\(value?.action != nil)")
                if let value, value.song != nil { return value }
                cachedAction = value?.action
                if count == 0 { self.strip = nil; self.nativeWindow = nil; self.toggle = nil }
            } else {
                // The previous strip can briefly remain readable after a
                // layout rebuild. It is no longer a verified direct child.
                self.strip = nil; self.nativeWindow = nil; self.toggle = nil
            }
        }
        guard now - lastDiscovery >= 3 else { return .init(action: cachedAction ?? SpatialQQMusicMenu.readToggle(pid: pid)) }
        lastDiscovery = now
        let app = AXUIElementCreateApplication(pid)
        let deadline = now + 1.10
        var fallbackAction: SpatialQQMusicPolicy.Toggle?
        let windows = Self.attribute(app, kAXWindowsAttribute, deadline: deadline) as? [AXUIElement] ?? []
        var scanWindows: [AXUIElement] = []
        if let raw = Self.attribute(app, kAXMainWindowAttribute, deadline: deadline),
           CFGetTypeID(raw) == AXUIElementGetTypeID() { scanWindows.append(raw as! AXUIElement) }
        // The live QQ 11.11.1 client exposes its native main window under
        // exactly this (misspelled) AXIdentifier. Find it among a bounded
        // set of window handles without reading their contents or titles.
        let identifierDeadline = min(deadline, now + 0.50)
        var identifiedMain = scanWindows.first.map {
            Self.text($0, kAXIdentifierAttribute, deadline: identifierDeadline) == "QQMianWindow"
        } ?? false
        for window in windows.prefix(12) {
            guard !identifiedMain, ProcessInfo.processInfo.systemUptime < identifierDeadline else { break }
            if Self.text(window, kAXIdentifierAttribute, deadline: identifierDeadline) == "QQMianWindow" {
                scanWindows.removeAll { CFEqual($0, window) }
                scanWindows.insert(window, at: 0)
                identifiedMain = true
                break
            }
        }
        for window in windows.prefix(12) where !scanWindows.contains(where: { CFEqual($0, window) }) { scanWindows.append(window) }
        var largestChildren = 0
        var named = false
        var lastRole = "none"
        var stripChildren = 0
        defer {
            diagnostic("trust=true windows=\(windows.count) identifiedMain=\(identifiedMain) directChildren=\(largestChildren) namedStrip=\(named) role=\(lastRole) stripChildren=\(stripChildren) exactWebCard=\(webCard != nil) song=\(label != nil || webCard != nil) toggle=\(toggle != nil || webCard != nil)")
        }
        // Resolve the known panel name before asking for its role. This is
        // cheaper and avoids dropping a real name due to a batched role read.
        for window in scanWindows.prefix(12) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            let exactQQMain = identifiedMain && scanWindows.first.map { CFEqual($0, window) } == true
            let children = Self.attribute(window, kAXChildrenAttribute, deadline: deadline) as? [AXUIElement] ?? []
            largestChildren = max(largestChildren, children.count)
            for index in SpatialQQMusicPolicy.playbackPanelOrder(count: children.count, limit: 32) {
                guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                let group = children[index]
                guard let name = Self.first(group, keys: [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXHelpAttribute],
                                            deadline: deadline, parse: { SpatialQQMusicPolicy.isPlaybackStripName($0) ? $0 : nil }) else { continue }
                named = true
                let role = Self.text(group, kAXRoleAttribute, deadline: deadline)
                // Log only a short system-style role identifier, never a
                // user-provided accessibility label or song metadata.
                if let role, role.count <= 48, role.range(of: "^AX[A-Za-z]+$", options: .regularExpression) != nil {
                    lastRole = role
                } else { lastRole = role == nil ? "unavailable" : "other" }
                guard SpatialQQMusicPolicy.isCompatiblePlaybackStrip(role: role, names: [name], verifiedMain: exactQQMain) else { continue }
                strip = group; nativeWindow = window
                let (value, count) = probeStrip(group, pid: pid, deadline: deadline)
                stripChildren = count
                if let value { fallbackAction = value.action ?? fallbackAction }
                if let value, value.song != nil { return value }
            }
        }
        if identifiedMain, let verified = scanWindows.first, let web = readWebCard(window: verified, pid: pid) { return web }
        return .init(action: fallbackAction ?? cachedAction ?? SpatialQQMusicMenu.readToggle(pid: pid))
    }

    private func observeIfChanged(pid: pid_t, controls: [AXUIElement]) {
        if observer != nil, observedControls.count == controls.count,
           zip(observedControls, controls).allSatisfy({ CFEqual($0.0, $0.1) }) { return }
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        observedControls = []
        observe(pid: pid, controls: controls)
    }

    private func observe(pid: pid_t, controls: [AXUIElement]) {
        var observer: AXObserver?
        guard AXObserverCreate(pid, { _, element, _, _ in
            var source: pid_t = 0
            guard AXUIElementGetPid(element, &source) == .success else { return }
            DispatchQueue.main.async { [source] in SpatialDockMediaService.shared.qqControlChanged(pid: source) }
        }, &observer) == .success, let observer else { return }
        var listening = false
        for element in controls {
            for name in [kAXValueChangedNotification, kAXTitleChangedNotification, kAXUIElementDestroyedNotification] {
                if AXObserverAddNotification(observer, element, name as CFString, nil) == .success { listening = true }
            }
        }
        guard listening else { return }
        self.observer = observer
        observedControls = controls
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func reset() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        toggle = nil
        label = nil
        strip = nil; nativeWindow = nil
        webCard = nil; webWindow = nil
        observedControls = []
        lastStripProbe = -.infinity
        lastDiscovery = -.infinity
        pid = nil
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

    /// Exercise the same target resolution as transport without issuing it.
    static func isCommandAvailable(_ command: SpatialMediaCommand, pid: pid_t) -> Bool {
        resolve(pid: pid, command: command) != nil
    }

    /// Only explicit UI commands invoke AXPress. No simulated global media
    /// keys, process launch, activation, permission prompts, or fake seek.
    static func perform(_ command: SpatialMediaCommand, pid:pid_t, expected:SpatialDockProcessIdentity)
        -> (success: Bool, toggle: SpatialQQMusicPolicy.Toggle?) {
        guard let (item, title) = resolve(pid:pid,command:command),
              let app = NSRunningApplication(processIdentifier:pid),
              SpatialDockProcessIdentity.read(app) == expected,
              app.bundleIdentifier == SpatialMediaSource.qqMusic.bundleID,
              AXUIElementPerformAction(item,kAXPressAction as CFString) == .success else { return (false, nil) }
        return (true, SpatialQQMusicPolicy.toggle(for: title))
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

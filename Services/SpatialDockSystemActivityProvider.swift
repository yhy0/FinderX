import AppKit
import EventKit
import Foundation

/// Pressure is an exception, not another dashboard. Each metric independently
/// confirms a sustained abnormal value and has a longer clear dwell.
struct SpatialDockPressurePolicy {
    enum Signal: Equatable {
        case cpu, memoryWarning, memoryCritical, thermalSerious, thermalCritical

        var detail: String {
            switch self {
            case .cpu: return L("CPU 持续高负载", "Sustained high CPU")
            case .memoryWarning: return L("内存压力偏高", "Elevated memory pressure")
            case .memoryCritical: return L("内存压力严重", "Critical memory pressure")
            case .thermalSerious: return L("散热压力较大", "High thermal pressure")
            case .thermalCritical: return L("散热压力严重", "Critical thermal pressure")
            }
        }
        var shortLabel: String {
            switch self {
            case .cpu: return L("CPU 繁忙", "High CPU")
            case .memoryWarning: return L("内存紧张", "High RAM")
            case .memoryCritical: return L("内存告急", "Low RAM")
            case .thermalSerious: return L("温度偏高", "High temp")
            case .thermalCritical: return L("温度过高", "Too hot")
            }
        }
        var symbol: String {
            switch self {
            case .cpu: return "cpu"
            case .memoryWarning, .memoryCritical: return "memorychip"
            case .thermalSerious, .thermalCritical: return "thermometer.high"
            }
        }
        var urgent: Bool { self == .memoryCritical || self == .thermalCritical }
    }

    private struct Dwell {
        var active = false
        var enteredAt: TimeInterval?
        var clearedAt: TimeInterval?

        mutating func update(enter: Bool, clear: Bool, at now: TimeInterval,
                             entryDelay: TimeInterval, clearDelay: TimeInterval = 8) {
            if active {
                guard clear else { clearedAt = nil; return }
                if clearedAt == nil { clearedAt = now }
                if now - (clearedAt ?? now) >= clearDelay {
                    active = false
                    enteredAt = nil
                    clearedAt = nil
                }
            } else {
                guard enter else { enteredAt = nil; return }
                if enteredAt == nil { enteredAt = now }
                if now - (enteredAt ?? now) >= entryDelay {
                    active = true
                    enteredAt = nil
                    clearedAt = nil
                }
            }
        }
    }

    private var cpu = Dwell()
    private var memoryWarning = Dwell()
    private var memoryCritical = Dwell()
    private var thermalSerious = Dwell()
    private var thermalCritical = Dwell()
    private var lastSample: TimeInterval?

    mutating func ingest(_ sample: SystemPressureSample, at now: TimeInterval) -> Signal? {
        // A sleep/lock/pause or clock discontinuity cannot count as sustained
        // pressure. Require new consecutive measurements after returning.
        if let previous = lastSample, now <= previous || now - previous > 8 {
            self = Self()
        }
        lastSample = now
        if sample.cpuAvailable {
            cpu.update(enter: sample.cpuPercent >= 92, clear: sample.cpuPercent <= 78, at: now, entryDelay: 12)
        } else {
            // No measurement is not idle or a continuing high-CPU dwell.
            cpu = Dwell()
        }
        memoryWarning.update(enter: sample.memoryPressure != .normal,
                             clear: sample.memoryPressure == .normal,
                             at: now, entryDelay: 8)
        memoryCritical.update(enter: sample.memoryPressure == .critical,
                              clear: sample.memoryPressure != .critical,
                              at: now, entryDelay: 4)
        let overheated = sample.thermalState == .serious || sample.thermalState == .critical
        thermalSerious.update(enter: overheated, clear: !overheated, at: now, entryDelay: 6)
        thermalCritical.update(enter: sample.thermalState == .critical,
                               clear: sample.thermalState != .critical, at: now, entryDelay: 2)
        if thermalCritical.active { return .thermalCritical }
        if memoryCritical.active { return .memoryCritical }
        if thermalSerious.active { return .thermalSerious }
        if memoryWarning.active { return .memoryWarning }
        if cpu.active { return .cpu }
        return nil
    }
}

/// Bounded recent real CPU observations, on the existing shared sampler.
struct SpatialDockPressureTrend {
    static let capacity = 8
    private(set) var samples: [Double] = []
    private var lastSample: TimeInterval?

    mutating func ingest(cpu: Double, at now: TimeInterval) {
        if let lastSample, now <= lastSample || now-lastSample > 8 { samples.removeAll() }
        lastSample = now
        guard cpu.isFinite else { samples.removeAll(); return }
        samples.append(min(100,max(0,cpu)).rounded()/100)
        if samples.count > Self.capacity { samples.removeFirst(samples.count-Self.capacity) }
    }
}

/// Live pressure is still an alert only after the dwell policy confirms it.
/// A pinned slot also shows each real lightweight sample during normal load;
/// never invent numeric RAM/temperature readings from categorical OS pressure.
enum SpatialDockPressurePresentation {
    static func snapshot(_ sample: SystemPressureSample, signal: SpatialDockPressurePolicy.Signal?,
                         trend: [Double] = []) -> SpatialDockActivitySnapshot {
        let usage = SpatialDockResourceUsage(cpu: sample.cpuAvailable ? sample.cpuPercent : nil,
                                             memory: sample.memoryPercent, gpu: sample.gpuPercent,
                                             memoryPressure: sample.memoryPressure)
        let memory: String
        switch sample.memoryPressure {
        case .normal: memory = L("内存正常", "RAM OK")
        case .warning: memory = L("内存偏高", "RAM High")
        case .critical: memory = L("内存严重", "RAM Crit")
        }
        let thermal: String
        switch sample.thermalState {
        case .nominal: thermal = L("散热正常", "Heat OK")
        case .fair: thermal = L("散热偏高", "Warm")
        case .serious: thermal = L("散热较高", "Hot")
        case .critical: thermal = L("严重过热", "Hot!")
        @unknown default: thermal = L("散热未知", "Heat —")
        }
        let detail = ([usage.accessibilitySummary, memory, thermal] + (signal.map { [$0.detail] } ?? [])).joined(separator: " · ")
        return .init(kind: .pressure, title: SpatialDockActivityKind.pressure.title,
                     detail: detail, symbol: signal?.symbol ?? SpatialDockActivityKind.pressure.symbol,
                     active: signal != nil, urgency: signal?.urgent == true, pressureTrend: trend,
                     resourceUsage: usage)
    }
}

/// The calendar projection deliberately contains only event times. No event
/// names, attendees, notes, calendars, locations, URLs or identifiers enter
/// the Dock or logs; countdown text is safe on shared screens.
struct SpatialDockCalendarTiming: Equatable, Sendable {
    let start: Date
    let end: Date
}

/// In-memory-only upcoming meeting snapshot for the transient top Dynamic Island HUD.
/// Never written to logs or persisted; never exposed to the Dock projection.
struct SpatialDockUpcomingMeeting: Equatable, Sendable {
    let key: String
    let title: String
    let start: Date
    let meetingURL: URL?
}

enum MeetingLinkExtractor {
    private static let meetingHosts: [String] = [
        "zoom.us", "zoomgov.com",
        "meet.google.com",
        "teams.microsoft.com", "teams.live.com",
        "webex.com",
        "vc.feishu.cn", "vc.larksuite.com",
        "meeting.tencent.com", "voovmeeting.com",
        "meeting.dingtalk.com",
        "facetime.apple.com"
    ]

    static func extract(url: URL?, location: String?, notes: String?) -> URL? {
        if let url, isMeetingURL(url) { return url }
        for text in [location, notes].compactMap({ $0 }) where !text.isEmpty {
            if let found = firstMeetingURL(in: text) { return found }
        }
        return nil
    }

    private static func isMeetingURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" || scheme == "zoommtg",
              let host = url.host?.lowercased() else { return false }
        return meetingHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static let detectorLock = NSLock()
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func firstMeetingURL(in text: String) -> URL? {
        guard let detector = linkDetector else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches: [NSTextCheckingResult] = detectorLock.withLock {
            detector.matches(in: text, options: [], range: range)
        }
        for match in matches {
            if let url = match.url, isMeetingURL(url) { return url }
        }
        return nil
    }
}

enum SpatialDockUpcomingMeetingPolicy {
    static let reminderWindow: TimeInterval = 300
    static let notifiedRetentionPastStart: TimeInterval = 600
    // Bound both in-memory lists. The usual 2s delivery cadence cannot fill
    // this ledger within the 15-minute eligibility/retention lifetime.
    static let maxNotifiedEntries = 512
    static let maxCandidatesPerPriority = 256

    /// Bound each priority independently: a dense calendar of plain entries
    /// must not exclude all joinable meetings before the reminder policy runs.
    static func boundedCandidates(_ meetings: [SpatialDockUpcomingMeeting]) -> [SpatialDockUpcomingMeeting] {
        let ordered = meetings.sorted(by: startsBefore)
        return Array(ordered.lazy.filter { $0.meetingURL != nil }.prefix(maxCandidatesPerPriority))
            + Array(ordered.lazy.filter { $0.meetingURL == nil }.prefix(maxCandidatesPerPriority))
    }

    private static func startsBefore(_ lhs: SpatialDockUpcomingMeeting,
                                     _ rhs: SpatialDockUpcomingMeeting) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        return lhs.key < rhs.key
    }

    /// Mark a reminder delivered only after its presentation is accepted.
    /// A busy/hovered HUD rejects the candidate without losing it; the next
    /// normal tick retries the still-eligible candidate. Never evict a live
    /// ledger entry under pressure, since doing so can re-notify that meeting.
    static func nextReminder(from meetings: [SpatialDockUpcomingMeeting],
                             now: Date,
                             notified: inout [String: Date],
                             present: (SpatialDockUpcomingMeeting) -> Bool = { _ in true }) -> SpatialDockUpcomingMeeting? {
        let cutoff = now.addingTimeInterval(-notifiedRetentionPastStart)
        notified = notified.filter { $0.value >= cutoff }
        // If an unusually dense calendar fills the ledger, wait for natural
        // expiry instead of losing the duplicate protection for active events.
        guard notified.count < maxNotifiedEntries else { return nil }
        let eligible = meetings.filter { meeting in
            let remaining = meeting.start.timeIntervalSince(now)
            return remaining > 0 && remaining <= reminderWindow && notified[meeting.key] == nil
        }
        guard let chosen = eligible.filter({ $0.meetingURL != nil }).min(by: startsBefore)
                ?? eligible.min(by: startsBefore),
              present(chosen) else { return nil }
        notified[chosen.key] = chosen.start
        return chosen
    }
}

struct SpatialDockCalendarPolicy {
    static let horizon: TimeInterval = 15 * 60
    enum Refresh: Sendable { case wait, validate, query }
    static func refresh(at uptime: TimeInterval, last: TimeInterval?, dirty: Bool, hasTimings: Bool) -> Refresh {
        guard let last, uptime - last < (dirty ? 2 : 60) else { return .query }
        return hasTimings ? .validate : .wait
    }
    enum Presentation: Equatable {
        case upcoming(minutes: Int)
        case underway

        var detail: String {
            switch self {
            case .upcoming(let minutes):
                return minutes <= 1 ? L("即将开始", "Starting soon")
                    : L("\(minutes) 分钟后", "In \(minutes) min")
            case .underway: return L("日程进行中", "In progress")
            }
        }
        var urgent: Bool {
            if case .upcoming(let minutes) = self { return minutes <= 1 }
            return false
        }
    }

    static func select(_ events: [SpatialDockCalendarTiming], now: Date) -> Presentation? {
        let available = events.filter { $0.end > now && $0.end > $0.start }
        if let next = available.filter({ $0.start >= now &&
                                      $0.start.timeIntervalSince(now) <= horizon })
            .min(by: { $0.start < $1.start }) {
            return .upcoming(minutes: max(1, Int(ceil(next.start.timeIntervalSince(now) / 60))))
        }
        if available.contains(where: { $0.start < now }) { return .underway }
        return nil
    }
}

/// Date-only information is local clock data, not EventKit data. Keep it
/// visible on the pinned capsule while retaining privacy-safe event timing.
enum SpatialDockCalendarPresentation {
    static func snapshot(now: Date, event: SpatialDockCalendarPolicy.Presentation?,
                         calendar: Calendar = .autoupdatingCurrent,
                         language: AppLanguage = AppSettings.shared.language) -> SpatialDockActivitySnapshot {
        let parts = calendar.dateComponents([.month,.day,.weekday],from:now)
        let month = parts.month ?? 1, day = parts.day ?? 1
        let weekdayIndex = max(0,min(6,(parts.weekday ?? 1)-1))
        let chinese = language == .zhHans
        let months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
        let weekdays = chinese ? ["周日","周一","周二","周三","周四","周五","周六"]
                               : ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]
        let dateLabel = chinese ? "\(month)月\(day)日"
            : ((1...12).contains(month) ? "\(months[month-1]) \(day)" : "\(month)/\(day)")
        let weekday = weekdays[weekdayIndex]
        let compactStatus: String?
        let expandedStatus: String
        switch event {
        case .upcoming(let minutes):
            if minutes <= 1 {
                compactStatus = chinese ? "即将" : "Soon"
                expandedStatus = chinese ? "即将开始" : "Starting soon"
            } else {
                compactStatus = chinese ? "\(minutes)分钟" : "\(minutes)m"
                expandedStatus = chinese ? "\(minutes) 分钟后" : "In \(minutes) min"
            }
        case .underway:
            compactStatus = chinese ? "进行中" : "Now"
            expandedStatus = chinese ? "日程进行中" : "In progress"
        case nil:
            compactStatus = nil
            expandedStatus = chinese ? "点击打开日历" : "Open Calendar"
        }
        let separator = chinese ? "·" : " · "
        return .init(kind:.calendar,title:dateLabel+separator+weekday,detail:expandedStatus,
                     symbol:event == nil ? "calendar" : "calendar.badge.clock",
                     active:event != nil,urgency:event?.urgent == true,shortLabel:dateLabel,
                     compactDetail:compactStatus.map { weekday+separator+$0 } ?? weekday)
    }
}

/// EventKit is confined to one utility queue; there is no calendar polling
/// timer. The provider refreshes on EKEventStoreChanged and at most once per
/// minute on the existing shared telemetry tick.
private final class SpatialDockCalendarWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.spatialDock.calendar", qos: .utility)
    private var storage: EKEventStore?

    fileprivate static var hasReadAccess: Bool {
        // SwiftPM fixtures and an unbundled development executable must not
        // query a user's calendars, even if their parent process has access.
        guard Bundle.main.bundleIdentifier == "com.local.FinderX",
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else { return false }
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }

    func query(now: Date, reusing cached: [SpatialDockCalendarTiming]?,
               completion: @escaping @Sendable (Bool, [SpatialDockCalendarTiming], [SpatialDockUpcomingMeeting]) -> Void) {
        queue.async { [self] in
            guard Self.hasReadAccess else { storage = nil; completion(false, [], []); return }
            if let cached { completion(true, cached, []); return }
            let store = storage ?? EKEventStore()
            storage = store
            let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(SpatialDockCalendarPolicy.horizon), calendars: nil)
            // Query a bounded time window, not an entire calendar history.
            let events = store.events(matching: predicate)
            var next: SpatialDockCalendarTiming?
            var upcoming: [SpatialDockUpcomingMeeting] = []
            var current: SpatialDockCalendarTiming?
            for event in events {
                guard !event.isAllDay, event.status != .canceled,
                      let start = event.startDate, let end = event.endDate, end > now, end > start else { continue }
                let timing = SpatialDockCalendarTiming(start: start, end: end)
                if start >= now, start.timeIntervalSince(now) <= SpatialDockCalendarPolicy.horizon {
                    if next.map({ start < $0.start }) ?? true { next = timing }
                    let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let meetingURL = MeetingLinkExtractor.extract(url: event.url, location: event.location, notes: event.notes)
                    let key = "\(event.eventIdentifier ?? title)|\(Int(start.timeIntervalSince1970))"
                    upcoming.append(SpatialDockUpcomingMeeting(
                        key: key,
                        title: title.isEmpty ? L("即将开始的日程", "Upcoming Event") : String(title.prefix(80)),
                        start: start,
                        meetingURL: meetingURL
                    ))
                } else if start < now, current.map({ end > $0.end }) ?? true { current = timing }
            }
            upcoming = SpatialDockUpcomingMeetingPolicy.boundedCandidates(upcoming)
            // Permission can be revoked while an EventKit query is pending.
            let permitted = Self.hasReadAccess
            completion(permitted, permitted ? [next, current].compactMap { $0 } : [], permitted ? upcoming : [])
        }
    }

    func requestReadAccess(completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else {
                completion(Self.hasReadAccess); return
            }
            let store = storage ?? EKEventStore()
            storage = store
            if #available(macOS 14, *) {
                store.requestFullAccessToEvents { allowed, _ in completion(allowed && Self.hasReadAccess) }
            } else {
                store.requestAccess(to: .event) { allowed, _ in completion(allowed && Self.hasReadAccess) }
            }
        }
    }

    func releaseStore() {
        queue.async { [self] in storage = nil }
    }
}

/// Only changes in live provider demand should reconfigure activity sources.
struct SpatialDockActivitySourceDemand: Equatable {
    let enabled: Set<SpatialDockActivityKind>
    let keepsMusicPaused: Bool
    let livePressure: Bool
    let liveCalendar: Bool

    init(_ preferences: SpatialDockActivityPreferences) {
        enabled = Set(SpatialDockActivityKind.allCases).subtracting(preferences.hidden)
        let pinned = Set(preferences.pinned).intersection(enabled)
        keepsMusicPaused = pinned.contains(.music)
        livePressure = pinned.contains(.pressure)
        liveCalendar = pinned.contains(.calendar)
    }
}

extension SpatialDockActivityStore {
    /// Apply the same persisted preference transition for both the running Dock
    /// and controlled provider tests. Reordering / style changes are visual only.
    func reloadSourceDemand(preferences: inout SpatialDockActivityPreferences) -> SpatialDockActivitySourceDemand? {
        let previous = SpatialDockActivitySourceDemand(preferences)
        preferences = load()
        let next = SpatialDockActivitySourceDemand(preferences)
        return previous == next ? nil : next
    }
}

@MainActor
final class SpatialDockSystemActivityProvider {
    /// Action-time permission revalidation closes the gap from the periodic
    /// calendar worker to an explicit user click, without prompting or
    /// contacting CalendarDaemon synchronously on the HUD/main thread.
    nonisolated static func validateCalendarReadAccess(_ completion: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            completion(SpatialDockCalendarWorker.hasReadAccess)
        }
    }

    /// 供控制中心展开时按需查询未来 30 分钟内的最近一场会议。
    /// 严守权限与隐私铁律：仅在已获 EventKit 授权时查询，绝不主动弹 TCC 权限弹窗，也不落盘日志。
    static func queryUpcomingMeetingForControlCenter(
        horizon: TimeInterval = 30 * 60,
        completion: @escaping @MainActor @Sendable (SpatialDockUpcomingMeeting?) -> Void
    ) {
        DispatchQueue.global(qos: .utility).async {
            guard SpatialDockCalendarWorker.hasReadAccess else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let now = Date()
            let store = EKEventStore()
            let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-5 * 60), end: now.addingTimeInterval(horizon), calendars: nil)
            let events = store.events(matching: predicate)
            var candidates: [SpatialDockUpcomingMeeting] = []
            for event in events {
                guard !event.isAllDay, event.status != .canceled,
                      let start = event.startDate, let end = event.endDate,
                      end > now, end > start,
                      start.timeIntervalSince(now) <= horizon else { continue }
                let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let meetingURL = MeetingLinkExtractor.extract(url: event.url, location: event.location, notes: event.notes)
                let key = "\(event.eventIdentifier ?? title)|\(Int(start.timeIntervalSince1970))"
                candidates.append(SpatialDockUpcomingMeeting(
                    key: key,
                    title: title.isEmpty ? L("即将开始的日程", "Upcoming Event") : String(title.prefix(80)),
                    start: start,
                    meetingURL: meetingURL
                ))
            }
            // 优先返回含会议链接且最早开始的会议，否则返回最近一场日程。
            let ordered = candidates.sorted { lhs, rhs in
                let lhsHasURL = lhs.meetingURL != nil
                let rhsHasURL = rhs.meetingURL != nil
                if lhsHasURL != rhsHasURL { return lhsHasURL }
                return lhs.start < rhs.start
            }
            let chosen = SpatialDockCalendarWorker.hasReadAccess ? ordered.first : nil
            DispatchQueue.main.async { completion(chosen) }
        }
    }

    struct PressureSource {
        let subscribe: (Bool, @escaping (SystemPressureSample) -> Void) -> UUID
        let setResourceUsage: (UUID, Bool) -> Void
        let unsubscribe: (UUID) -> Void

        @MainActor static var shared: Self {
            .init(subscribe: { includeResourceUsage, handler in
                SystemMonitorService.shared.subscribePressure(includeResourceUsage: includeResourceUsage, handler)
            }, setResourceUsage: { token, enabled in
                SystemMonitorService.shared.setPressureResourceUsage(token, enabled: enabled)
            }, unsubscribe: { token in
                SystemMonitorService.shared.unsubscribePressure(token)
            })
        }
    }

    private let pressureSource: PressureSource
    init(pressureSource: PressureSource? = nil) {
        self.pressureSource = pressureSource ?? .shared
    }

    func start(demand: SpatialDockActivitySourceDemand) {
        start(enabled: demand.enabled, livePressure: demand.livePressure, liveCalendar: demand.liveCalendar)
    }

    var onChange: (([SpatialDockActivitySnapshot]) -> Void)?

    private var pressureToken: UUID?
    private var calendarObserver: NSObjectProtocol?
    private var calendarClockObservers: [(NotificationCenter,NSObjectProtocol)] = []
    private let calendarWorker = SpatialDockCalendarWorker()
    private var pressurePolicy = SpatialDockPressurePolicy()
    private var pressure: SpatialDockPressurePolicy.Signal?
    private var latestPressureSample: SystemPressureSample?
    private var pressureSnapshot: SpatialDockActivitySnapshot?
    private var livePressure = false
    private var calendar: SpatialDockCalendarPolicy.Presentation?
    private var calendarSnapshot: SpatialDockActivitySnapshot?
    private var liveCalendar = false
    private var timings: [SpatialDockCalendarTiming] = []
    private var upcomingMeetings: [SpatialDockUpcomingMeeting] = []
    private var notifiedMeetingExpiries: [String: Date] = [:]
    private var lastCalendarRefresh: TimeInterval?
    private var scanningCalendar = false
    private var calendarDirty = false
    private var calendarAccessRequested = false
    private var generation: UInt64 = 0
    private var enabledKinds:Set<SpatialDockActivityKind>=[.pressure,.calendar]

    func start(enabled kinds:Set<SpatialDockActivityKind>=[.pressure,.calendar], livePressure: Bool = false,
               liveCalendar: Bool = false) {
        let selected=kinds.intersection([.pressure,.calendar])
        let showLive = livePressure && selected.contains(.pressure)
        let showCalendar = liveCalendar && selected.contains(.calendar)
        if pressureToken != nil,selected==enabledKinds {
            if self.livePressure != showLive {
                self.livePressure = showLive
                refreshResourceDemand()
                updatePressurePresentation()
            }
            if self.liveCalendar != showCalendar {
                self.liveCalendar = showCalendar
                updateCalendarSnapshot(now:Date())
            }
            return
        }
        if pressureToken != nil {stop()}
        enabledKinds=selected
        self.livePressure=showLive
        self.liveCalendar=showCalendar
        guard !selected.isEmpty else{return}
        generation &+= 1
        pressurePolicy=SpatialDockPressurePolicy()
        if selected.contains(.calendar) {
            calendarObserver=NotificationCenter.default.addObserver(forName:.EKEventStoreChanged,object:nil,queue:.main){[weak self] _ in
                Task{@MainActor [weak self] in self?.refreshCalendar(force:true)}
            }
            // Local midnight/timezone/clock notifications never require
            // Calendar authorization. Wake also refreshes the existing tick.
            let centers: [(NotificationCenter,Notification.Name)] = [
                (.default,.NSCalendarDayChanged),
                (.default,.NSSystemTimeZoneDidChange),
                (.default,.NSSystemClockDidChange),
                (NSWorkspace.shared.notificationCenter,NSWorkspace.didWakeNotification)
            ]
            calendarClockObservers = centers.map { center,name in
                let token = center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.refreshCalendar(force:true) }
                }
                return (center,token)
            }
        }
        pressureToken = pressureSource.subscribe(showLive) { [weak self] sample in
            self?.ingest(sample)
        }
        refreshCalendar(force: true)
    }

    func stop() {
        guard pressureToken != nil else { return }
        generation &+= 1
        if let pressureToken { pressureSource.unsubscribe(pressureToken) }
        pressureToken = nil
        if let calendarObserver { NotificationCenter.default.removeObserver(calendarObserver) }
        calendarObserver = nil
        for (center,token) in calendarClockObservers { center.removeObserver(token) }
        calendarClockObservers.removeAll()
        calendarWorker.releaseStore()
        pressurePolicy = SpatialDockPressurePolicy()
        pressure = nil
        latestPressureSample = nil
        pressureSnapshot = nil
        livePressure = false
        calendar = nil
        calendarSnapshot = nil
        liveCalendar = false
        timings = []
        upcomingMeetings = []
        DynamicIslandHUD.shared.clearMeetingReminder()
        lastCalendarRefresh = nil
        scanningCalendar = false
        calendarDirty = false
        onChange?([])
    }

    func open(_ kind: SpatialDockActivityKind) {
        switch kind {
        case .pressure:
            if let delegate = NSApp.delegate as? AppDelegate { delegate.openSettingsMaintenance(.performance) }
            else { SystemMonitorService.openActivityMonitor() }
        case .calendar:
            // TCC is never prompted at startup or from a notification. The
            // permission explanation is presented by the OS only after this
            // explicit click. The worker checks for an existing decision first.
            if enabledKinds.contains(.calendar),pressureToken != nil, Bundle.main.bundleIdentifier == "com.local.FinderX",
               Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") != nil,
               Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil {
                guard !calendarAccessRequested else { return }
                calendarAccessRequested = true
                calendarWorker.requestReadAccess { [weak self] allowed in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.calendarAccessRequested = false
                        if allowed { self.refreshCalendar(force: true) }
                        else {
                            self.clearRevokedCalendarState()
                            self.updateCalendarPresentation(now: Date())
                            self.calendarWorker.releaseStore()
                        }
                        // The click still opens Calendar even when access is
                        // denied; the Dock component remains empty.
                        Self.openNativeCalendar()
                    }
                }
            } else {
                Self.openNativeCalendar()
                refreshCalendar(force: true)
            }
        default: break
        }
    }

    private static func openNativeCalendar() {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal")
            ?? URL(fileURLWithPath: "/System/Applications/Calendar.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func ingest(_ sample: SystemPressureSample) {
        let now = ProcessInfo.processInfo.systemUptime
        if enabledKinds.contains(.pressure) {
            pressure = pressurePolicy.ingest(sample,at:now)
            latestPressureSample = sample
            refreshResourceDemand()
            updatePressurePresentation()
        }
        refreshCalendar(force: false)
    }

    private func refreshResourceDemand() {
        guard let pressureToken else { return }
        pressureSource.setResourceUsage(pressureToken,
            enabledKinds.contains(.pressure) && (livePressure || pressure != nil))
    }

    private func updatePressurePresentation() {
        let next: SpatialDockActivitySnapshot? = latestPressureSample.flatMap { sample in
            livePressure || pressure != nil
                ? SpatialDockPressurePresentation.snapshot(sample,signal:pressure) : nil
        }
        // Quantized CPU/RAM/GPU and categorical pressure changes only, not every tick.
        guard next != pressureSnapshot else { return }
        pressureSnapshot = next
        publish()
    }

    private func refreshCalendar(force: Bool) {
        guard pressureToken != nil,enabledKinds.contains(.calendar) else{return}
        // Publish the date immediately, even while permission is absent or
        // an authorized EventKit request is in flight.
        updateCalendarSnapshot(now:Date())
        calendarDirty = calendarDirty || force
        guard !scanningCalendar else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        // Authorization can synchronously contact CalendarDaemon. Keep it
        // off the main thread, and revalidate visible timings before reuse.
        let refresh = SpatialDockCalendarPolicy.refresh(at: uptime, last: lastCalendarRefresh,
                                                       dirty: calendarDirty,
                                                       hasTimings: !timings.isEmpty || DynamicIslandHUD.shared.hasVisibleMeetingReminder)
        guard refresh != .wait else { return }
        if refresh == .query {
            lastCalendarRefresh = uptime
            calendarDirty = false
        }
        scanningCalendar = true
        let gen = generation
        calendarWorker.query(now: Date(), reusing: refresh == .validate ? timings : nil) { [weak self] authorized, result, meetings in
            Task { @MainActor [weak self] in
                guard let self, self.generation == gen, self.pressureToken != nil else { return }
                self.scanningCalendar = false
                if !authorized {
                    self.clearRevokedCalendarState()
                } else {
                    self.timings = result
                    if refresh == .query {
                        self.upcomingMeetings = meetings
                    }
                }
                self.updateCalendarPresentation(now: Date())
                if self.calendarDirty && refresh == .query {
                    // A burst of database notifications during an in-flight
                    // query is collapsed into one follow-up.
                    self.refreshCalendar(force: true)
                }
            }
        }
    }

    private func updateCalendarPresentation(now: Date) {
        calendar = SpatialDockCalendarPolicy.select(timings,now:now)
        updateCalendarSnapshot(now:now)
        maybePresentUpcomingMeetingHUD(now: now)
    }

    private func clearRevokedCalendarState() {
        timings = []
        upcomingMeetings = []
        notifiedMeetingExpiries.removeAll()
        // Clear an already displayed or hover-expanded meeting as well as
        // the provider cache. Its stale join target must not survive denial.
        DynamicIslandHUD.shared.clearMeetingReminder()
    }

    private func maybePresentUpcomingMeetingHUD(now: Date) {
        _ = SpatialDockUpcomingMeetingPolicy.nextReminder(
            from: upcomingMeetings,
            now: now,
            notified: &notifiedMeetingExpiries,
            present: { meeting in
                let remaining = meeting.start.timeIntervalSince(now)
                let minutes = max(1, Int(ceil(remaining / 60)))
                let detail = minutes <= 1 ? L("即将开始", "Starting soon") : L("\(minutes) 分钟后开始", "Starts in \(minutes) min")
                return DynamicIslandHUD.shared.showMeeting(title: meeting.title, detail: detail, meetingURL: meeting.meetingURL)
            }
        )
    }

    private func updateCalendarSnapshot(now: Date) {
        let next = liveCalendar || calendar != nil ? SpatialDockCalendarPresentation.snapshot(now:now,event:calendar) : nil
        guard next != calendarSnapshot else { return }
        calendarSnapshot = next
        publish()
    }

    private func publish() {
        var activities: [SpatialDockActivitySnapshot] = []
        if let pressureSnapshot { activities.append(pressureSnapshot) }
        if let calendarSnapshot { activities.append(calendarSnapshot) }
        onChange?(activities)
    }
}

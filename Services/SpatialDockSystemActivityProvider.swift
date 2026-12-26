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
        cpu.update(enter: sample.cpuPercent >= 92, clear: sample.cpuPercent <= 78,
                   at: now, entryDelay: 12)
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

/// The calendar projection deliberately contains only event times. No event
/// names, attendees, notes, calendars, locations, URLs or identifiers enter
/// the Dock or logs; countdown text is safe on shared screens.
struct SpatialDockCalendarTiming: Equatable, Sendable {
    let start: Date
    let end: Date
}

struct SpatialDockCalendarPolicy {
    static let horizon: TimeInterval = 15 * 60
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

/// EventKit is confined to one utility queue; there is no calendar polling
/// timer. The provider refreshes on EKEventStoreChanged and at most once per
/// minute on the existing shared telemetry tick.
private final class SpatialDockCalendarWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.spatialDock.calendar", qos: .utility)
    private var storage: EKEventStore?

    static var hasReadAccess: Bool {
        // SwiftPM fixtures and an unbundled development executable must not
        // query a user's calendars, even if their parent process has access.
        guard Bundle.main.bundleIdentifier == "com.local.FinderX",
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else { return false }
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }

    func query(now: Date, completion: @escaping @Sendable ([SpatialDockCalendarTiming]) -> Void) {
        queue.async { [self] in
            guard Self.hasReadAccess else { storage = nil; completion([]); return }
            let store = storage ?? EKEventStore()
            storage = store
            let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(SpatialDockCalendarPolicy.horizon), calendars: nil)
            // Query a bounded time window, not an entire calendar history.
            // Keep only timing for the nearest upcoming/in-progress event.
            let events = store.events(matching: predicate)
            var next: SpatialDockCalendarTiming?
            var current: SpatialDockCalendarTiming?
            for event in events {
                guard !event.isAllDay, event.status != .canceled,
                      let start = event.startDate, let end = event.endDate, end > now, end > start else { continue }
                let timing = SpatialDockCalendarTiming(start: start, end: end)
                if start >= now, start.timeIntervalSince(now) <= SpatialDockCalendarPolicy.horizon {
                    if next.map({ start < $0.start }) ?? true { next = timing }
                } else if start < now, current.map({ end > $0.end }) ?? true { current = timing }
            }
            // Permission can be revoked while an EventKit query is pending.
            completion(Self.hasReadAccess ? [next, current].compactMap { $0 } : [])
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

@MainActor
final class SpatialDockSystemActivityProvider {
    var onChange: (([SpatialDockActivitySnapshot]) -> Void)?

    private var pressureToken: UUID?
    private var calendarObserver: NSObjectProtocol?
    private let calendarWorker = SpatialDockCalendarWorker()
    private var pressurePolicy = SpatialDockPressurePolicy()
    private var pressure: SpatialDockPressurePolicy.Signal?
    private var calendar: SpatialDockCalendarPolicy.Presentation?
    private var timings: [SpatialDockCalendarTiming] = []
    private var lastCalendarRefresh: TimeInterval?
    private var scanningCalendar = false
    private var calendarDirty = false
    private var calendarAccessRequested = false
    private var generation: UInt64 = 0
    private var enabledKinds:Set<SpatialDockActivityKind>=[.pressure,.calendar]

    func start(enabled kinds:Set<SpatialDockActivityKind>=[.pressure,.calendar]) {
        let selected=kinds.intersection([.pressure,.calendar])
        if pressureToken != nil,selected==enabledKinds{return}
        if pressureToken != nil {stop()}
        enabledKinds=selected
        guard !selected.isEmpty else{return}
        generation &+= 1
        pressurePolicy=SpatialDockPressurePolicy()
        if selected.contains(.calendar) {
            calendarObserver=NotificationCenter.default.addObserver(forName:.EKEventStoreChanged,object:nil,queue:.main){[weak self] _ in
                Task{@MainActor [weak self] in self?.refreshCalendar(force:true)}
            }
        }
        pressureToken = SystemMonitorService.shared.subscribePressure { [weak self] sample in
            self?.ingest(sample)
        }
        refreshCalendar(force: true)
    }

    func stop() {
        guard pressureToken != nil else { return }
        generation &+= 1
        if let pressureToken { SystemMonitorService.shared.unsubscribePressure(pressureToken) }
        pressureToken = nil
        if let calendarObserver { NotificationCenter.default.removeObserver(calendarObserver) }
        calendarObserver = nil
        calendarWorker.releaseStore()
        pressurePolicy = SpatialDockPressurePolicy()
        pressure = nil
        calendar = nil
        timings = []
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
            let status = EKEventStore.authorizationStatus(for: .event)
            // TCC is never prompted at startup or from a notification. The
            // permission explanation is presented by the OS only after this
            // explicit click and only for the packaged app with usage strings.
            if enabledKinds.contains(.calendar),pressureToken != nil,status == .notDetermined, Bundle.main.bundleIdentifier == "com.local.FinderX",
               Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") != nil,
               Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil {
                guard !calendarAccessRequested else { return }
                calendarAccessRequested = true
                calendarWorker.requestReadAccess { [weak self] allowed in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.calendarAccessRequested = false
                        if allowed { self.refreshCalendar(force: true) }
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
        let updatedPressure=enabledKinds.contains(.pressure) ? pressurePolicy.ingest(sample,at:now):nil
        let changed = pressure != updatedPressure
        pressure = updatedPressure
        if changed { publish() }
        refreshCalendar(force: false)
    }

    private func refreshCalendar(force: Bool) {
        guard pressureToken != nil,enabledKinds.contains(.calendar) else{return}
        guard SpatialDockCalendarWorker.hasReadAccess else {
            if calendar != nil || !timings.isEmpty {
                timings = []; calendar = nil; publish()
            }
            if lastCalendarRefresh != nil { calendarWorker.releaseStore() }
            lastCalendarRefresh = nil
            calendarDirty = false
            return
        }
        let now = Date()
        updateCalendarPresentation(now: now)
        let uptime = ProcessInfo.processInfo.systemUptime
        if scanningCalendar { calendarDirty = calendarDirty || force; return }
        // EventKit sometimes fires a burst while syncing a calendar. Rate
        // limit even event-driven invalidations; the next telemetry callback
        // handles a pending dirty flag without another timer.
        let interval: TimeInterval = (force || calendarDirty) ? 2 : 60
        guard lastCalendarRefresh.map({ uptime - $0 >= interval }) != false else {
            calendarDirty = calendarDirty || force
            return
        }
        lastCalendarRefresh = uptime
        calendarDirty = false
        scanningCalendar = true
        let gen = generation
        calendarWorker.query(now: now) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.generation == gen, self.pressureToken != nil else { return }
                self.scanningCalendar = false
                self.timings = SpatialDockCalendarWorker.hasReadAccess ? result : []
                self.updateCalendarPresentation(now: Date())
                if self.calendarDirty {
                    // A burst of database notifications during an in-flight
                    // query is collapsed into one follow-up.
                    self.refreshCalendar(force: true)
                }
            }
        }
    }

    private func updateCalendarPresentation(now: Date) {
        let next = SpatialDockCalendarPolicy.select(timings, now: now)
        guard next != calendar else { return }
        calendar = next
        publish()
    }

    private func publish() {
        var activities: [SpatialDockActivitySnapshot] = []
        if let pressure {
            activities.append(SpatialDockActivitySnapshot(kind: .pressure, title: L("系统压力", "System Pressure"),
                                                          detail: pressure.detail, symbol: pressure.symbol, urgency: pressure.urgent))
        }
        if let calendar {
            activities.append(SpatialDockActivitySnapshot(kind: .calendar, title: L("日程", "Calendar"), detail: calendar.detail,
                                                          symbol: "calendar.badge.clock", urgency: calendar.urgent))
        }
        onChange?(activities)
    }
}

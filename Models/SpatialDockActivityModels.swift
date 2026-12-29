import Foundation

/// One typed slot for an ongoing event, not a second desktop/widget engine.
enum SpatialDockActivityKind:String,CaseIterable,Codable,Hashable,Sendable {
    case music,transfer,shelf,agent,calendar,pressure
    var title:String {
        switch self {
        case .music:return L("正在播放","Now Playing")
        case .transfer:return L("文件传输","Transfers")
        case .shelf:return L("文件暂存架","File Shelf")
        case .agent:return L("Agent 应用","Agent Apps")
        case .calendar:return L("日历","Calendar")
        case .pressure:return L("系统压力","System Pressure")
        }
    }
    var symbol:String {
        switch self {
        case .music:return "music.note"
        case .transfer:return "arrow.left.arrow.right"
        case .shelf:return "tray.fill"
        case .agent:return "sparkles"
        case .calendar:return "calendar"
        case .pressure:return "waveform.path.ecg"
        }
    }
    var priority:Int {
        switch self {
        case .transfer:return 100
        case .music:return 70
        case .agent:return 65
        case .calendar:return 60
        case .shelf:return 50
        case .pressure:return 90
        }
    }
}

/// Actual resource utilization, not OS memory-pressure categories or guessed
/// GPU values. An unavailable reading remains nil in the renderer and AX.
struct SpatialDockResourceUsage: Equatable, Sendable {
    let cpu: Int?
    let memory: Int?
    let gpu: Int?
    /// Actual kernel pressure, independent of the amount of RAM occupied.
    let memoryPressure: MemoryPressureLevel?

    init(cpu: Double? = nil, memory: Double? = nil, gpu: Double? = nil,
         memoryPressure: MemoryPressureLevel? = nil) {
        func percent(_ value: Double?) -> Int? {
            SystemPressureSample.validPercent(value).map { Int($0.rounded()) }
        }
        self.cpu = percent(cpu)
        self.memory = percent(memory)
        self.gpu = percent(gpu)
        self.memoryPressure = memoryPressure
    }

    var values: [Int?] { [cpu, memory, gpu] }
    var accessibilitySummary: String {
        let labels = ["CPU", L("内存", "Memory"), "GPU"]
        return zip(labels, values).map { label, value in
            "\(label) \(value.map { "\($0)%" } ?? L("暂无数据", "Unavailable"))"
        }.joined(separator: ", ")
    }
}

struct SpatialDockActivitySnapshot:Equatable,Sendable {
    let kind:SpatialDockActivityKind
    let title:String
    let detail:String
    let symbol:String
    let progress:Double?
    let active:Bool
    let urgency:Bool
    let pressureTrend: [Double]
    let compactDetail: String?
    let compactDetailMonospaced: Bool
    let shelfCountdownTone: FileShelfCountdownTone?
    let resourceUsage: SpatialDockResourceUsage?
    private let shortLabel: String?

    init(kind:SpatialDockActivityKind,title:String,detail:String,symbol:String,progress:Double?=nil,active:Bool=true,urgency:Bool=false,
         shortLabel: String? = nil, pressureTrend: [Double] = [], compactDetail: String? = nil,
         compactDetailMonospaced: Bool = false, shelfCountdownTone: FileShelfCountdownTone? = nil,
         resourceUsage: SpatialDockResourceUsage? = nil) {
        self.kind=kind
        self.title=String(title.prefix(120)); self.detail=String(detail.prefix(180));self.symbol=String(symbol.prefix(100))
        self.progress=progress.flatMap{$0.isFinite ? min(1,max(0,$0)):nil}
        self.active=active;self.urgency=urgency && active
        self.shortLabel = shortLabel.map { String($0.prefix(60)) }
        self.compactDetail = compactDetail.map { String($0.prefix(60)) }
        self.compactDetailMonospaced=compactDetailMonospaced
        self.shelfCountdownTone = kind == .shelf ? shelfCountdownTone : nil
        self.resourceUsage = kind == .pressure ? resourceUsage : nil
        self.pressureTrend = kind == .pressure ? pressureTrend.suffix(8).compactMap {
            $0.isFinite ? min(1,max(0,$0)) : nil
        } : []
    }
    /// The compact capsule exposes the actionable part at a glance rather
    /// than repeating the name of a service. Expanded mode shows both.
    var compactTitle:String {
        if let shortLabel { return shortLabel }
        guard active,!detail.isEmpty else{return title}
        switch kind {
        case .transfer,.calendar,.pressure:return detail
        case .shelf:return L("暂存 "+detail, detail)
        case .music,.agent:return title
        }
    }
    static func idle(_ kind:SpatialDockActivityKind)->Self {
        if kind == .calendar { return SpatialDockCalendarPresentation.snapshot(now:Date(),event:nil) }
        if kind == .pressure { return Self(kind: kind, title: kind.title, detail: L("检测中", "Sampling"),
                                           symbol: kind.symbol, active: false, resourceUsage: .init()) }
        let label: String
        let subtitle: String
        switch kind {
        case .transfer: label=kind.title; subtitle=L("待命","Ready")
        case .shelf: label=L("暂存架","File Shelf"); subtitle=L("打开","Open")
        case .agent: label=L("AI 应用","AI apps"); subtitle=L("打开","Open")
        case .pressure: label=L("系统压力","Pressure"); subtitle=L("检测中","Sampling")
        case .music,.calendar: label=kind.title; subtitle=L("打开","Open")
        }
        return Self(kind:kind,title:kind.title,detail:L("点击打开","Click to open"),symbol:kind.symbol,active:false,
                    shortLabel:label,compactDetail:subtitle)
    }
}

/// Presentation, independent of whether the activity is pinned. The
/// existing renderer still shrinks to compact on a narrow rail and expands
/// for transport controls on hover.
enum SpatialDockMusicStyle: String, CaseIterable, Codable, Sendable {
    case automatic, compact, detailed
    var title: String {
        switch self {
        case .automatic: return L("智能", "Automatic")
        case .compact: return L("紧凑", "Compact")
        case .detailed: return L("详细", "Detailed")
        }
    }
    func prefersDetails(pinned: Bool) -> Bool {
        self == .detailed || (self == .automatic && pinned)
    }
}

/// The rail and the Settings picker use one ordered set of pinned activities.
struct SpatialDockActivityPreferences:Codable,Equatable,Sendable {
    static let limit=2
    var pinned:[SpatialDockActivityKind]=[]
    var hidden:Set<SpatialDockActivityKind>=[]
    var order:[SpatialDockActivityKind]=SpatialDockActivityKind.allCases
    // Optional for backwards-compatible decoding of existing v1 records.
    var savedMusicStyle: SpatialDockMusicStyle? = nil
    var musicStyle: SpatialDockMusicStyle {
        get { savedMusicStyle ?? .automatic }
        set { savedMusicStyle = newValue == .automatic ? nil : newValue }
    }
    var prefersDetailedMusic: Bool { musicStyle.prefersDetails(pinned:pinned.contains(.music)) }

    func normalized()->Self {
        var result=self
        var seen=Set<SpatialDockActivityKind>()
        result.order=(order+SpatialDockActivityKind.allCases).filter{seen.insert($0).inserted}
        seen=[];result.pinned=Array(pinned.filter{seen.insert($0).inserted && !hidden.contains($0)}.prefix(Self.limit))
        return result
    }
    mutating func pin(_ kind:SpatialDockActivityKind,replacing old:SpatialDockActivityKind?=nil)->Bool {
        if pinned.contains(kind){return true}
        if let old,let i=pinned.firstIndex(of:old){pinned[i]=kind}
        else {
            guard pinned.count<Self.limit else{return false}
            pinned.append(kind)
        }
        hidden.remove(kind)
        self=normalized();return true
    }
    mutating func unpin(_ kind:SpatialDockActivityKind){pinned.removeAll{$0==kind}}
    mutating func hide(_ kind:SpatialDockActivityKind){unpin(kind);hidden.insert(kind)}
    mutating func show(_ kind:SpatialDockActivityKind){hidden.remove(kind)}
    mutating func move(_ kind:SpatialDockActivityKind,before other:SpatialDockActivityKind?) {
        guard other != kind else{return}
        order.removeAll{$0==kind}
        if let other,let index=order.firstIndex(of:other){order.insert(kind,at:index)}else{order.append(kind)}
        self=normalized()
    }
}

enum SpatialDockActivityPolicy {
    static func capacity(width: CGFloat) -> Int {
        width >= 560 ? 2 : width >= 320 ? 1 : 0
    }

    /// An activity hint without a real track must not create a music slot
    /// even if it arrives through a stale render or a caller's explicit list.
    static func railSnapshots(_ requested: [SpatialDockActivitySnapshot]?,
                              media: SpatialMediaTrack?, limit: Int) -> [SpatialDockActivitySnapshot] {
        let source = requested ?? media.map { [.playing($0)] } ?? []
        var seen = Set<SpatialDockActivityKind>()
        return Array(source.filter { state in
            (state.kind != .music || (media != nil && state.active)) && seen.insert(state.kind).inserted
        }.prefix(max(0, limit)))
    }

    static func select(_ snapshots:[SpatialDockActivitySnapshot],preferences:SpatialDockActivityPreferences,
                       limit:Int=2, includeAutomatic: Bool = true)->[SpatialDockActivitySnapshot] {
        let preferences=preferences.normalized(),limit=max(0,min(SpatialDockActivityPreferences.limit,limit))
        // A pin reserves preference/priority, not an empty Now Playing
        // capsule. Known paused tracks are still real, active snapshots.
        let latest=Dictionary(snapshots.map{($0.kind,$0)},uniquingKeysWith:{_,new in new})
            .filter { $0.key != .music || $0.value.active }
        let pinned=Set(preferences.pinned)
        let eligiblePins=preferences.order.filter { pinned.contains($0) && ($0 != .music || latest[$0] != nil) }
        var chosen=eligiblePins.prefix(limit).map{latest[$0] ?? .idle($0)}
        guard includeAutomatic, chosen.count < limit else { return chosen }
        let available=latest.values.filter{$0.active && !preferences.hidden.contains($0.kind) && !pinned.contains($0.kind)}
            .sorted { left,right in
                if left.urgency != right.urgency{return left.urgency}
                if left.kind.priority != right.kind.priority{return left.kind.priority > right.kind.priority}
                return left.kind.rawValue < right.kind.rawValue
            }
        chosen += available.prefix(max(0,limit-chosen.count))
        let index=Dictionary(uniqueKeysWithValues:preferences.order.enumerated().map{($0.element,$0.offset)})
        return chosen.sorted{(index[$0.kind] ?? 999)<(index[$1.kind] ?? 999)}
    }
}

@MainActor
final class SpatialDockActivityStore {
    static let key="FinderX.spatialDock.activities.v1"
    static let didChange = Notification.Name("FinderX.spatialDock.activitiesDidChange")
    let defaults:UserDefaults
    init(defaults:UserDefaults = .standard){self.defaults=defaults}
    func load()->SpatialDockActivityPreferences {
        guard let bytes=defaults.data(forKey:Self.key),let decoded=try? JSONDecoder().decode(SpatialDockActivityPreferences.self,from:bytes) else{return SpatialDockActivityPreferences()}
        return decoded.normalized()
    }
    func save(_ preferences:SpatialDockActivityPreferences) {
        let normalized = preferences.normalized()
        guard load() != normalized, let data = try? JSONEncoder().encode(normalized) else { return }
        defaults.set(data,forKey:Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: defaults)
    }
}

extension SpatialDockActivitySnapshot {
    static func playing(_ track:SpatialMediaTrack)->Self {
        .init(kind:.music,title:track.title,detail:track.artist,symbol:"music.note",active:true)
    }
}

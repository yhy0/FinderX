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

struct SpatialDockActivitySnapshot:Equatable,Sendable {
    let kind:SpatialDockActivityKind
    let title:String
    let detail:String
    let symbol:String
    let progress:Double?
    let active:Bool
    let urgency:Bool

    init(kind:SpatialDockActivityKind,title:String,detail:String,symbol:String,progress:Double?=nil,active:Bool=true,urgency:Bool=false) {
        self.kind=kind
        self.title=String(title.prefix(120)); self.detail=String(detail.prefix(180));self.symbol=String(symbol.prefix(100))
        self.progress=progress.flatMap{$0.isFinite ? min(1,max(0,$0)):nil}
        self.active=active;self.urgency=urgency && active
    }
    /// The compact capsule exposes the actionable part at a glance rather
    /// than repeating the name of a service. Expanded mode shows both.
    var compactTitle:String {
        guard active,!detail.isEmpty else{return title}
        switch kind {
        case .transfer,.calendar,.pressure:return detail
        case .shelf:return L("暂存","Shelf")+" "+detail
        case .music,.agent:return title
        }
    }
    static func idle(_ kind:SpatialDockActivityKind)->Self {
        Self(kind:kind,title:kind.title,detail:L("点击打开","Click to open"),symbol:kind.symbol,active:false)
    }
}

/// These are deliberate per-rail actions, not six switches in Settings.
struct SpatialDockActivityPreferences:Codable,Equatable,Sendable {
    static let limit=2
    var pinned:[SpatialDockActivityKind]=[]
    var hidden:Set<SpatialDockActivityKind>=[]
    var order:[SpatialDockActivityKind]=SpatialDockActivityKind.allCases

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
    static func select(_ snapshots:[SpatialDockActivitySnapshot],preferences:SpatialDockActivityPreferences,limit:Int=2)->[SpatialDockActivitySnapshot] {
        let preferences=preferences.normalized(),limit=max(0,min(2,limit))
        let latest=Dictionary(snapshots.map{($0.kind,$0)},uniquingKeysWith:{_,new in new})
        var chosen=Array(preferences.pinned.prefix(limit)).map{latest[$0] ?? .idle($0)}
        let pinned=Set(chosen.map(\.kind))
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
    private let defaults:UserDefaults
    init(defaults:UserDefaults = .standard){self.defaults=defaults}
    func load()->SpatialDockActivityPreferences {
        guard let bytes=defaults.data(forKey:Self.key),let decoded=try? JSONDecoder().decode(SpatialDockActivityPreferences.self,from:bytes) else{return SpatialDockActivityPreferences()}
        return decoded.normalized()
    }
    func save(_ preferences:SpatialDockActivityPreferences) {
        if let data=try? JSONEncoder().encode(preferences.normalized()){defaults.set(data,forKey:Self.key)}
    }
}

extension SpatialDockActivitySnapshot {
    static func playing(_ track:SpatialMediaTrack)->Self {
        .init(kind:.music,title:track.title,detail:track.artist,symbol:"music.note",active:true)
    }
}

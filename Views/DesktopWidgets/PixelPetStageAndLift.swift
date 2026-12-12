import AppKit
import Foundation

// MARK: - Traditional Chinese 12 Shichen (十二时辰 <-> 十二生肖)

enum ChineseShichen: Int, CaseIterable {
    case zi = 0     // 子时 23:00–01:00 -> 子鼠
    case chou = 1   // 丑时 01:00–03:00 -> 丑牛
    case yin = 2    // 寅时 03:00–05:00 -> 寅虎
    case mao = 3    // 卯时 05:00–07:00 -> 卯兔
    case chen = 4   // 辰时 07:00–09:00 -> 辰龙
    case si = 5     // 巳时 09:00–11:00 -> 巳蛇
    case wu = 6     // 午时 11:00–13:00 -> 午马
    case wei = 7    // 未时 13:00–15:00 -> 未羊
    case shen = 8   // 申时 15:00–17:00 -> 申猴
    case you = 9    // 酉时 17:00–19:00 -> 酉鸡
    case xu = 10    // 戌时 19:00–21:00 -> 戌狗
    case hai = 11   // 亥时 21:00–23:00 -> 亥猪

    static func current(for date: Date = Date(), calendar: Calendar = .current) -> ChineseShichen {
        let hour = calendar.component(.hour, from: date)
        let idx = ((hour + 1) % 24) / 2
        return ChineseShichen(rawValue: idx) ?? .zi
    }

    var theme: PixelPetTheme {
        switch self {
        case .zi:   return .zodiacRat
        case .chou: return .zodiacOx
        case .yin:  return .zodiacTiger
        case .mao:  return .zodiacRabbit
        case .chen: return .zodiacDragon
        case .si:   return .zodiacSnake
        case .wu:   return .zodiacHorse
        case .wei:  return .zodiacGoat
        case .shen: return .zodiacMonkey
        case .you:  return .zodiacRooster
        case .xu:   return .zodiacDog
        case .hai:  return .zodiacPig
        }
    }

    var name: String {
        switch self {
        case .zi:   return L("子时", "Zi Hour")
        case .chou: return L("丑时", "Chou Hour")
        case .yin:  return L("寅时", "Yin Hour")
        case .mao:  return L("卯时", "Mao Hour")
        case .chen: return L("辰时", "Chen Hour")
        case .si:   return L("巳时", "Si Hour")
        case .wu:   return L("午时", "Wu Hour")
        case .wei:  return L("未时", "Wei Hour")
        case .shen: return L("申时", "Shen Hour")
        case .you:  return L("酉时", "You Hour")
        case .xu:   return L("戌时", "Xu Hour")
        case .hai:  return L("亥时", "Hai Hour")
        }
    }

    var rangeText: String {
        switch self {
        case .zi:   return "23:00–01:00"
        case .chou: return "01:00–03:00"
        case .yin:  return "03:00–05:00"
        case .mao:  return "05:00–07:00"
        case .chen: return "07:00–09:00"
        case .si:   return "09:00–11:00"
        case .wu:   return "11:00–13:00"
        case .wei:  return "13:00–15:00"
        case .shen: return "15:00–17:00"
        case .you:  return "17:00–19:00"
        case .xu:   return "19:00–21:00"
        case .hai:  return "21:00–23:00"
        }
    }

    var next: ChineseShichen {
        ChineseShichen(rawValue: (rawValue + 1) % 12) ?? .zi
    }
}

extension PixelPetTheme {
    var shichen: ChineseShichen? {
        ChineseShichen.allCases.first { $0.theme == self }
    }

    /// Playful bubble displayed when the user picks up / drags the pet by the scruff.
    var liftedBubble: String {
        switch self {
        case .zodiacRat:     return L("呀！奶酪要掉啦！", "Eek! My cheese!")
        case .zodiacOx:      return L("哞…本牛很重的", "Moo… I'm heavy!")
        case .zodiacTiger:   return L("后颈封印…动不了喵", "Scruff-locked… meow")
        case .zodiacRabbit:  return L("蹬蹬脚！轻点拎 ~", "Kick kick! Gentle ~")
        case .zodiacDragon:  return L("放肆！朕乃真龙！", "Unhand this dragon!")
        case .zodiacSnake:   return L("嘶~ 荡秋千啦 ~", "Hiss~ swinging ~")
        case .zodiacHorse:   return L("吁——凌空踏步！", "Whoa—air trotting!")
        case .zodiacGoat:    return L("咩~ 拎起一朵云", "Baa~ lifted cloud")
        case .zodiacMonkey:  return L("哎呀！抓着俺老孙干啥", "Hey! Let go!")
        case .zodiacRooster: return L("咯咯咯！毛要飞啦！", "Cluck! Feathers flying!")
        case .zodiacDog:     return L("汪！凌空狗刨中！", "Woof! Air-paddling!")
        case .zodiacPig:     return L("哼唧！放我吃苹果！", "Oink! Put me down!")
        }
    }

    /// Poetic bubble shown during this pet's signature stage exit.
    var stageExitBubble: String {
        switch self {
        case .zodiacRat:     return L("子鼠钻洞退场 ~", "Rat burrows out ~")
        case .zodiacOx:      return L("丑牛震尘隐退 ~", "Ox stomps into mist ~")
        case .zodiacTiger:   return L("寅虎啸林破空去！", "Tiger leaps away!")
        case .zodiacRabbit:  return L("卯兔跃月归蟾宫 ~", "Rabbit leaps to moon ~")
        case .zodiacDragon:  return L("辰龙掣电冲霄去！", "Dragon ascends skyward!")
        case .zodiacSnake:   return L("巳蛇化翠隐竹雾 ~", "Snake vanishes in mist ~")
        case .zodiacHorse:   return L("午马踏焰疾驰去！", "Horse gallops in flame!")
        case .zodiacGoat:    return L("未羊化云随风散 ~", "Goat floats off on cloud ~")
        case .zodiacMonkey:  return L("申猴翻上筋斗云！", "Monkey rides somersault cloud!")
        case .zodiacRooster: return L("酉鸡振羽归霞光 ~", "Rooster glides into dusk ~")
        case .zodiacDog:     return L("戌狗踏星奔归去 ~", "Shiba trots off with stars ~")
        case .zodiacPig:     return L("亥猪福滚退场啦 ~", "Piggy rolls off happily ~")
        }
    }

    /// Poetic bubble shown during this pet's signature stage entrance.
    func stageEntranceBubble(forShichen: Bool) -> String {
        let prefix = (forShichen ? (shichen.map { "\($0.name) · " } ?? "") : "")
        switch self {
        case .zodiacRat:     return prefix + L("金洞探首灵鼠出！", "Rat leaps from gold burrow!")
        case .zodiacOx:      return prefix + L("裂地雷蹄金牛至！", "Ox arrives with thunder!")
        case .zodiacTiger:   return prefix + L("三爪破空猛虎降！", "Tiger slashes onto stage!")
        case .zodiacRabbit:  return prefix + L("满月桂华玉兔临！", "Moonlit Rabbit descends!")
        case .zodiacDragon:  return prefix + L("破云掣电青龙现！", "Dragon pierces the clouds!")
        case .zodiacSnake:   return prefix + L("竹风青雾灵蛇起！", "Jade Serpent rises in mist!")
        case .zodiacHorse:   return prefix + L("赤焰烈尘骏马奔！", "Fiery Steed charges in!")
        case .zodiacGoat:    return prefix + L("祥云绽开瑞羊跃！", "Cloud Goat bounces in!")
        case .zodiacMonkey:  return prefix + L("筋斗云落大圣来！", "Monkey King lands on cloud!")
        case .zodiacRooster: return prefix + L("万道晨光金鸡鸣！", "Rooster heralds the dawn!")
        case .zodiacDog:     return prefix + L("暖灯星迹柴犬到！", "Shiba dashes under lantern!")
        case .zodiacPig:     return prefix + L("红灯元宝福猪降！", "Lucky Piggy bounces in!")
        }
    }
}

// MARK: - 1. Picked-Up / Dangling ("被拎起") 64x64 High-Precision Procedural Composer

enum PetLiftComposer {
    static let cols = 64
    static let rows = 64
    private static let scale: Double = 64.0 / 48.0

    @inline(__always) private static func sx(_ x: Double) -> Double { x * scale }
    @inline(__always) private static func sy(_ y: Double) -> Double { y * scale }
    @inline(__always) private static func si(_ v: Double) -> Int { Int(round(v * scale)) }

    static func grid(for theme: PixelPetTheme, swing: Double, phase: Double) -> [[Character]] {
        var g = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)
        let s = max(-1.0, min(1.0, swing))
        let idleSway = sin(phase * 1.45) * 0.14
        let sw = max(-1.0, min(1.0, s + idleSway))

        // Subtle translucent backdrop air-stream wisps when swinging in mid-air
        if abs(sw) > 0.14 && theme != .zodiacDragon {
            let dir: Double = sw >= 0 ? -1.0 : 1.0
            let wispX = 24.0 + sw * 4.0 + dir * 9.5
            fillEllipse(&g, cx: wispX, cy: 23.0 + sin(phase * 2.2) * 1.5, rx: 4.8 * abs(sw) + 1.8, ry: 1.5, fill: "N", hi: nil, sh: nil, outline: nil)
            fillEllipse(&g, cx: wispX + dir * 2.5, cy: 32.0 + cos(phase * 2.0) * 1.5, rx: 4.2 * abs(sw) + 1.5, ry: 1.4, fill: "N", hi: nil, sh: nil, outline: nil)
        }

        switch theme {
        case .zodiacRat:     renderLiftedRat(&g, swing: sw, phase: phase)
        case .zodiacOx:      renderLiftedOx(&g, swing: sw, phase: phase)
        case .zodiacTiger:   renderLiftedTiger(&g, swing: sw, phase: phase)
        case .zodiacRabbit:  renderLiftedRabbit(&g, swing: sw, phase: phase)
        case .zodiacSnake:   renderLiftedSnake(&g, swing: sw, phase: phase)
        case .zodiacHorse:   renderLiftedHorse(&g, swing: sw, phase: phase)
        case .zodiacGoat:    renderLiftedGoat(&g, swing: sw, phase: phase)
        case .zodiacMonkey:  renderLiftedMonkey(&g, swing: sw, phase: phase)
        case .zodiacRooster: renderLiftedRooster(&g, swing: sw, phase: phase)
        case .zodiacDog:     renderLiftedDog(&g, swing: sw, phase: phase)
        case .zodiacPig:     renderLiftedPig(&g, swing: sw, phase: phase)
        case .zodiacDragon:
            break
        }

        // Light translucent foreground mist streak trailing the lower swing arc
        if abs(sw) > 0.14 && theme != .zodiacDragon {
            let dir: Double = sw >= 0 ? -1.0 : 1.0
            let fx = si(24.0 + sw * 7.0 + dir * 7.5)
            let fy = si(36.5 + sin(phase * 2.4) * 1.2)
            let len = max(4, Int(round(abs(sw) * 9.0)))
            for dx in -len...len {
                let c = fx + dx
                if fy >= 0 && fy < rows && c >= 0 && c < cols && g[fy][c] != "E" {
                    if (dx + Int(phase * 6)) % 2 == 0 { g[fy][c] = "F" }
                }
            }
        }

        return g
    }

    // MARK: Primitives (native 64x64 rasterization matching ProceduralPetComposer)

    private static func setRaw(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        guard r >= 0 && r < rows && c >= 0 && c < cols else { return }
        g[r][c] = ch
    }

    private static func set(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        setRaw(&g, si(Double(r)), si(Double(c)), ch)
    }

    private static func fillEllipse(
        _ g: inout [[Character]],
        cx: Double, cy: Double, rx: Double, ry: Double,
        fill: Character = "B", hi: Character? = "L", sh: Character? = "S", outline: Character? = "O"
    ) {
        let rcx = sx(cx), rcy = sy(cy)
        let rrx = rx * scale, rry = ry * scale
        let minX = max(0, Int(floor(rcx - rrx - 1.5)))
        let maxX = min(cols - 1, Int(ceil(rcx + rrx + 1.5)))
        let minY = max(0, Int(floor(rcy - rry - 1.5)))
        let maxY = min(rows - 1, Int(ceil(rcy + rry + 1.5)))
        guard minX <= maxX && minY <= maxY else { return }

        if let o = outline {
            let orx = rrx + 0.95, ory = rry + 0.95
            for y in minY...maxY {
                for x in minX...maxX {
                    let dx = (Double(x) - rcx) / orx
                    let dy = (Double(y) - rcy) / ory
                    if dx * dx + dy * dy <= 1.0 {
                        let ix = (Double(x) - rcx) / max(rrx, 0.2)
                        let iy = (Double(y) - rcy) / max(rry, 0.2)
                        if ix * ix + iy * iy > 1.0 { setRaw(&g, y, x, o) }
                    }
                }
            }
        }
        for y in minY...maxY {
            for x in minX...maxX {
                let dx = (Double(x) - rcx) / max(rrx, 0.2)
                let dy = (Double(y) - rcy) / max(rry, 0.2)
                if dx * dx + dy * dy <= 1.0 {
                    var ch = fill
                    if let hi, dy < -0.35 && dx < 0.45 { ch = hi }
                    else if let sh, dy > 0.42 { ch = sh }
                    setRaw(&g, y, x, ch)
                }
            }
        }
    }

    private static func fillCapsule(
        _ g: inout [[Character]],
        x0: Double, y0: Double, x1: Double, y1: Double,
        radius: Double, fill: Character = "B", hi: Character? = "L", sh: Character? = "S", outline: Character? = "O"
    ) {
        let rx0 = sx(x0), ry0 = sy(y0), rx1 = sx(x1), ry1 = sy(y1)
        let rr = radius * scale
        let pad = rr + 1.8
        let minX = max(0, Int(floor(min(rx0, rx1) - pad)))
        let maxX = min(cols - 1, Int(ceil(max(rx0, rx1) + pad)))
        let minY = max(0, Int(floor(min(ry0, ry1) - pad)))
        let maxY = min(rows - 1, Int(ceil(max(ry0, ry1) + pad)))
        guard minX <= maxX && minY <= maxY else { return }
        let vx = rx1 - rx0, vy = ry1 - ry0
        let len2 = max(0.0001, vx * vx + vy * vy)

        for y in minY...maxY {
            for x in minX...maxX {
                let t = max(0.0, min(1.0, ((Double(x) - rx0) * vx + (Double(y) - ry0) * vy) / len2))
                let px = rx0 + vx * t, py = ry0 + vy * t
                let d = hypot(Double(x) - px, Double(y) - py)
                if d <= rr {
                    var ch = fill
                    if let hi, Double(y) < py - rr * 0.25 { ch = hi }
                    else if let sh, Double(y) > py + rr * 0.35 { ch = sh }
                    setRaw(&g, y, x, ch)
                } else if let o = outline, d <= rr + 0.95 {
                    if g[y][x] == "." || g[y][x] == "N" { setRaw(&g, y, x, o) }
                }
            }
        }
    }

    private static func drawPinchedScruff(_ g: inout [[Character]], x: Double, y: Double, fill: Character = "B") {
        let cx = si(x), cy = si(y)
        setRaw(&g, cy - 3, cx, "O")
        setRaw(&g, cy - 2, cx - 1, "O"); setRaw(&g, cy - 2, cx, fill); setRaw(&g, cy - 2, cx + 1, "O")
        setRaw(&g, cy - 1, cx - 2, "O"); setRaw(&g, cy - 1, cx - 1, fill); setRaw(&g, cy - 1, cx, "L"); setRaw(&g, cy - 1, cx + 1, fill); setRaw(&g, cy - 1, cx + 2, "O")
        setRaw(&g, cy, cx - 3, "O"); setRaw(&g, cy, cx - 2, fill); setRaw(&g, cy, cx - 1, fill); setRaw(&g, cy, cx, "L"); setRaw(&g, cy, cx + 1, fill); setRaw(&g, cy, cx + 2, fill); setRaw(&g, cy, cx + 3, "O")
    }

    private static func drawSurprisedEyes(_ g: inout [[Character]], lx: Double, rx: Double, y: Double, phase: Double) {
        let blink = sin(phase * 0.9) > 0.94
        let ly = si(y), lxi = si(lx), rxi = si(rx)
        if blink {
            for dx in -1...1 { setRaw(&g, ly, lxi + dx, "O") }
            for dx in -1...1 { setRaw(&g, ly, rxi + dx, "O") }
        } else {
            // Crisp 3x3 startled eyes with bright catchlight
            for eyeX in [lxi, rxi] {
                for dy in -1...1 {
                    for dx in -1...1 {
                        if abs(dx) == 1 && abs(dy) == 1 { continue }
                        setRaw(&g, ly + dy, eyeX + dx, "E")
                    }
                }
                setRaw(&g, ly - 1, eyeX - 1, "W")
                setRaw(&g, ly - 1, eyeX, "W")
            }
        }
    }


    // MARK: Tiger — Big Cat Scruff-Locked Reflex (大猫后颈封印)

    private static func renderLiftedTiger(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.5
        let botX = anchorX + swing * 9.0
        let tailX = botX + swing * 4.5 + sin(phase * 2.0) * 3.0

        fillCapsule(&g, x0: botX - 2.0, y0: 36.0, x1: tailX - 5.0, y1: 43.0, radius: 1.6, fill: "B", hi: "L", sh: "S")
        fillCapsule(&g, x0: anchorX, y0: 15.0, x1: botX, y1: 34.5, radius: 6.2, fill: "B", hi: "L", sh: "B")
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 27.5, rx: 3.6, ry: 7.0, fill: "W", hi: nil, sh: nil, outline: nil)
        // Bold tiger stripes along hanging sides
        for r in [19, 23, 27, 31] {
            let cx = Int(round(anchorX + swing * Double(r - 12) * 0.36))
            set(&g, r, cx - 5, "S"); set(&g, r, cx - 4, "S")
            set(&g, r, cx + 4, "S"); set(&g, r, cx + 5, "S")
        }

        // Big helpless dangling paws
        let w = sin(phase * 2.4) * 1.0
        fillCapsule(&g, x0: midX - 5.2, y0: 21.0, x1: midX - 3.6, y1: 27.0 + w, radius: 2.0, fill: "B", hi: "L", sh: "W")
        fillCapsule(&g, x0: midX + 5.2, y0: 21.0, x1: midX + 3.6, y1: 27.0 - w, radius: 2.0, fill: "B", hi: "L", sh: "W")
        fillCapsule(&g, x0: botX - 4.0, y0: 35.5, x1: botX - 3.2, y1: 42.0 - w, radius: 2.0, fill: "B", hi: "L", sh: "W")
        fillCapsule(&g, x0: botX + 4.0, y0: 35.5, x1: botX + 3.2, y1: 42.0 + w, radius: 2.0, fill: "B", hi: "L", sh: "W")

        drawPinchedScruff(&g, x: anchorX, y: 8.5, fill: "B")
        let hx = anchorX + swing * 1.4, hy = 13.5
        // Flattened round ears
        fillEllipse(&g, cx: hx - 6.0, cy: hy - 2.2, rx: 2.2, ry: 1.8, fill: "B", hi: "P", sh: "S")
        fillEllipse(&g, cx: hx + 6.0, cy: hy - 2.2, rx: 2.2, ry: 1.8, fill: "B", hi: "P", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy, rx: 6.5, ry: 5.2, fill: "B", hi: "L", sh: "B")
        fillEllipse(&g, cx: hx, cy: hy + 2.2, rx: 3.6, ry: 2.0, fill: "W", hi: nil, sh: nil, outline: nil)
        // Forehead "王" stripe
        let hxi = Int(round(hx)), hyi = Int(round(hy))
        set(&g, hyi - 3, hxi - 1, "S"); set(&g, hyi - 3, hxi, "S"); set(&g, hyi - 3, hxi + 1, "S")
        set(&g, hyi - 2, hxi, "S")
        drawSurprisedEyes(&g, lx: hx - 2.6, rx: hx + 2.0, y: hy, phase: phase)
        set(&g, hyi + 1, hxi, "P")
    }

    // MARK: Dog (Shiba Inu) — Airplane Ears + Air-Paddling (飞机耳 + 凌空狗刨)

    private static func renderLiftedDog(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.2
        let botX = anchorX + swing * 8.5

        // Curly Shiba tail wagging fast behind
        let wag = sin(phase * 5.0) * 2.0
        fillEllipse(&g, cx: botX - 5.5 + wag * 0.4, cy: 33.0, rx: 3.2, ry: 3.0, fill: "B", hi: "L", sh: "W")

        // Plump Shiba torso
        fillCapsule(&g, x0: anchorX, y0: 15.0, x1: botX, y1: 33.5, radius: 5.8, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 27.0, rx: 3.6, ry: 6.5, fill: "W", hi: nil, sh: nil, outline: nil)

        // Red collar + swinging gold bell
        let cy = 18.5
        fillCapsule(&g, x0: anchorX - 4.8 + swing * 2.0, y0: cy, x1: anchorX + 4.8 + swing * 2.0, y1: cy, radius: 1.1, fill: "R", hi: "R", sh: "R", outline: "O")
        fillEllipse(&g, cx: anchorX + swing * 3.2, cy: cy + 2.0, rx: 1.4, ry: 1.4, fill: "A", hi: "W", sh: "A")

        // Frantic air-paddling paws (凌空狗刨)!
        let pad1 = sin(phase * 6.5) * 3.0
        let pad2 = cos(phase * 6.5) * 3.0
        fillCapsule(&g, x0: midX - 5.0, y0: 21.5, x1: midX - 7.5, y1: 24.5 + pad1, radius: 1.7, fill: "W", hi: nil, sh: "M")
        fillCapsule(&g, x0: midX + 5.0, y0: 21.5, x1: midX + 7.5, y1: 24.5 - pad1, radius: 1.7, fill: "W", hi: nil, sh: "M")
        fillCapsule(&g, x0: botX - 3.8, y0: 34.5, x1: botX - 5.5, y1: 40.0 + pad2, radius: 1.8, fill: "W", hi: nil, sh: "M")
        fillCapsule(&g, x0: botX + 3.8, y0: 34.5, x1: botX + 5.5, y1: 40.0 - pad2, radius: 1.8, fill: "W", hi: nil, sh: "M")

        drawPinchedScruff(&g, x: anchorX, y: 8.5, fill: "B")
        let hx = anchorX + swing * 1.4, hy = 13.5
        // Iconic Shiba airplane ears!
        fillCapsule(&g, x0: hx - 4.5, y0: hy - 2.5, x1: hx - 9.2, y1: hy - 1.2, radius: 1.6, fill: "B", hi: "L", sh: "S")
        fillCapsule(&g, x0: hx + 4.5, y0: hy - 2.5, x1: hx + 9.2, y1: hy - 1.2, radius: 1.6, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy, rx: 6.2, ry: 5.0, fill: "B", hi: "L", sh: "B")
        fillEllipse(&g, cx: hx, cy: hy + 2.0, rx: 4.2, ry: 2.6, fill: "W", hi: nil, sh: nil, outline: nil)
        drawSurprisedEyes(&g, lx: hx - 2.4, rx: hx + 1.8, y: hy - 0.5, phase: phase)
        // Little pink panting tongue
        set(&g, Int(round(hy + 1.5)), Int(round(hx)), "O")
        set(&g, Int(round(hy + 2.8)), Int(round(hx)), "P")
    }

    // MARK: Rabbit — Drooping Ears + Kicking Big Hind Feet (垂耳 + 扑腾大长腿)

    private static func renderLiftedRabbit(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.0
        let botX = anchorX + swing * 8.2

        // Fluffy cotton tail behind
        fillEllipse(&g, cx: botX - 5.0, cy: 33.0, rx: 2.8, ry: 2.8, fill: "W", hi: "L", sh: "M")

        // Round bunny body
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 27.5, rx: 6.2, ry: 8.2, fill: "B", hi: "L", sh: "M")

        // Tiny front paws tucked nervously near chest
        fillEllipse(&g, cx: midX - 2.2, cy: 23.0, rx: 1.6, ry: 1.4, fill: "W", hi: "L", sh: "M")
        fillEllipse(&g, cx: midX + 2.2, cy: 23.0, rx: 1.6, ry: 1.4, fill: "W", hi: "L", sh: "M")

        // Big hind feet kicking energetically in mid-air!
        let kick = sin(phase * 7.0) * 3.5
        fillCapsule(&g, x0: botX - 3.2, y0: 34.5, x1: botX - 5.2, y1: 41.5 + kick, radius: 2.1, fill: "W", hi: "L", sh: "P")
        fillCapsule(&g, x0: botX + 3.2, y0: 34.5, x1: botX + 5.2, y1: 41.5 - kick, radius: 2.1, fill: "W", hi: "L", sh: "P")

        drawPinchedScruff(&g, x: anchorX, y: 9.0, fill: "B")
        let hx = anchorX + swing * 1.4, hy = 15.0
        // Long floppy drooping ears swaying with momentum!
        fillCapsule(&g, x0: hx - 3.8, y0: hy - 3.0, x1: hx - 7.8 + swing * 2.5, y1: hy + 6.5, radius: 1.9, fill: "B", hi: "P", sh: "M")
        fillCapsule(&g, x0: hx + 3.8, y0: hy - 3.0, x1: hx + 7.8 + swing * 2.5, y1: hy + 6.5, radius: 1.9, fill: "B", hi: "P", sh: "M")
        fillEllipse(&g, cx: hx, cy: hy, rx: 5.5, ry: 4.8, fill: "B", hi: "L", sh: "M")
        drawSurprisedEyes(&g, lx: hx - 2.2, rx: hx + 1.6, y: hy, phase: phase)
        set(&g, Int(round(hy + 1.5)), Int(round(hx)), "P")
    }

    // MARK: Rat — Clinging Tightly to Golden Cheese + Kicking Tiny Feet (死抱奶酪蹬短腿)

    private static func renderLiftedRat(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.2
        let botX = anchorX + swing * 8.5

        // Long pink tail dangling & curling
        let tw = sin(phase * 3.0) * 3.0
        fillCapsule(&g, x0: botX, y0: 33.0, x1: botX + swing * 4.0 + tw, y1: 44.5, radius: 0.9, fill: "P", hi: "P", sh: "P", outline: "O")

        // Plump grey mouse body
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 26.5, rx: 5.8, ry: 7.5, fill: "B", hi: "L", sh: "S")

        // Frantic kicking tiny pink feet
        let k = sin(phase * 7.5) * 2.4
        fillCapsule(&g, x0: botX - 2.8, y0: 33.0, x1: botX - 4.2, y1: 37.5 + k, radius: 1.2, fill: "P", hi: nil, sh: nil)
        fillCapsule(&g, x0: botX + 2.8, y0: 33.0, x1: botX + 4.2, y1: 37.5 - k, radius: 1.2, fill: "P", hi: nil, sh: nil)

        // Hugged golden cheese wedge right on its belly (native 64x64)!
        let chX = si(midX), chY = si(26.0)
        for dy in -3...3 {
            for dx in -4...4 where abs(dx) + max(0, -dy) <= 4 {
                let hole = (dx == 0 && dy == 0) || (dx == 2 && dy == 1)
                setRaw(&g, chY + dy, chX + dx, hole ? "S" : (dy == -3 ? "L" : "A"))
            }
        }
        // Little paws clutching the cheese
        fillEllipse(&g, cx: midX - 3.2, cy: 26.0, rx: 1.4, ry: 1.2, fill: "P", hi: nil, sh: nil)
        fillEllipse(&g, cx: midX + 3.2, cy: 26.0, rx: 1.4, ry: 1.2, fill: "P", hi: nil, sh: nil)

        drawPinchedScruff(&g, x: anchorX, y: 9.0, fill: "B")
        let hx = anchorX + swing * 1.4, hy = 15.0
        // Huge iconic round mouse ears
        fillEllipse(&g, cx: hx - 5.2, cy: hy - 3.2, rx: 3.2, ry: 3.2, fill: "B", hi: "P", sh: "P")
        fillEllipse(&g, cx: hx + 5.2, cy: hy - 3.2, rx: 3.2, ry: 3.2, fill: "B", hi: "P", sh: "P")
        fillEllipse(&g, cx: hx, cy: hy, rx: 5.2, ry: 4.5, fill: "B", hi: "L", sh: "S")
        drawSurprisedEyes(&g, lx: hx - 2.0, rx: hx + 1.6, y: hy, phase: phase)
        set(&g, Int(round(hy + 1.8)), Int(round(hx)), "P")
    }

    // MARK: Ox — Heavy Stoic Dangle + Exasperated Nose Puffs (稳重垂挂 + 无奈喷白气)

    private static func renderLiftedOx(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 3.0 // heavier -> smaller swing
        let botX = anchorX + swing * 6.0

        fillCapsule(&g, x0: botX - 4.0, y0: 35.0, x1: botX - 6.5, y1: 42.5, radius: 1.0, fill: "S", hi: nil, sh: "S")
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 28.0, rx: 7.5, ry: 8.8, fill: "B", hi: "L", sh: "S")

        // Four heavy dangling hooves
        let w = sin(phase * 1.8) * 1.0
        fillCapsule(&g, x0: midX - 6.0, y0: 23.0, x1: midX - 6.5, y1: 29.0 + w, radius: 1.8, fill: "S", hi: "B", sh: "O")
        fillCapsule(&g, x0: midX + 6.0, y0: 23.0, x1: midX + 6.5, y1: 29.0 - w, radius: 1.8, fill: "S", hi: "B", sh: "O")
        fillCapsule(&g, x0: botX - 4.2, y0: 35.5, x1: botX - 4.5, y1: 42.0 - w, radius: 1.9, fill: "S", hi: "B", sh: "O")
        fillCapsule(&g, x0: botX + 4.2, y0: 35.5, x1: botX + 4.5, y1: 42.0 + w, radius: 1.9, fill: "S", hi: "B", sh: "O")

        drawPinchedScruff(&g, x: anchorX, y: 8.0, fill: "B")
        let hx = anchorX + swing * 1.1, hy = 14.5
        // Curved golden horns + drooping ears
        fillCapsule(&g, x0: hx - 4.2, y0: hy - 3.5, x1: hx - 8.2, y1: hy - 6.5, radius: 1.4, fill: "A", hi: "W", sh: "A")
        fillCapsule(&g, x0: hx + 4.2, y0: hy - 3.5, x1: hx + 8.2, y1: hy - 6.5, radius: 1.4, fill: "A", hi: "W", sh: "A")
        fillEllipse(&g, cx: hx - 6.5, cy: hy - 0.5, rx: 2.2, ry: 1.3, fill: "B", hi: "P", sh: "S")
        fillEllipse(&g, cx: hx + 6.5, cy: hy - 0.5, rx: 2.2, ry: 1.3, fill: "B", hi: "P", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy, rx: 6.4, ry: 5.2, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy + 2.5, rx: 4.5, ry: 2.4, fill: "P", hi: "W", sh: "P")
        drawSurprisedEyes(&g, lx: hx - 2.6, rx: hx + 2.0, y: hy - 0.8, phase: phase)
        // Exasperated steam puffs from nostrils!
        let puff = sin(phase * 2.5) * 1.5
        fillEllipse(&g, cx: hx - 5.5 - abs(puff), cy: hy + 3.0, rx: 1.6, ry: 1.2, fill: "C", hi: nil, sh: nil, outline: nil)
        fillEllipse(&g, cx: hx + 5.5 + abs(puff), cy: hy + 3.0, rx: 1.6, ry: 1.2, fill: "C", hi: nil, sh: nil, outline: nil)
    }

    // MARK: Snake — Dangling Jade Ribbon Swinging Wide (翡翠丝带左右大摆荡)

    private static func renderLiftedSnake(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let anchorY = 11.0
        drawPinchedScruff(&g, x: anchorX, y: anchorY - 1.5, fill: "B")

        // Multi-node pendulum ribbon hanging from mid-neck down to tail tip
        let count = 26
        for i in stride(from: count - 1, through: 0, by: -1) {
            let t = Double(i) / Double(count - 1) // 0 = neck, 1 = tail tip
            let sx = anchorX + swing * t * 14.0 + sin(phase * 2.8 - t * 3.8) * (1.2 + t * 4.5)
            let sy = anchorY + 2.0 + t * 30.0
            let r = max(1.1, 3.3 * (1.0 - t * 0.65))
            fillEllipse(&g, cx: sx, cy: sy, rx: r, ry: r, fill: (i % 3 == 0) ? "L" : "B", hi: "L", sh: "S")
        }
        // Curious tilted head poking up near pinch point with flicking red tongue
        let hx = anchorX + 4.5 + swing * 2.0, hy = anchorY + 2.5
        fillEllipse(&g, cx: hx, cy: hy, rx: 4.8, ry: 3.8, fill: "B", hi: "L", sh: "S")
        drawSurprisedEyes(&g, lx: hx - 1.5, rx: hx + 1.8, y: hy - 0.5, phase: phase)
        if sin(phase * 4.0) > -0.2 {
            let tx = Int(round(hx + 5.0)), ty = Int(round(hy + 1.0))
            set(&g, ty, tx, "R"); set(&g, ty - 1, tx + 1, "R"); set(&g, ty + 1, tx + 1, "R")
        }
    }

    // MARK: Horse — Air-Trotting Long Legs & Flowing Mane (凌空踏步 + 鬃毛飞扬)

    private static func renderLiftedHorse(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.0
        let botX = anchorX + swing * 8.5

        // Flowing dark tail sweeping with swing
        fillCapsule(&g, x0: botX - 4.0, y0: 33.0, x1: botX - 8.0 + swing * 4.0, y1: 43.0, radius: 1.9, fill: "S", hi: "O", sh: "S")

        // Tall torso
        fillCapsule(&g, x0: anchorX, y0: 15.0, x1: botX, y1: 32.0, radius: 5.5, fill: "B", hi: "L", sh: "S")

        // 4 long air-trotting legs with dark hooves
        let k1 = sin(phase * 5.2) * 3.2
        let k2 = cos(phase * 5.2) * 3.2
        fillCapsule(&g, x0: midX - 4.2, y0: 21.0, x1: midX - 6.8, y1: 28.5 + k1, radius: 1.4, fill: "B", hi: "L", sh: "S")
        fillCapsule(&g, x0: midX + 4.2, y0: 21.0, x1: midX + 6.8, y1: 28.5 - k1, radius: 1.4, fill: "B", hi: "L", sh: "S")
        fillCapsule(&g, x0: botX - 3.2, y0: 33.0, x1: botX - 5.0, y1: 42.5 + k2, radius: 1.5, fill: "B", hi: "L", sh: "S")
        fillCapsule(&g, x0: botX + 3.2, y0: 33.0, x1: botX + 5.0, y1: 42.5 - k2, radius: 1.5, fill: "B", hi: "L", sh: "S")

        drawPinchedScruff(&g, x: anchorX, y: 8.0, fill: "S")
        let hx = anchorX + swing * 1.4, hy = 13.5
        // Flowing mane tufts
        fillCapsule(&g, x0: hx - 4.5, y0: hy - 2.0, x1: hx - 8.5 + swing * 2.0, y1: hy + 2.5, radius: 1.6, fill: "S", hi: nil, sh: "S")
        // Pointed horse ears & long snout
        fillCapsule(&g, x0: hx - 2.8, y0: hy - 3.5, x1: hx - 4.2, y1: hy - 6.5, radius: 1.1, fill: "B", hi: "L", sh: "S")
        fillCapsule(&g, x0: hx + 2.8, y0: hy - 3.5, x1: hx + 4.2, y1: hy - 6.5, radius: 1.1, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy + 0.8, rx: 5.0, ry: 5.5, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy + 3.5, rx: 3.0, ry: 2.0, fill: "W", hi: nil, sh: nil, outline: nil)
        drawSurprisedEyes(&g, lx: hx - 2.0, rx: hx + 1.5, y: hy - 1.0, phase: phase)
    }

    // MARK: Goat — Fluffy Dangling Cloud Puff + Falling Wool Flakes (拎起一团小云朵)

    private static func renderLiftedGoat(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.0
        let botX = anchorX + swing * 8.0

        // Dangling little black hooves
        let w = sin(phase * 3.0) * 1.4
        fillCapsule(&g, x0: botX - 3.8, y0: 33.5, x1: botX - 4.5, y1: 40.5 + w, radius: 1.4, fill: "S", hi: nil, sh: "O")
        fillCapsule(&g, x0: botX + 3.8, y0: 33.5, x1: botX + 4.5, y1: 40.5 - w, radius: 1.4, fill: "S", hi: nil, sh: "O")
        fillCapsule(&g, x0: midX - 5.5, y0: 23.5, x1: midX - 6.8, y1: 28.5 - w, radius: 1.3, fill: "S", hi: nil, sh: "O")
        fillCapsule(&g, x0: midX + 5.5, y0: 23.5, x1: midX + 6.8, y1: 28.5 + w, radius: 1.3, fill: "S", hi: nil, sh: "O")

        // Scalloped cloud-wool body puffs
        fillEllipse(&g, cx: midX, cy: 24.5, rx: 7.2, ry: 6.2, fill: "W", hi: "W", sh: "M")
        fillEllipse(&g, cx: botX, cy: 31.5, rx: 6.8, ry: 5.4, fill: "W", hi: "W", sh: "M")
        fillEllipse(&g, cx: midX - 4.5, cy: 28.0, rx: 3.6, ry: 3.6, fill: "W", hi: "W", sh: "M")
        fillEllipse(&g, cx: midX + 4.5, cy: 28.0, rx: 3.6, ry: 3.6, fill: "W", hi: "W", sh: "M")

        // Floating little wool flakes drifting down
        let f1 = Int(phase * 3.0) % 8
        set(&g, 35 + f1, Int(round(botX - 9.0)), "W")
        set(&g, 33 + ((f1 + 4) % 8), Int(round(botX + 9.0)), "W")

        drawPinchedScruff(&g, x: anchorX, y: 8.5, fill: "W")
        let hx = anchorX + swing * 1.4, hy = 14.5
        fillCapsule(&g, x0: hx - 3.2, y0: hy - 3.5, x1: hx - 6.0, y1: hy - 5.8, radius: 1.2, fill: "A", hi: "A", sh: "S")
        fillCapsule(&g, x0: hx + 3.2, y0: hy - 3.5, x1: hx + 6.0, y1: hy - 5.8, radius: 1.2, fill: "A", hi: "A", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy, rx: 5.2, ry: 4.5, fill: "B", hi: "L", sh: "S")
        drawSurprisedEyes(&g, lx: hx - 2.0, rx: hx + 1.5, y: hy, phase: phase)
    }

    // MARK: Monkey — Playful Dangling Limbs & Curled Hook Tail (俏皮抓头 + 长尾乱勾)

    private static func renderLiftedMonkey(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.5
        let botX = anchorX + swing * 9.2

        // Long curled tail hooking playfully below
        let tw = sin(phase * 3.5) * 3.2
        fillCapsule(&g, x0: botX - 2.0, y0: 34.0, x1: botX - 6.0 + tw, y1: 42.5, radius: 1.3, fill: "B", hi: "L", sh: "S")
        fillCapsule(&g, x0: botX - 6.0 + tw, y0: 42.5, x1: botX - 2.0 + tw, y1: 44.5, radius: 1.2, fill: "B", hi: "L", sh: "S")

        fillCapsule(&g, x0: anchorX, y0: 16.0, x1: botX, y1: 33.5, radius: 5.2, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 26.5, rx: 3.2, ry: 5.5, fill: "W", hi: nil, sh: nil, outline: nil)

        // One hand reaching up to scratch head, other arm & legs flailing
        let kick = sin(phase * 5.8) * 3.0
        fillCapsule(&g, x0: midX - 4.5, y0: 21.0, x1: anchorX - 6.0, y1: 12.5, radius: 1.5, fill: "B", hi: "L", sh: "W")
        fillCapsule(&g, x0: midX + 4.5, y0: 21.0, x1: midX + 8.5, y1: 24.0 + kick, radius: 1.5, fill: "B", hi: "L", sh: "W")
        fillCapsule(&g, x0: botX - 3.0, y0: 34.0, x1: botX - 4.8, y1: 41.0 + kick, radius: 1.6, fill: "B", hi: "L", sh: "W")
        fillCapsule(&g, x0: botX + 3.0, y0: 34.0, x1: botX + 4.8, y1: 41.0 - kick, radius: 1.6, fill: "B", hi: "L", sh: "W")

        drawPinchedScruff(&g, x: anchorX, y: 8.5, fill: "B")
        let hx = anchorX + swing * 1.4, hy = 14.0
        fillEllipse(&g, cx: hx - 5.8, cy: hy, rx: 2.2, ry: 2.2, fill: "B", hi: "W", sh: "S")
        fillEllipse(&g, cx: hx + 5.8, cy: hy, rx: 2.2, ry: 2.2, fill: "B", hi: "W", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy, rx: 5.5, ry: 4.8, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy + 0.8, rx: 4.0, ry: 3.2, fill: "W", hi: nil, sh: nil, outline: nil)
        // Golden headband circlet!
        fillCapsule(&g, x0: hx - 3.6, y0: hy - 3.2, x1: hx + 3.6, y1: hy - 3.2, radius: 0.7, fill: "A", hi: "W", sh: "A", outline: nil)
        drawSurprisedEyes(&g, lx: hx - 2.0, rx: hx + 1.5, y: hy, phase: phase)
    }

    // MARK: Rooster — Flapping Wings + Falling Colorful Feathers (扑棱双翅掉彩羽)

    private static func renderLiftedRooster(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 4.0
        let botX = anchorX + swing * 7.5
        let flap = sin(phase * 9.0) * 4.2

        // Colorful tail feathers dangling behind
        fillCapsule(&g, x0: botX - 2.0, y0: 33.0, x1: botX - 7.5, y1: 39.0, radius: 1.6, fill: "G", hi: "T", sh: "G")
        fillCapsule(&g, x0: botX + 1.0, y0: 33.0, x1: botX + 6.5, y1: 39.5, radius: 1.6, fill: "T", hi: "G", sh: "T")

        // Flapping wings on both sides!
        fillCapsule(&g, x0: midX - 5.5, y0: 25.0, x1: midX - 12.5, y1: 22.0 + flap, radius: 2.4, fill: "B", hi: "W", sh: "S")
        fillCapsule(&g, x0: midX + 5.5, y0: 25.0, x1: midX + 12.5, y1: 22.0 + flap, radius: 2.4, fill: "B", hi: "W", sh: "S")

        // Plump body & kicking golden claws
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 27.5, rx: 6.2, ry: 7.4, fill: "B", hi: "L", sh: "S")
        let k = sin(phase * 7.5) * 2.5
        fillCapsule(&g, x0: botX - 2.5, y0: 34.5, x1: botX - 3.5, y1: 41.0 + k, radius: 1.1, fill: "A", hi: nil, sh: "A")
        fillCapsule(&g, x0: botX + 2.5, y0: 34.5, x1: botX + 3.5, y1: 41.0 - k, radius: 1.1, fill: "A", hi: nil, sh: "A")

        // Floating detached feathers!
        let fOff = Int(phase * 4.0) % 10
        set(&g, 28 + fOff, Int(round(midX - 13.0)), "R")
        set(&g, 30 + ((fOff + 5) % 10), Int(round(midX + 13.0)), "G")

        drawPinchedScruff(&g, x: anchorX, y: 8.0, fill: "R")
        let hx = anchorX + swing * 1.4, hy = 15.0
        // Red comb & wattle
        fillEllipse(&g, cx: hx, cy: hy - 5.0, rx: 3.4, ry: 2.0, fill: "R", hi: "R", sh: "R")
        fillEllipse(&g, cx: hx, cy: hy, rx: 4.8, ry: 4.4, fill: "B", hi: "L", sh: "M")
        // Golden beak
        set(&g, Int(round(hy + 1.0)), Int(round(hx)), "A")
        set(&g, Int(round(hy + 2.0)), Int(round(hx)), "A")
        set(&g, Int(round(hy + 3.2)), Int(round(hx)), "R")
        drawSurprisedEyes(&g, lx: hx - 2.0, rx: hx + 1.5, y: hy - 0.5, phase: phase)
    }

    // MARK: Pig — Plump Wiggling Belly & Frantic Trotters (圆滚滚扑腾小短蹄)

    private static func renderLiftedPig(_ g: inout [[Character]], swing: Double, phase: Double) {
        let anchorX = 24.0
        let midX = anchorX + swing * 3.8
        let botX = anchorX + swing * 7.5

        // Plump round pink body
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 27.5, rx: 7.8, ry: 8.6, fill: "B", hi: "L", sh: "S")
        fillEllipse(&g, cx: (midX + botX) * 0.5, cy: 28.5, rx: 4.8, ry: 5.5, fill: "W", hi: nil, sh: nil, outline: nil)

        // Four short frantic wiggling trotters!
        let w = sin(phase * 7.5) * 2.2
        fillCapsule(&g, x0: midX - 6.5, y0: 23.0, x1: midX - 9.0, y1: 25.0 + w, radius: 1.5, fill: "P", hi: "B", sh: "S")
        fillCapsule(&g, x0: midX + 6.5, y0: 23.0, x1: midX + 9.0, y1: 25.0 - w, radius: 1.5, fill: "P", hi: "B", sh: "S")
        fillCapsule(&g, x0: botX - 4.0, y0: 35.0, x1: botX - 5.5, y1: 39.5 - w, radius: 1.6, fill: "P", hi: "B", sh: "S")
        fillCapsule(&g, x0: botX + 4.0, y0: 35.0, x1: botX + 5.5, y1: 39.5 + w, radius: 1.6, fill: "P", hi: "B", sh: "S")

        drawPinchedScruff(&g, x: anchorX, y: 8.5, fill: "B")
        let hx = anchorX + swing * 1.3, hy = 15.0
        // Floppy pink ears
        fillEllipse(&g, cx: hx - 6.0, cy: hy - 1.5, rx: 2.5, ry: 1.8, fill: "B", hi: "P", sh: "S")
        fillEllipse(&g, cx: hx + 6.0, cy: hy - 1.5, rx: 2.5, ry: 1.8, fill: "B", hi: "P", sh: "S")
        fillEllipse(&g, cx: hx, cy: hy, rx: 6.2, ry: 5.0, fill: "B", hi: "L", sh: "S")
        // Signature flat pink snout
        fillEllipse(&g, cx: hx, cy: hy + 1.8, rx: 3.0, ry: 1.9, fill: "P", hi: "W", sh: "S")
        set(&g, Int(round(hy + 1.8)), Int(round(hx - 1.0)), "O")
        set(&g, Int(round(hy + 1.8)), Int(round(hx + 1.0)), "O")
        drawSurprisedEyes(&g, lx: hx - 2.6, rx: hx + 2.0, y: hy - 1.2, phase: phase)
    }
}

// MARK: - 2. Signature Stage Entrance & Exit Choreography (11 Non-Dragon Zodiacs, 64x64)

enum PetStageComposer {
    static let cols = 64
    static let rows = 64
    private static let scale: Double = 64.0 / 48.0

    @inline(__always) private static func sx(_ x: Double) -> Double { x * scale }
    @inline(__always) private static func sy(_ y: Double) -> Double { y * scale }
    @inline(__always) private static func si(_ v: Double) -> Int { Int(round(v * scale)) }

    /// Composes a dramatic, species-specific stage entrance or exit scene (`progress`: 0.0 -> 1.0).
    static func grid(
        for theme: PixelPetTheme,
        isEntrance: Bool,
        progress: Double,
        phase: Double
    ) -> [[Character]] {
        let t = max(0.0, min(1.0, progress))
        // `u` runs 0 (off-stage / hidden) -> 1 (fully on-stage)
        let u = isEntrance ? t : (1.0 - t)
        let easeOut = 1.0 - pow(1.0 - u, 3.0)
        let mistPulse = sin(t * .pi)

        var g = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)

        // Translucent backdrop stage mist halo ("N") framing the entrance/exit
        if theme != .zodiacDragon && mistPulse > 0.08 {
            fillDisc(&g, cx: 24.0, cy: 36.0, r: 12.5 * mistPulse, ch: "N")
            fillDisc(&g, cx: 14.0, cy: 38.5, r: 7.5 * mistPulse, ch: "N")
            fillDisc(&g, cx: 34.0, cy: 38.5, r: 7.5 * mistPulse, ch: "N")
        }

        // Pick a heroic signature posture for the pet during its entrance/exit!
        let heroPosture: PetActionPosture = isEntrance ? .signatureA : .signatureB
        let petBase = ProceduralPetComposer.grid(
            for: theme,
            state: .idle,
            phase: phase * 1.4,
            motion: PetMotionState(posture: heroPosture, speed: 0.8, breathScale: 1.0)
        )

        switch theme {
        case .zodiacRat:
            // 金光地洞开合：子鼠探耳跃出 / 纵身钻洞扬尘
            let holeRx = mistPulse * 11.5 + (u > 0.25 ? 4.5 : 0.0)
            drawGroundPortal(&g, cx: 24, cy: 42, rx: holeRx, ry: max(1.8, holeRx * 0.28), core: "O", rim: "A")
            let liftY = (1.0 - easeOut) * 26.0 - sin(u * .pi) * 9.0
            let clipY = 41
            blitScaled(&g, from: petBase, offsetX: 0, offsetY: liftY, scaleX: 0.72 + 0.28 * easeOut, scaleY: 0.72 + 0.28 * easeOut, maxDestY: clipY)
            // Golden sparkles & cheese crumbs popping from burrow
            drawBurstParticles(&g, cx: 24, cy: 40, radius: 14.0 * mistPulse, count: 8, phase: phase, chA: "A", chB: "W")

        case .zodiacOx:
            // 裂地雷蹄光柱 + 夯土烟尘 (native 64x64 solid beam)
            let beamW = Int(round(mistPulse * 11.0 * scale))
            if beamW > 0 {
                for ry in 5...56 {
                    for dx in -beamW...beamW {
                        let edge = abs(dx) >= beamW - 1
                        if (ry + dx + Int(phase * 6)) % 2 == 0 || !edge {
                            setRaw(&g, ry, 32 + dx, edge ? "A" : (abs(dx) < beamW / 2 ? "W" : "M"))
                        }
                    }
                }
            }
            let dropY = -(1.0 - easeOut) * 24.0
            let impactSquash = (isEntrance && t > 0.65) ? sin((t - 0.65) / 0.35 * .pi) * 0.14 : 0.0
            blitScaled(&g, from: petBase, offsetX: 0, offsetY: dropY, scaleX: 1.0 + impactSquash, scaleY: max(0.75, 1.0 - impactSquash))
            // Shockwave dust clouds on impact
            let waveR = mistPulse * 18.0
            drawDustRing(&g, cx: 24, cy: 42, rx: waveR, chA: "A", chB: "C")

        case .zodiacTiger:
            // 三道凌厉金色虎爪撕裂虚空 + 凌空扑落
            let pounceX = isEntrance ? -(1.0 - easeOut) * 22.0 : (1.0 - u) * 22.0
            let pounceY = -sin(u * .pi) * 14.0 - (1.0 - easeOut) * 12.0
            let sc = 0.45 + 0.55 * easeOut
            if u > 0.12 {
                blitScaled(&g, from: petBase, offsetX: pounceX, offsetY: pounceY, scaleX: sc, scaleY: sc)
            }
            // Three glowing diagonal claw slashes ripping across the stage!
            let slashProg = mistPulse
            if slashProg > 0.08 {
                for idx in -1...1 {
                    let ox = Double(idx) * 7.5
                    let oy = Double(idx) * 3.5
                    let len = 26.0 * slashProg
                    drawSlash(&g, x0: 11.0 + ox, y0: 12.0 + oy, x1: 11.0 + ox + len, y1: 12.0 + oy + len * 0.72, chCore: "W", chEdge: "A")
                }
            }
            drawBurstParticles(&g, cx: 24, cy: 28, radius: 16.0 * slashProg, count: 6, phase: phase, chA: "A", chB: "R")

        case .zodiacRabbit:
            // 满月光轮 + 桂花星瓣，从月轮优雅抛物线跃落
            let moonR = mistPulse * 13.5
            if moonR > 2.0 {
                drawMoonHalo(&g, cx: 24, cy: 18, r: moonR)
            }
            let arcY = -(1.0 - easeOut) * 22.0 - sin(u * .pi) * 10.0
            let sc = 0.35 + 0.65 * easeOut
            if u > 0.15 {
                blitScaled(&g, from: petBase, offsetX: 0, offsetY: arcY, scaleX: sc, scaleY: sc)
            }
            drawBurstParticles(&g, cx: 24, cy: 20, radius: 17.0 * mistPulse, count: 10, phase: phase, chA: "A", chB: "P")

        case .zodiacSnake:
            // 翡翠竹叶旋风 + 青雾太极环螺旋升起
            let swirl = mistPulse
            drawVortexRing(&g, cx: 24, cy: 38, rx: 16.0 * swirl, ry: 5.5 * swirl, phase: phase * 2.5, chA: "K", chB: "L")
            let spiralX = sin((1.0 - u) * .pi * 2.5) * 9.0 * (1.0 - u)
            let spiralY = (1.0 - easeOut) * 22.0
            let sc = 0.35 + 0.65 * easeOut
            if u > 0.10 {
                blitScaled(&g, from: petBase, offsetX: spiralX, offsetY: spiralY, scaleX: sc, scaleY: sc, maxDestY: 42)
            }
            // Swirling emerald bamboo leaves
            drawBurstParticles(&g, cx: 24, cy: 30, radius: 16.0 * swirl, count: 9, phase: phase * 1.6, chA: "G", chB: "L")

        case .zodiacHorse:
            // 赤焰烈日残影 + 飞扬红尘疾驰冲入
            let dashX = isEntrance ? -(1.0 - easeOut) * 32.0 : (1.0 - u) * 32.0
            let hopY = -sin(u * .pi) * 7.5
            // Fiery afterimage trail
            if mistPulse > 0.12 {
                let trailDir: Double = isEntrance ? -1.0 : 1.0
                for step in 1...4 {
                    let tx = 24.0 + dashX + trailDir * Double(step) * 5.0
                    let ty = 30.0 + hopY + sin(phase * 2.0 + Double(step)) * 2.5
                    fillDisc(&g, cx: tx, cy: ty, r: max(1.2, 4.5 - Double(step) * 0.7), ch: step % 2 == 0 ? "A" : "R")
                }
            }
            blitScaled(&g, from: petBase, offsetX: dashX, offsetY: hopY, scaleX: 1.0, scaleY: 1.0)
            drawDustRing(&g, cx: 24, cy: 42, rx: 16.0 * mistPulse, chA: "R", chB: "A")

        case .zodiacGoat:
            // 软绵祥云团绽开 + 三叶草花瓣轻盈弹跳
            let cloudR = mistPulse * 14.0
            if cloudR > 1.5 {
                drawPuffCloud(&g, cx: 24, cy: 28, r: cloudR)
            }
            let bounceY = -(1.0 - easeOut) * 16.0 - abs(sin(u * .pi * 2.0)) * 5.0 * (1.0 - u)
            let sc = 0.30 + 0.70 * easeOut
            if u > 0.18 {
                blitScaled(&g, from: petBase, offsetX: 0, offsetY: bounceY, scaleX: sc, scaleY: sc)
            }
            drawBurstParticles(&g, cx: 24, cy: 26, radius: 17.0 * mistPulse, count: 8, phase: phase, chA: "G", chB: "W")

        case .zodiacMonkey:
            // 金色筋斗云 + 金箍棒竖直光柱砸地溅金星
            let cloudX = isEntrance ? -(1.0 - easeOut) * 28.0 : (1.0 - u) * 28.0
            let cloudY = 39.0 - sin(u * .pi) * 8.0
            // Golden Somersault Cloud!
            drawGoldCloud(&g, cx: Int(round(24.0 + cloudX * 0.65)), cy: Int(round(cloudY)), scale: 0.6 + 0.5 * mistPulse)
            // Golden Ruyi Staff vertical beam flash (native 64x64 solid beam)
            if mistPulse > 0.35 {
                for ry in 5...56 {
                    setRaw(&g, ry, 32, "W")
                    setRaw(&g, ry, 31, "A"); setRaw(&g, ry, 33, "A")
                }
            }
            let flipY = -(1.0 - easeOut) * 22.0 - sin(u * .pi) * 12.0
            let sc = 0.45 + 0.55 * easeOut
            if u > 0.12 {
                blitScaled(&g, from: petBase, offsetX: cloudX * 0.5, offsetY: flipY, scaleX: sc, scaleY: sc)
            }
            drawBurstParticles(&g, cx: 24, cy: 36, radius: 16.0 * mistPulse, count: 10, phase: phase * 1.8, chA: "A", chB: "R")

        case .zodiacRooster:
            // 万道朝阳金光射线 + 漫天五彩羽毛
            let rayIntensity = mistPulse
            if rayIntensity > 0.10 {
                for k in 0..<9 {
                    let ang = -.pi + Double(k) * (.pi / 8.0)
                    let len = 22.0 * rayIntensity
                    drawSlash(&g, x0: 24, y0: 32, x1: 24.0 + cos(ang) * len, y1: 32.0 + sin(ang) * len, chCore: "A", chEdge: "W")
                }
            }
            let glideY = -(1.0 - easeOut) * 20.0
            let sc = 0.40 + 0.60 * easeOut
            if u > 0.15 {
                blitScaled(&g, from: petBase, offsetX: 0, offsetY: glideY, scaleX: sc, scaleY: sc)
            }
            drawBurstParticles(&g, cx: 24, cy: 26, radius: 18.0 * rayIntensity, count: 10, phase: phase, chA: "R", chB: "G")

        case .zodiacDog:
            // 暖橘灯笼光晕 + 金色梅花脚印星光疾奔急刹
            let lanternGlow = mistPulse
            if lanternGlow > 0.15 {
                fillDisc(&g, cx: 24, cy: 14, r: 6.0 * lanternGlow, ch: "A")
                fillDisc(&g, cx: 24, cy: 14, r: 3.2 * lanternGlow, ch: "W")
            }
            let runX = isEntrance ? -(1.0 - easeOut) * 28.0 : (1.0 - u) * 28.0
            let hopY = -abs(sin(u * .pi * 3.0)) * 4.0 * (1.0 - u)
            blitScaled(&g, from: petBase, offsetX: runX, offsetY: hopY, scaleX: 1.0, scaleY: 1.0)
            // Sparkling golden pawprint trail along the ground (native 64x64)
            for k in 0..<4 {
                let px = si(8.0 + Double(k) * 9.0)
                if Double(k) / 4.0 <= lanternGlow + 0.2 {
                    setRaw(&g, 55, px, "A"); setRaw(&g, 55, px + 1, "A")
                    setRaw(&g, 53, px - 1, "A"); setRaw(&g, 53, px + 2, "A")
                }
            }

        case .zodiacPig:
            // 红灯笼喜气金光 + 元宝星雨 + 软糯 Duang 弹性落地
            let pop = mistPulse
            let bounceY = -(1.0 - easeOut) * 24.0
            let squash = (isEntrance && t > 0.55) ? sin((t - 0.55) / 0.45 * .pi * 2.0) * 0.18 * (1.0 - t) : 0.0
            let scX = (0.45 + 0.55 * easeOut) * (1.0 + squash)
            let scY = (0.45 + 0.55 * easeOut) * max(0.70, 1.0 - squash)
            if u > 0.12 {
                blitScaled(&g, from: petBase, offsetX: 0, offsetY: bounceY, scaleX: scX, scaleY: scY)
            }
            // Lucky gold ingot & red festive sparkles raining down
            drawBurstParticles(&g, cx: 24, cy: 22, radius: 18.0 * pop, count: 10, phase: phase * 1.4, chA: "A", chB: "R")

        case .zodiacDragon:
            break
        }

        // Translucent foreground mist veil ("F") across stage floor
        if theme != .zodiacDragon && mistPulse > 0.12 {
            let span = Int(round(24.0 * mistPulse))
            let minC = max(2, 32 - span)
            let maxC = min(cols - 3, 32 + span)
            if minC <= maxC {
                for r in 55...59 {
                    for c in minC...maxC {
                        let wave = sin(Double(c) * 0.24 + phase * 1.6 + Double(r) * 0.7)
                        if wave > 0.15 && g[r][c] != "E" {
                            g[r][c] = "F"
                        }
                    }
                }
            }
        }

        return g
    }

    // MARK: Stage Blit & VFX Helpers (native 64x64)

    private static func setRaw(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        guard r >= 0 && r < rows && c >= 0 && c < cols else { return }
        g[r][c] = ch
    }

    private static func set(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        setRaw(&g, si(Double(r)), si(Double(c)), ch)
    }

    private static func blitScaled(
        _ dst: inout [[Character]],
        from src: [[Character]],
        offsetX: Double,
        offsetY: Double,
        scaleX: Double,
        scaleY: Double,
        maxDestY: Int = 47
    ) {
        let scX = max(0.15, scaleX)
        let scY = max(0.15, scaleY)
        let ox = offsetX * scale
        let oy = offsetY * scale
        let pivotX = 32.0
        let pivotY = 56.0
        let maxRawY = min(rows - 1, si(Double(maxDestY)))
        guard maxRawY >= 0 else { return }
        for y in 0...maxRawY {
            let srcY = Int(round((Double(y) - oy - pivotY) / scY + pivotY))
            guard srcY >= 0 && srcY < src.count else { continue }
            for x in 0..<cols {
                let srcX = Int(round((Double(x) - ox - pivotX) / scX + pivotX))
                guard srcX >= 0 && srcX < src[srcY].count else { continue }
                let ch = src[srcY][srcX]
                if ch != "." { dst[y][x] = ch }
            }
        }
    }

    private static func fillDisc(_ g: inout [[Character]], cx: Double, cy: Double, r: Double, ch: Character) {
        let rr = r * scale
        let ir = Int(ceil(rr))
        let cxi = si(cx), cyi = si(cy)
        for dy in -ir...ir {
            for dx in -ir...ir where hypot(Double(dx), Double(dy)) <= rr {
                setRaw(&g, cyi + dy, cxi + dx, ch)
            }
        }
    }

    private static func drawGroundPortal(_ g: inout [[Character]], cx: Int, cy: Int, rx: Double, ry: Double, core: Character, rim: Character) {
        guard rx > 1.0 else { return }
        let rrx = rx * scale, rry = ry * scale
        let cxi = si(Double(cx)), cyi = si(Double(cy))
        let irx = Int(ceil(rrx + 1.0)), iry = Int(ceil(rry + 1.0))
        for dy in -iry...iry {
            for dx in -irx...irx {
                let d = (Double(dx * dx) / (rrx * rrx)) + (Double(dy * dy) / (rry * rry))
                if d <= 0.75 { setRaw(&g, cyi + dy, cxi + dx, core) }
                else if d <= 1.15 { setRaw(&g, cyi + dy, cxi + dx, rim) }
            }
        }
    }

    private static func drawDustRing(_ g: inout [[Character]], cx: Int, cy: Int, rx: Double, chA: Character, chB: Character) {
        guard rx > 2.0 else { return }
        for side in [-1.0, 1.0] {
            let x = Double(cx) + side * rx
            fillDisc(&g, cx: x, cy: Double(cy) - 1.0, r: 2.2, ch: chB)
            setRaw(&g, si(Double(cy) - 3.0), si(x), chA)
        }
    }

    private static func drawSlash(_ g: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double, chCore: Character, chEdge: Character) {
        let rx0 = sx(x0), ry0 = sy(y0), rx1 = sx(x1), ry1 = sy(y1)
        let steps = max(6, Int(ceil(hypot(rx1 - rx0, ry1 - ry0))))
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let x = Int(round(rx0 + (rx1 - rx0) * u))
            let y = Int(round(ry0 + (ry1 - ry0) * u))
            setRaw(&g, y, x, chCore)
            setRaw(&g, y - 1, x, chEdge)
            setRaw(&g, y + 1, x, chEdge)
        }
    }

    private static func drawMoonHalo(_ g: inout [[Character]], cx: Int, cy: Int, r: Double) {
        let rr = r * scale
        let cxi = si(Double(cx)), cyi = si(Double(cy))
        let ir = Int(ceil(rr + 1.0))
        for dy in -ir...ir {
            for dx in -ir...ir {
                let d = hypot(Double(dx), Double(dy))
                if d <= rr - 1.5 {
                    if (dx + dy) % 2 == 0 { setRaw(&g, cyi + dy, cxi + dx, "W") }
                } else if d <= rr {
                    setRaw(&g, cyi + dy, cxi + dx, "A")
                }
            }
        }
    }

    private static func drawVortexRing(_ g: inout [[Character]], cx: Int, cy: Int, rx: Double, ry: Double, phase: Double, chA: Character, chB: Character) {
        guard rx > 2.0 else { return }
        let rrx = rx * scale, rry = ry * scale
        let cxi = si(Double(cx)), cyi = si(Double(cy))
        for k in 0..<32 {
            let ang = Double(k) / 32.0 * .pi * 2.0 + phase
            let x = cxi + Int(round(cos(ang) * rrx))
            let y = cyi + Int(round(sin(ang) * rry))
            setRaw(&g, y, x, k % 2 == 0 ? chA : chB)
        }
    }

    private static func drawPuffCloud(_ g: inout [[Character]], cx: Int, cy: Int, r: Double) {
        fillDisc(&g, cx: Double(cx), cy: Double(cy), r: r * 0.72, ch: "W")
        fillDisc(&g, cx: Double(cx) - r * 0.55, cy: Double(cy) + r * 0.15, r: r * 0.55, ch: "W")
        fillDisc(&g, cx: Double(cx) + r * 0.55, cy: Double(cy) + r * 0.15, r: r * 0.55, ch: "W")
        fillDisc(&g, cx: Double(cx), cy: Double(cy) - r * 0.35, r: r * 0.55, ch: "L")
    }

    private static func drawGoldCloud(_ g: inout [[Character]], cx: Int, cy: Int, scale: Double) {
        let r = 6.5 * scale
        fillDisc(&g, cx: Double(cx), cy: Double(cy), r: r, ch: "A")
        fillDisc(&g, cx: Double(cx) - r * 0.85, cy: Double(cy) + 1.0, r: r * 0.72, ch: "A")
        fillDisc(&g, cx: Double(cx) + r * 0.85, cy: Double(cy) + 1.0, r: r * 0.72, ch: "A")
        fillDisc(&g, cx: Double(cx), cy: Double(cy) - 1.5, r: r * 0.55, ch: "W")
    }

    private static func drawCardboardBox(_ g: inout [[Character]], cx: Int, bottomY: Int, scale: Double, lidOpen: Bool) {
        let cxi = si(Double(cx)), byi = si(Double(bottomY))
        let halfW = max(4, Int(round(10.0 * scale * Self.scale)))
        let h = max(4, Int(round(10.0 * scale * Self.scale)))
        let topY = byi - h
        for y in topY...byi {
            for x in (cxi - halfW)...(cxi + halfW) {
                let border = (x == cxi - halfW || x == cxi + halfW || y == topY || y == byi)
                setRaw(&g, y, x, border ? "O" : (y < topY + 3 ? "L" : "A"))
            }
        }
        // Open cardboard flaps
        if lidOpen {
            for i in 1...5 {
                setRaw(&g, topY - i, cxi - halfW - i, "O")
                setRaw(&g, topY - i + 1, cxi - halfW - i, "A")
                setRaw(&g, topY - i, cxi + halfW + i, "O")
                setRaw(&g, topY - i + 1, cxi + halfW + i, "A")
            }
        }
    }

    private static func drawBurstParticles(
        _ g: inout [[Character]],
        cx: Int, cy: Int, radius: Double, count: Int, phase: Double, chA: Character, chB: Character
    ) {
        guard radius > 1.5 else { return }
        let rr = radius * scale
        let cxi = si(Double(cx)), cyi = si(Double(cy))
        for k in 0..<count {
            let ang = Double(k) / Double(count) * .pi * 2.0 + phase * 0.8
            let dist = rr * (0.65 + 0.35 * sin(phase * 2.0 + Double(k)))
            let x = cxi + Int(round(cos(ang) * dist))
            let y = cyi + Int(round(sin(ang) * dist * 0.8))
            setRaw(&g, y, x, k % 2 == 0 ? chA : chB)
        }
    }
}

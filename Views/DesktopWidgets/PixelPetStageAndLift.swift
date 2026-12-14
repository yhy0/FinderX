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

    /// Poetic bubble shown when the pet uses its signature zodiac skill to cross between displays.
    var screenCrossingBubble: String {
        switch self {
        case .zodiacRat:     return L("遁地打洞跨屏去 ~", "Burrowing across screens ~")
        case .zodiacOx:      return L("雷蹄踏尘越屏来！", "Charging across screens!")
        case .zodiacTiger:   return L("虎啸裂风跃屏去！", "Tiger wind-leap across!")
        case .zodiacRabbit:  return L("踏月逐桂越屏去 ~", "Moon-leaping across ~")
        case .zodiacDragon:  return L("破云掣电跨屏腾霄！", "Parting clouds across displays!")
        case .zodiacSnake:   return L("乘青雾游屏而过 ~", "Gliding in jade mist ~")
        case .zodiacHorse:   return L("赤焰踏风疾驰跨屏！", "Flaming gallop across!")
        case .zodiacGoat:    return L("御祥云轻跃过屏 ~", "Floating on clouds across ~")
        case .zodiacMonkey:  return L("筋斗云十万八千里！", "Somersault Cloud across!")
        case .zodiacRooster: return L("振金羽乘霞跨屏去！", "Gliding on dawn rays!")
        case .zodiacDog:     return L("踏星逐影奔屏去 ~", "Dashing across with stars ~")
        case .zodiacPig:     return L("乘福云滚元宝过屏 ~", "Rolling on lucky clouds ~")
        }
    }
}

// MARK: - 1. Picked-Up / Dangling ("被拎起") 64x64 High-Precision Procedural Composer

enum PetLiftComposer {
    static let cols = 64
    static let rows = 64

    static func grid(for theme: PixelPetTheme, swing: Double, phase: Double) -> [[Character]] {
        var g = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)
        let s = max(-1.0, min(1.0, swing))
        let idleSway = sin(phase * 1.45) * 0.12
        let sw = max(-1.0, min(1.0, s + idleSway))

        // Subtle translucent backdrop air-stream wisps when swinging in mid-air
        if abs(sw) > 0.15 && theme != .zodiacDragon {
            let dir: Double = sw >= 0 ? -1.0 : 1.0
            let wispX = 32.0 + sw * 5.0 + dir * 13.0
            drawMistEllipse(&g, cx: wispX, cy: 30.0 + sin(phase * 2.2) * 2.0, rx: 6.0 * abs(sw) + 2.0, ry: 1.8, ch: "N")
            drawMistEllipse(&g, cx: wispX + dir * 3.0, cy: 42.0 + cos(phase * 2.0) * 2.0, rx: 5.0 * abs(sw) + 1.8, ry: 1.6, ch: "N")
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
        case .zodiacDragon:  break
        }

        // Light translucent foreground mist streak trailing the lower swing arc
        if abs(sw) > 0.15 && theme != .zodiacDragon {
            let dir: Double = sw >= 0 ? -1.0 : 1.0
            let fx = Int(round(32.0 + sw * 9.0 + dir * 10.0))
            let fy = Int(round(48.5 + sin(phase * 2.4) * 1.5))
            let len = max(5, Int(round(abs(sw) * 11.0)))
            for dx in -len...len {
                let c = fx + dx
                if fy >= 0 && fy < rows && c >= 0 && c < cols && g[fy][c] != "E" {
                    if (dx + Int(phase * 6)) % 2 == 0 { g[fy][c] = "F" }
                }
            }
        }

        return g
    }

    // MARK: - Unified Silhouette-First Outliner & Native 64x64 Primitives

    private static func composeAnimal(_ g: inout [[Character]], draw: (inout [[Character]]) -> Void) {
        var body = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)
        draw(&body)
        for r in 0..<rows {
            for c in 0..<cols {
                if body[r][c] != "." {
                    g[r][c] = body[r][c]
                } else {
                    let hasNeighbor =
                        (r > 0 && body[r - 1][c] != ".") ||
                        (r < rows - 1 && body[r + 1][c] != ".") ||
                        (c > 0 && body[r][c - 1] != ".") ||
                        (c < cols - 1 && body[r][c + 1] != ".")
                    if hasNeighbor {
                        g[r][c] = "O"
                    }
                }
            }
        }
    }

    private static func setRaw(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        guard r >= 0 && r < rows && c >= 0 && c < cols else { return }
        g[r][c] = ch
    }

    private static func plotRaw(_ g: inout [[Character]], _ coords: [(Int, Int)], _ ch: Character) {
        for (r, c) in coords { setRaw(&g, r, c, ch) }
    }

    private static func drawMistEllipse(_ g: inout [[Character]], cx: Double, cy: Double, rx: Double, ry: Double, ch: Character) {
        let irx = Int(ceil(rx)), iry = Int(ceil(ry))
        let icx = Int(round(cx)), icy = Int(round(cy))
        for dy in -iry...iry {
            for dx in -irx...irx {
                let nx = Double(dx) / max(rx, 0.5)
                let ny = Double(dy) / max(ry, 0.5)
                if nx * nx + ny * ny <= 1.0 {
                    setRaw(&g, icy + dy, icx + dx, ch)
                }
            }
        }
    }

    private static func fillEllipse(
        _ g: inout [[Character]],
        cx: Double, cy: Double, rx: Double, ry: Double,
        base: Character, hi: Character, shade: Character
    ) {
        let irx = Int(ceil(rx + 0.5)), iry = Int(ceil(ry + 0.5))
        let icx = Int(round(cx)), icy = Int(round(cy))
        for dy in -iry...iry {
            for dx in -irx...irx {
                let nx = Double(dx) / max(rx, 0.5)
                let ny = Double(dy) / max(ry, 0.5)
                if nx * nx + ny * ny <= 1.0 {
                    let ch: Character = (ny < -0.42 && nx < 0.48) ? hi : ((ny > 0.52) ? shade : base)
                    setRaw(&g, icy + dy, icx + dx, ch)
                }
            }
        }
    }

    private static func fillCircle(_ g: inout [[Character]], cx: Double, cy: Double, r: Double, ch: Character) {
        let ir = Int(ceil(r))
        let icx = Int(round(cx)), icy = Int(round(cy))
        for dy in -ir...ir {
            for dx in -ir...ir where hypot(Double(dx), Double(dy)) <= r {
                setRaw(&g, icy + dy, icx + dx, ch)
            }
        }
    }

    private static func fillCapsule(_ g: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double, r: Double, fill: Character, hi: Character) {
        fillTube(&g, points: [(x0, y0), (x1, y1)], r: r, fill: fill, hi: hi)
    }

    private static func fillTube(_ g: inout [[Character]], points: [(Double, Double)], r: Double, fill: Character, hi: Character) {
        guard points.count >= 2 else { return }
        var samples: [(Double, Double)] = []
        for i in 0..<(points.count - 1) {
            let p0 = points[i], p1 = points[i + 1]
            let steps = max(2, Int(ceil(hypot(p1.0 - p0.0, p1.1 - p0.1) * 1.5)))
            for s in 0...steps {
                let u = Double(s) / Double(steps)
                samples.append((p0.0 + (p1.0 - p0.0) * u, p0.1 + (p1.1 - p0.1) * u))
            }
        }
        let ri = Int(ceil(r))
        for (x, y) in samples {
            let cx = Int(round(x)), cy = Int(round(y))
            for dy in -ri...ri {
                for dx in -ri...ri where hypot(Double(dx), Double(dy)) <= r {
                    setRaw(&g, cy + dy, cx + dx, (dy < 0 && dx <= 0) ? hi : fill)
                }
            }
        }
    }

    private static func fillLimb(
        _ g: inout [[Character]],
        x0: Double, y0: Double,
        x1: Double, y1: Double,
        x2: Double, y2: Double,
        rUpper: Double, rLower: Double,
        fill: Character, hi: Character
    ) {
        fillTube(&g, points: [(x0, y0), (x1, y1)], r: rUpper, fill: fill, hi: hi)
        fillTube(&g, points: [(x1, y1), (x2, y2)], r: rLower, fill: fill, hi: hi)
    }

    private static func drawScruffPinch(_ body: inout [[Character]], x: Double, y: Double, fill: Character) {
        // Subtle gathered nape fold at the pickup point (no pointed hat)
        fillEllipse(&body, cx: x, cy: y, rx: 2.6, ry: 1.8, base: fill, hi: "L", shade: fill)
    }

    private static func drawLiftSparkleRaw(_ g: inout [[Character]], x: Double, y: Double, phase: Double) {
        let ix = Int(round(x)), iy = Int(round(y))
        let bright = sin(phase * 3.5) > 0
        setRaw(&g, iy, ix, "W")
        plotRaw(&g, [(iy - 1, ix), (iy + 1, ix), (iy, ix - 1), (iy, ix + 1)], bright ? "A" : "K")
    }

    private static func drawStartledEyeRaw(_ g: inout [[Character]], cx: Int, cy: Int, phase: Double) {
        if sin(phase * 0.9) > 0.94 {
            plotRaw(&g, [(cy, cx - 1), (cy, cx), (cy, cx + 1)], "O")
            return
        }
        for dy in -1...1 {
            for dx in -1...1 {
                setRaw(&g, cy + dy, cx + dx, "E")
            }
        }
        setRaw(&g, cy - 1, cx + 1, "W")
    }

    private static func drawSquintEyeRaw(_ g: inout [[Character]], cx: Int, cy: Int) {
        // Cute "><" pinched/helpless squint eye facing +X
        plotRaw(&g, [(cy - 1, cx - 1), (cy, cx), (cy + 1, cx - 1)], "O")
        setRaw(&g, cy, cx + 1, "O")
    }

    private static func drawWhiskersRaw(_ g: inout [[Character]], x: Int, y: Int, phase: Double) {
        let w = Int(round(sin(phase * 2.5) * 0.8))
        plotRaw(&g, [(y - 2 + w, x + 2), (y - 2 + w, x + 3), (y - 2 + w, x + 4)], "O")
        plotRaw(&g, [(y + 1 - w, x + 2), (y + 1 - w, x + 3), (y + 1 - w, x + 4)], "O")
    }

    // MARK: 1. 子鼠 — 3/4 紧抱奶酪蹬短腿

    private static func renderLiftedRat(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 28.0
        let bx = ax + swing * 7.5
        let hy = 20.0
        let hx = ax + 2.5 + swing * 1.8
        let kick = sin(phase * 7.5) * 3.0

        composeAnimal(&g) { body in
            // Long curling pink tail dangling below
            let tw = sin(phase * 3.0) * 3.5
            fillTube(&body, points: [(bx - 4, 42), (bx - 8 + swing * 3, 49), (bx - 3 + swing * 5 + tw, 56)], r: 1.1, fill: "P", hi: "W")

            // Far & near kicking tiny pink hind feet
            fillCapsule(&body, x0: bx - 3, y0: 41, x1: bx - 5, y1: 48 + kick, r: 1.5, fill: "P", hi: "W")
            fillCapsule(&body, x0: bx + 3, y0: 41, x1: bx + 6, y1: 48 - kick, r: 1.5, fill: "P", hi: "W")

            // Plump 3/4 chibi mouse body
            fillEllipse(&body, cx: (ax + bx) * 0.5, cy: 33.5, rx: 9.2, ry: 10.5, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 3.0, cy: 34.5, rx: 5.2, ry: 7.0, base: "W", hi: "W", shade: "M")

            // Scruff pinch & 3/4 head with huge pink-lined round ears
            drawScruffPinch(&body, x: ax - 1.5, y: 12.0, fill: "B")
            fillCircle(&body, cx: hx - 5.0, cy: hy - 7.5, r: 4.8, ch: "S")
            fillCircle(&body, cx: hx - 4.5, cy: hy - 7.0, r: 2.7, ch: "P")
            fillEllipse(&body, cx: hx + 1.0, cy: hy, rx: 8.6, ry: 6.8, base: "B", hi: "L", shade: "S")
            fillCircle(&body, cx: hx - 1.5, cy: hy - 8.0, r: 5.2, ch: "B")
            fillCircle(&body, cx: hx - 1.0, cy: hy - 7.5, r: 3.1, ch: "P")

            // Golden cheese wedge clutched tightly in front paws!
            let chX = (ax + bx) * 0.5 + 7.5, chY = 33.0
            fillEllipse(&body, cx: chX, cy: chY, rx: 4.2, ry: 3.6, base: "A", hi: "W", shade: "S")
            setRaw(&body, Int(round(chY)), Int(round(chX + 1)), "S")
            setRaw(&body, Int(round(chY - 1)), Int(round(chX - 1)), "S")
            fillCapsule(&body, x0: (ax + bx) * 0.5 + 2, y0: 29, x1: chX - 1, y1: chY - 1, r: 1.5, fill: "P", hi: "W")
            fillCapsule(&body, x0: (ax + bx) * 0.5 + 2, y0: 36, x1: chX, y1: chY + 2, r: 1.5, fill: "P", hi: "W")
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        plotRaw(&g, [(iy + 1, ix + 9), (iy + 1, ix + 10), (iy + 2, ix + 9)], "P")
        plotRaw(&g, [(iy + 2, ix + 5), (iy + 2, ix + 6)], "P")
        drawWhiskersRaw(&g, x: ix + 8, y: iy + 1, phase: phase)
        drawStartledEyeRaw(&g, cx: ix + 4, cy: iy - 2, phase: phase)
        drawLiftSparkleRaw(&g, x: ax - 1.5, y: 7.5, phase: phase)
    }

    // MARK: 2. 丑牛 — 3/4 稳重垂挂 + 无奈喷白气

    private static func renderLiftedOx(_ g: inout [[Character]], swing: Double, phase: Double) {
        let sw = swing * 0.65 // heavier inertia
        let ax = 27.0
        let bx = ax + sw * 6.0
        let hx = ax + 6.5 + sw * 1.4
        let hy = 19.5
        let w = sin(phase * 1.8) * 1.2

        composeAnimal(&g) { body in
            // Tufted tail hanging down
            fillTube(&body, points: [(bx - 9, 39), (bx - 12, 46), (bx - 13, 52)], r: 1.1, fill: "S", hi: "B")
            fillCircle(&body, cx: bx - 13, cy: 53.5, r: 2.0, ch: "S")

            // Far sturdy hooves
            fillLimb(&body, x0: bx - 5, y0: 41, x1: bx - 6, y1: 47, x2: bx - 6, y2: 53 + w, rUpper: 2.8, rLower: 2.0, fill: "S", hi: "S")
            fillLimb(&body, x0: (ax + bx) * 0.5 + 5, y0: 33, x1: (ax + bx) * 0.5 + 7, y1: 39, x2: (ax + bx) * 0.5 + 8, y2: 44 - w, rUpper: 2.7, rLower: 2.0, fill: "S", hi: "S")

            // Heavy muscular 3/4 bull torso + shoulder hump
            fillEllipse(&body, cx: (ax + bx) * 0.5 - 1.0, cy: 34.0, rx: 10.5, ry: 11.5, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: ax + 1.0, cy: 24.5, rx: 7.5, ry: 6.0, base: "B", hi: "L", shade: "B")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 2.5, cy: 36.0, rx: 6.0, ry: 6.8, base: "W", hi: "W", shade: "M")

            // Near sturdy hooves
            fillLimb(&body, x0: bx - 2, y0: 42, x1: bx - 2, y1: 48, x2: bx - 2, y2: 55 - w, rUpper: 2.9, rLower: 2.1, fill: "B", hi: "L")
            fillEllipse(&body, cx: bx - 2, cy: 55.2 - w, rx: 2.3, ry: 1.4, base: "S", hi: "S", shade: "S")
            fillLimb(&body, x0: (ax + bx) * 0.5 + 7, y0: 32, x1: (ax + bx) * 0.5 + 10, y1: 38, x2: (ax + bx) * 0.5 + 10, y2: 45 + w, rUpper: 2.8, rLower: 2.1, fill: "B", hi: "L")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 10, cy: 45.2 + w, rx: 2.3, ry: 1.4, base: "S", hi: "S", shade: "S")

            // Scruff pinch + broad 3/4 bull head + curved gold horns + wide pink muzzle
            drawScruffPinch(&body, x: ax - 1.0, y: 15.5, fill: "B")
            fillTube(&body, points: [(hx - 2, hy - 5), (hx - 5, hy - 11), (hx - 1, hy - 14)], r: 1.6, fill: "A", hi: "W")
            fillTube(&body, points: [(hx + 3, hy - 5), (hx + 7, hy - 11), (hx + 4, hy - 14)], r: 1.7, fill: "A", hi: "W")
            fillEllipse(&body, cx: hx - 5.0, cy: hy - 2.0, rx: 3.0, ry: 1.7, base: "S", hi: "B", shade: "S")
            fillEllipse(&body, cx: hx, cy: hy, rx: 7.4, ry: 6.2, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: hx + 5.5, cy: hy + 2.5, rx: 4.3, ry: 3.4, base: "P", hi: "W", shade: "P")
        }

        let ex = Int(round(hx + 2.5)), ey = Int(round(hy - 1.5))
        drawStartledEyeRaw(&g, cx: ex, cy: ey, phase: phase)
        let nx = Int(round(hx + 6.5)), ny = Int(round(hy + 2.0))
        setRaw(&g, ny, nx - 1, "O"); setRaw(&g, ny, nx + 2, "O")
        plotRaw(&g, [(ny + 2, nx - 1), (ny + 3, nx), (ny + 3, nx + 1), (ny + 2, nx + 2)], "A")

        // Exasperated steam puffs from nostrils!
        let puff = abs(sin(phase * 2.5)) * 2.5
        drawMistEllipse(&g, cx: Double(nx) + 6.0 + puff, cy: Double(ny) + 1.0, rx: 2.2, ry: 1.5, ch: "C")
        drawLiftSparkleRaw(&g, x: ax - 1.0, y: 11.0, phase: phase)
    }

    // MARK: 3. 寅虎 — 大猫后颈封印（3/4 软绵 J 型垂挂）

    private static func renderLiftedTiger(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 28.0
        let midX = ax + swing * 5.0
        let bx = ax + swing * 9.5
        let hx = ax + 4.5 + swing * 1.5
        let hy = 18.5
        let w = sin(phase * 2.2) * 1.0

        composeAnimal(&g) { body in
            // Striped tail swaying gently below
            let tw = sin(phase * 2.0) * 3.5
            fillTube(&body, points: [(bx - 6, 44), (bx - 10 + swing * 3, 51), (bx - 6 + swing * 5 + tw, 57)], r: 1.9, fill: "B", hi: "L")
            fillCircle(&body, cx: bx - 9 + swing * 3, cy: 50, r: 1.5, ch: "S")

            // Far limp paws
            fillLimb(&body, x0: midX + 3, y0: 29, x1: midX + 6, y1: 35, x2: midX + 5, y2: 40 + w, rUpper: 2.5, rLower: 2.0, fill: "B", hi: "B")
            fillCircle(&body, cx: midX + 5, cy: 40 + w, r: 2.0, ch: "W")
            fillLimb(&body, x0: bx - 4, y0: 43, x1: bx - 5, y1: 49, x2: bx - 4, y2: 54 - w, rUpper: 2.6, rLower: 2.0, fill: "B", hi: "B")
            fillCircle(&body, cx: bx - 4, cy: 54 - w, r: 2.0, ch: "W")

            // Limp J-curved big-cat torso
            fillTube(&body, points: [(ax, 21), (midX - 1, 33), (bx, 43)], r: 7.4, fill: "B", hi: "L")
            fillEllipse(&body, cx: (midX + bx) * 0.5 + 3.2, cy: 36.5, rx: 4.2, ry: 7.5, base: "W", hi: "W", shade: "M")
            // Bold tiger stripes along back/flank
            for (sy, sxOff) in [(26.0, -4.5), (31.0, -5.0), (36.0, -4.5), (41.0, -4.0)] {
                let cxS = ax + swing * (sy - 18.0) * 0.35 + sxOff
                fillCapsule(&body, x0: cxS, y0: sy, x1: cxS + 4.0, y1: sy + 1.0, r: 1.0, fill: "S", hi: "S")
            }

            // Near limp paws hanging helplessly
            fillLimb(&body, x0: midX + 4, y0: 28, x1: midX + 8, y1: 34, x2: midX + 8, y2: 41 - w, rUpper: 2.7, rLower: 2.1, fill: "B", hi: "L")
            fillCircle(&body, cx: midX + 8, cy: 41 - w, r: 2.1, ch: "W")
            fillLimb(&body, x0: bx, y0: 44, x1: bx + 1, y1: 50, x2: bx + 2, y2: 56 + w, rUpper: 2.8, rLower: 2.1, fill: "B", hi: "L")
            fillCircle(&body, cx: bx + 2, cy: 56 + w, r: 2.1, ch: "W")

            // Scruff pinch + 3/4 wide-browed tiger head with flattened ears & "王" mark
            drawScruffPinch(&body, x: ax - 2.0, y: 12.0, fill: "B")
            fillCircle(&body, cx: hx - 5.5, cy: hy - 5.5, r: 2.8, ch: "S")
            fillCircle(&body, cx: hx + 3.0, cy: hy - 5.5, r: 2.8, ch: "B")
            fillCircle(&body, cx: hx + 3.0, cy: hy - 5.2, r: 1.4, ch: "P")
            fillEllipse(&body, cx: hx, cy: hy, rx: 8.6, ry: 7.2, base: "B", hi: "L", shade: "B")
            fillEllipse(&body, cx: hx + 4.0, cy: hy + 2.5, rx: 4.5, ry: 3.2, base: "W", hi: "W", shade: "M")
            fillCircle(&body, cx: hx + 7.2, cy: hy + 1.0, r: 1.2, ch: "P")

            let fx = Int(round(hx + 0.5)), fy = Int(round(hy - 4.8))
            plotRaw(&body, [(fy - 1, fx - 2), (fy - 1, fx - 1), (fy - 1, fx), (fy - 1, fx + 1), (fy - 1, fx + 2), (fy, fx), (fy + 1, fx - 1), (fy + 1, fx), (fy + 1, fx + 1)], "S")
        }

        // Scruff-locked "><" helpless squint eye + whiskers
        drawSquintEyeRaw(&g, cx: Int(round(hx + 3.0)), cy: Int(round(hy - 0.5)))
        drawWhiskersRaw(&g, x: Int(round(hx + 5.0)), y: Int(round(hy + 2.5)), phase: phase)
        drawLiftSparkleRaw(&g, x: ax - 2.0, y: 7.5, phase: phase)
    }

    // MARK: 4. 卯兔 — 3/4 软糯垂耳 + 扑腾大长腿

    private static func renderLiftedRabbit(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 28.0
        let bx = ax + swing * 7.5
        let hx = ax + 3.0 + swing * 1.6
        let hy = 20.5
        let kick = sin(phase * 7.0) * 4.0

        composeAnimal(&g) { body in
            // Fluffy cotton tail behind
            fillCircle(&body, cx: bx - 7.5, cy: 42.0, r: 3.8, ch: "W")

            // Big hind feet kicking energetically!
            fillCapsule(&body, x0: bx - 3, y0: 44, x1: bx - 5, y1: 53 + kick, r: 2.3, fill: "W", hi: "W")
            fillCapsule(&body, x0: bx + 3, y0: 44, x1: bx + 6, y1: 53 - kick, r: 2.3, fill: "W", hi: "W")

            // Chibi pear bunny body
            fillEllipse(&body, cx: (ax + bx) * 0.5, cy: 35.5, rx: 8.6, ry: 10.2, base: "B", hi: "W", shade: "M")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 2.8, cy: 36.5, rx: 4.8, ry: 6.8, base: "W", hi: "W", shade: "W")

            // Tiny front paws tucked nervously near chest
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 5.0, cy: 30.5, rx: 2.2, ry: 1.7, base: "W", hi: "W", shade: "M")

            // Scruff pinch + round bunny head + long drooping ears swaying with momentum!
            drawScruffPinch(&body, x: ax - 2.0, y: 12.5, fill: "B")
            let earSway = swing * 4.5 + sin(phase * 2.4) * 1.5
            fillTube(&body, points: [(hx - 3.5, hy - 5), (hx - 8.5 + earSway * 0.5, hy + 2), (hx - 10.5 + earSway, hy + 11)], r: 2.3, fill: "B", hi: "W")
            fillTube(&body, points: [(hx - 6.0 + earSway * 0.3, hy - 1), (hx - 9.0 + earSway * 0.8, hy + 8)], r: 0.9, fill: "P", hi: "P")
            fillEllipse(&body, cx: hx, cy: hy, rx: 8.4, ry: 7.0, base: "B", hi: "W", shade: "M")
            fillTube(&body, points: [(hx + 0.5, hy - 5), (hx - 4.0 + earSway * 0.5, hy + 3), (hx - 5.5 + earSway, hy + 12)], r: 2.3, fill: "B", hi: "W")
            fillTube(&body, points: [(hx - 2.5 + earSway * 0.3, hy), (hx - 4.5 + earSway * 0.8, hy + 9)], r: 0.9, fill: "P", hi: "P")
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy + 1, ix + 8, "P")
        plotRaw(&g, [(iy + 2, ix + 4), (iy + 2, ix + 5), (iy + 3, ix + 4), (iy + 3, ix + 5)], "P")
        drawStartledEyeRaw(&g, cx: ix + 4, cy: iy - 2, phase: phase)
        drawLiftSparkleRaw(&g, x: ax - 2.0, y: 8.0, phase: phase)
    }

    // MARK: 5. 巳蛇 — 3/4 翡翠灵带大摆荡

    private static func renderLiftedSnake(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 28.0
        let ay = 16.0

        // 30-node emerald jade ribbon hanging from mid-neck with golden/cream ventral scales
        var nodes: [(Double, Double, Double)] = []
        let count = 30
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let nx = ax + swing * t * 16.0 + sin(phase * 2.8 - t * 3.8) * (1.5 + t * 5.2)
            let ny = ay + 2.0 + t * 40.0
            let r = max(1.3, 4.0 * (1.0 - t * 0.65))
            nodes.append((nx, ny, r))
        }

        // Outline pass
        for (x, y, r) in nodes {
            let ro = Int(ceil(r + 1.0))
            let cx = Int(round(x)), cy = Int(round(y))
            for dy in -ro...ro {
                for dx in -ro...ro where hypot(Double(dx), Double(dy)) <= r + 0.95 {
                    setRaw(&g, cy + dy, cx + dx, "O")
                }
            }
        }
        // Fill pass with emerald scales & ventral cream/gold
        for (idx, (x, y, r)) in nodes.enumerated() {
            let ri = Int(ceil(r))
            let cx = Int(round(x)), cy = Int(round(y))
            for dy in -ri...ri {
                for dx in -ri...ri where hypot(Double(dx), Double(dy)) <= r - 0.05 {
                    let ch: Character
                    if Double(dx) >= r * 0.32 {
                        ch = (idx % 3 == 0) ? "A" : "W"
                    } else if Double(dx) <= -r * 0.40 && (idx + dy) % 2 == 0 {
                        ch = "L"
                    } else if (idx + dx + dy) % 4 == 0 {
                        ch = "S"
                    } else {
                        ch = "B"
                    }
                    setRaw(&g, cy + dy, cx + dx, ch)
                }
            }
        }

        // Curious tilted 3/4 spirit-viper head near the pinch point
        let hx = ax + 4.5 + swing * 2.2, hy = ay + 1.0
        composeAnimal(&g) { body in
            drawScruffPinch(&body, x: ax, y: ay - 2.0, fill: "B")
            fillEllipse(&body, cx: hx + 1.5, cy: hy, rx: 6.2, ry: 4.2, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: hx + 2.5, cy: hy + 2.0, rx: 4.2, ry: 1.6, base: "W", hi: "W", shade: "W")
            plotRaw(&body, [(Int(round(hy - 2.8)), Int(round(hx + 1))), (Int(round(hy - 2.8)), Int(round(hx + 2.5)))], "A")
        }
        let ex = Int(round(hx + 3.5)), ey = Int(round(hy - 1.2))
        plotRaw(&g, [(ey, ex - 1), (ey, ex), (ey, ex + 1)], "A")
        setRaw(&g, ey, ex + 1, "E")
        if sin(phase * 4.0) > -0.2 {
            let flick = Int(round(sin(phase * 8.0) * 1.0))
            let tx = Int(round(hx + 8.5)), ty = Int(round(hy + 0.5))
            plotRaw(&g, [(ty, tx), (ty, tx + 1), (ty, tx + 2), (ty - 1 + flick, tx + 3), (ty + 1 + flick, tx + 3)], "R")
        }
        drawLiftSparkleRaw(&g, x: ax, y: ay - 6.0, phase: phase)
    }

    // MARK: 6. 午马 — 3/4 骏马凌空踏步 + 鬃毛飞扬

    private static func renderLiftedHorse(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 27.0
        let midX = ax + swing * 4.5
        let bx = ax + swing * 8.5
        let hx = ax + 6.5 + swing * 1.6
        let hy = 17.5
        let k1 = sin(phase * 5.2) * 3.8
        let k2 = cos(phase * 5.2) * 3.8

        composeAnimal(&g) { body in
            // Flowing dark tail sweeping with swing
            fillTube(&body, points: [(bx - 6, 39), (bx - 12 + swing * 3, 45), (bx - 13 + swing * 5, 53)], r: 2.1, fill: "S", hi: "S")

            // Far air-trotting legs
            fillLimb(&body, x0: bx - 4, y0: 40, x1: bx - 7, y1: 47, x2: bx - 9, y2: 54 + k2, rUpper: 2.1, rLower: 1.4, fill: "S", hi: "S")
            fillLimb(&body, x0: midX + 3, y0: 29, x1: midX + 8, y1: 35, x2: midX + 10, y2: 41 - k1, rUpper: 2.1, rLower: 1.4, fill: "S", hi: "S")

            // Sleek thoroughbred barrel & arched neck
            fillTube(&body, points: [(ax + 2, 22), (midX, 32), (bx, 39)], r: 7.2, fill: "B", hi: "L")
            fillTube(&body, points: [(ax + 1, 24), (hx - 2, hy + 2)], r: 3.8, fill: "B", hi: "L")

            // Near air-trotting legs with dark hooves
            fillLimb(&body, x0: bx - 1, y0: 41, x1: bx - 2, y1: 48, x2: bx - 3, y2: 55 - k2, rUpper: 2.3, rLower: 1.5, fill: "B", hi: "L")
            fillEllipse(&body, cx: bx - 3, cy: 55.2 - k2, rx: 1.8, ry: 1.2, base: "S", hi: "S", shade: "S")
            fillLimb(&body, x0: midX + 5, y0: 29, x1: midX + 10, y1: 35, x2: midX + 12, y2: 42 + k1, rUpper: 2.3, rLower: 1.5, fill: "B", hi: "L")
            fillEllipse(&body, cx: midX + 12, cy: 42.2 + k1, rx: 1.8, ry: 1.2, base: "S", hi: "S", shade: "S")

            // Flowing dark mane tufts + scruff pinch
            fillTube(&body, points: [(hx - 3, hy - 1), (hx - 7 + swing * 2, hy + 3)], r: 1.4, fill: "S", hi: "S")
            fillTube(&body, points: [(ax - 1, 21), (ax - 6 + swing * 2, 24)], r: 1.4, fill: "S", hi: "S")
            drawScruffPinch(&body, x: ax - 1.5, y: 15.5, fill: "S")

            // Unmistakable 3/4 angular horse head + pointed ears + white blaze stripe!
            fillTube(&body, points: [(hx - 2, hy - 3.5), (hx - 3, hy - 8.5)], r: 1.2, fill: "S", hi: "B")
            fillTube(&body, points: [(hx + 1, hy - 3.5), (hx + 1.5, hy - 8.8)], r: 1.25, fill: "B", hi: "L")
            fillCircle(&body, cx: hx, cy: hy, r: 4.3, ch: "B")
            let mx = hx + 7.2, my = hy + 2.8
            fillTube(&body, points: [(hx + 1, hy + 0.5), (mx, my)], r: 2.7, fill: "B", hi: "L")
            fillTube(&body, points: [(hx + 2.5, hy - 1.5), (mx + 1.0, my - 1.0)], r: 0.9, fill: "W", hi: "W")
        }

        drawStartledEyeRaw(&g, cx: Int(round(hx + 1.5)), cy: Int(round(hy - 1.5)), phase: phase)
        drawLiftSparkleRaw(&g, x: ax - 1.5, y: 11.0, phase: phase)
    }

    // MARK: 7. 未羊 — 3/4 蓬松云朵羊 + 细蹄垂挂

    private static func renderLiftedGoat(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 28.0
        let midX = ax + swing * 4.5
        let bx = ax + swing * 7.8
        let hx = ax + 5.5 + swing * 1.5
        let hy = 19.5
        let w = sin(phase * 3.0) * 1.6

        composeAnimal(&g) { body in
            // Far slender hooves
            fillLimb(&body, x0: bx - 4, y0: 41, x1: bx - 5, y1: 47, x2: bx - 5, y2: 53 + w, rUpper: 1.7, rLower: 1.3, fill: "S", hi: "S")
            fillLimb(&body, x0: midX + 5, y0: 32, x1: midX + 7, y1: 38, x2: midX + 8, y2: 43 - w, rUpper: 1.7, rLower: 1.3, fill: "S", hi: "S")

            // Fluffy scalloped cloud-wool 3/4 body + cotton tail
            fillCircle(&body, cx: bx - 9.0, cy: 36.0, r: 3.4, ch: "W")
            fillEllipse(&body, cx: midX, cy: 32.0, rx: 9.2, ry: 7.5, base: "W", hi: "W", shade: "M")
            fillEllipse(&body, cx: bx, cy: 39.0, rx: 8.5, ry: 6.5, base: "W", hi: "W", shade: "M")
            fillCircle(&body, cx: midX - 5.5, cy: 35.0, r: 4.2, ch: "W")
            fillCircle(&body, cx: midX + 5.5, cy: 35.0, r: 4.2, ch: "W")
            plotRaw(&body, [(31, Int(round(midX - 3))), (32, Int(round(midX - 2))), (38, Int(round(bx + 2))), (39, Int(round(bx + 3)))], "S")

            // Near slender hooves
            fillLimb(&body, x0: bx - 1, y0: 42, x1: bx - 1, y1: 48, x2: bx - 1, y2: 54 - w, rUpper: 1.8, rLower: 1.4, fill: "B", hi: "W")
            fillCircle(&body, cx: bx - 1, cy: 54 - w, r: 1.4, ch: "S")
            fillLimb(&body, x0: midX + 7, y0: 32, x1: midX + 9, y1: 38, x2: midX + 10, y2: 44 + w, rUpper: 1.8, rLower: 1.4, fill: "B", hi: "W")
            fillCircle(&body, cx: midX + 10, cy: 44 + w, r: 1.4, ch: "S")

            // Scruff pinch + sweet 3/4 lamb face with curved gold horns & chin beard
            drawScruffPinch(&body, x: ax - 1.5, y: 12.5, fill: "W")
            fillTube(&body, points: [(hx - 2, hy - 5), (hx - 5, hy - 10), (hx - 8.5, hy - 6.5)], r: 1.5, fill: "A", hi: "W")
            fillTube(&body, points: [(hx + 2, hy - 5), (hx - 1, hy - 11), (hx - 4.5, hy - 8.5)], r: 1.6, fill: "A", hi: "W")
            fillCircle(&body, cx: hx - 0.5, cy: hy - 5.0, r: 3.5, ch: "W")
            fillEllipse(&body, cx: hx + 1.5, cy: hy, rx: 6.4, ry: 5.4, base: "B", hi: "L", shade: "S")
            fillTube(&body, points: [(hx - 4, hy - 1), (hx - 7, hy + 2.5)], r: 1.4, fill: "B", hi: "L")
            fillTube(&body, points: [(hx + 3, hy + 4.5), (hx + 4, hy + 7.5)], r: 1.1, fill: "W", hi: "W")
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy + 2, ix + 4, "P"); setRaw(&g, iy + 2, ix + 5, "P")
        setRaw(&g, iy + 1, ix + 7, "O")
        drawStartledEyeRaw(&g, cx: ix + 2, cy: iy - 1, phase: phase)

        // Floating wool flakes
        let f1 = Int(phase * 3.0) % 8
        setRaw(&g, 46 + f1, Int(round(bx - 12.0)), "W")
        setRaw(&g, 44 + ((f1 + 4) % 8), Int(round(bx + 11.0)), "W")
        drawLiftSparkleRaw(&g, x: ax - 1.5, y: 8.0, phase: phase)
    }

    // MARK: 8. 申猴 — 3/4 俏皮抓头 + 紧箍 + 长尾乱勾

    private static func renderLiftedMonkey(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 29.0
        let midX = ax + swing * 4.5
        let bx = ax + swing * 8.5
        let hx = ax + 2.5 + swing * 1.5
        let hy = 19.5
        let kick = sin(phase * 5.8) * 3.5

        composeAnimal(&g) { body in
            // Long curled tail hooking playfully below
            let tw = sin(phase * 3.5) * 3.8
            fillTube(&body, points: [(bx - 5, 42), (bx - 11 + swing * 3, 49), (bx - 8 + swing * 5 + tw, 56), (bx - 3 + swing * 5 + tw, 55)], r: 1.3, fill: "B", hi: "L")

            // Dangling kicking legs
            fillLimb(&body, x0: bx - 3, y0: 42, x1: bx - 5, y1: 48, x2: bx - 6, y2: 54 + kick, rUpper: 2.0, rLower: 1.6, fill: "B", hi: "L")
            fillCircle(&body, cx: bx - 6, cy: 54 + kick, r: 1.7, ch: "W")
            fillLimb(&body, x0: bx + 3, y0: 42, x1: bx + 5, y1: 48, x2: bx + 6, y2: 54 - kick, rUpper: 2.0, rLower: 1.6, fill: "B", hi: "L")
            fillCircle(&body, cx: bx + 6, cy: 54 - kick, r: 1.7, ch: "W")

            // Agile 3/4 upright torso
            fillEllipse(&body, cx: (ax + bx) * 0.5, cy: 33.5, rx: 7.4, ry: 9.2, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 2.5, cy: 34.5, rx: 4.5, ry: 6.2, base: "W", hi: "W", shade: "W")

            // Far arm flailing out, near arm reaching up to scratch head!
            fillLimb(&body, x0: midX + 5, y0: 29, x1: midX + 10, y1: 31, x2: midX + 13, y2: 34 + kick * 0.7, rUpper: 1.8, rLower: 1.5, fill: "B", hi: "L")
            fillCircle(&body, cx: midX + 13, cy: 34 + kick * 0.7, r: 1.6, ch: "W")
            fillLimb(&body, x0: midX - 4, y0: 28, x1: midX - 9, y1: 22, x2: hx - 5, y2: hy - 5, rUpper: 1.8, rLower: 1.5, fill: "B", hi: "L")
            fillCircle(&body, cx: hx - 5, cy: hy - 5, r: 1.6, ch: "W")

            // Scruff pinch + 3/4 monkey head + heart-face mask + golden headband!
            drawScruffPinch(&body, x: ax - 2.0, y: 12.5, fill: "B")
            fillCircle(&body, cx: hx - 7.0, cy: hy - 0.5, r: 3.1, ch: "B")
            fillCircle(&body, cx: hx - 6.8, cy: hy - 0.5, r: 1.6, ch: "W")
            fillCircle(&body, cx: hx + 6.5, cy: hy - 0.5, r: 3.0, ch: "B")
            fillCircle(&body, cx: hx + 6.2, cy: hy - 0.5, r: 1.5, ch: "W")
            fillCircle(&body, cx: hx, cy: hy, r: 7.6, ch: "B")
            fillEllipse(&body, cx: hx + 1.6, cy: hy + 1.2, rx: 5.2, ry: 4.5, base: "W", hi: "W", shade: "W")
            fillCircle(&body, cx: hx + 0.4, cy: hy - 1.5, r: 2.4, ch: "W")
            fillCircle(&body, cx: hx + 3.4, cy: hy - 1.5, r: 2.4, ch: "W")
            for dx in -5...5 { setRaw(&body, Int(round(hy - 5.0)), Int(round(hx)) + dx, "A") }
            setRaw(&body, Int(round(hy - 5.7)), Int(round(hx + 1.5)), "R")
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy + 2, ix + 4, "P"); setRaw(&g, iy + 2, ix + 5, "P")
        drawStartledEyeRaw(&g, cx: ix + 2, cy: iy - 1, phase: phase)
        drawLiftSparkleRaw(&g, x: ax - 2.0, y: 8.0, phase: phase)
    }

    // MARK: 9. 酉鸡 — 3/4 锦羽扑棱 + 掉彩羽

    private static func renderLiftedRooster(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 30.0
        let bx = ax + swing * 7.0
        let hx = ax + 4.5 + swing * 1.4
        let hy = 20.5
        let flap = sin(phase * 9.0) * 5.0
        let k = sin(phase * 7.5) * 3.0

        composeAnimal(&g) { body in
            // 3-plume arching emerald/crimson/teal tail feathers drooping behind
            fillTube(&body, points: [(bx - 7, 36), (bx - 14, 34), (bx - 19, 41)], r: 1.9, fill: "R", hi: "A")
            fillTube(&body, points: [(bx - 7, 37.5), (bx - 15, 38), (bx - 19, 46)], r: 1.8, fill: "T", hi: "G")
            fillTube(&body, points: [(bx - 6, 39), (bx - 13, 42), (bx - 16, 49)], r: 1.6, fill: "G", hi: "A")

            // Golden legs kicking
            fillTube(&body, points: [(bx - 2, 43), (bx - 3, 52 + k)], r: 1.0, fill: "A", hi: "A")
            fillTube(&body, points: [(bx + 3, 43), (bx + 4, 52 - k)], r: 1.0, fill: "A", hi: "A")
            plotRaw(&body, [(Int(round(52 + k)), Int(round(bx - 4))), (Int(round(52 + k)), Int(round(bx - 1)))], "A")
            plotRaw(&body, [(Int(round(52 - k)), Int(round(bx + 3))), (Int(round(52 - k)), Int(round(bx + 6)))], "A")

            // Plump 3/4 feathered rooster body + flapping golden-orange wing
            fillEllipse(&body, cx: (ax + bx) * 0.5, cy: 35.5, rx: 9.6, ry: 9.2, base: "B", hi: "W", shade: "M")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 4.0, cy: 36.5, rx: 5.5, ry: 6.5, base: "W", hi: "W", shade: "B")
            fillEllipse(&body, cx: (ax + bx) * 0.5 - 3.5, cy: 34.0 - flap * 0.6, rx: 7.0, ry: 3.8, base: "S", hi: "A", shade: "S")

            // Scruff pinch + 3/4 rooster head + 3-lobed crimson comb + beak + wattle
            drawScruffPinch(&body, x: ax - 1.5, y: 14.0, fill: "B")
            fillCircle(&body, cx: hx - 2.0, cy: hy - 5.8, r: 1.7, ch: "R")
            fillCircle(&body, cx: hx + 0.2, cy: hy - 6.8, r: 1.9, ch: "R")
            fillCircle(&body, cx: hx + 2.4, cy: hy - 5.4, r: 1.6, ch: "R")
            fillCircle(&body, cx: hx, cy: hy, r: 5.2, ch: "B")
            fillCircle(&body, cx: hx + 2.6, cy: hy + 4.5, r: 1.7, ch: "R")
            let ix = Int(round(hx)), iy = Int(round(hy))
            plotRaw(&body, [(iy - 1, ix + 5), (iy, ix + 5), (iy, ix + 6), (iy, ix + 7), (iy, ix + 8), (iy + 1, ix + 5), (iy + 1, ix + 6)], "A")
        }

        drawStartledEyeRaw(&g, cx: Int(round(hx + 1.5)), cy: Int(round(hy - 1.0)), phase: phase)

        // Floating colorful feathers!
        let fOff = Int(phase * 4.0) % 10
        setRaw(&g, 38 + fOff, Int(round(bx - 16.0)), "R")
        setRaw(&g, 40 + ((fOff + 5) % 10), Int(round(bx + 13.0)), "G")
        drawLiftSparkleRaw(&g, x: ax - 1.5, y: 9.5, phase: phase)
    }

    // MARK: 10. 戌狗 — 3/4 柴犬飞机耳 + 凌空狗刨

    private static func renderLiftedDog(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 28.0
        let midX = ax + swing * 4.5
        let bx = ax + swing * 8.2
        let hx = ax + 4.5 + swing * 1.5
        let hy = 19.5
        let pad1 = sin(phase * 6.5) * 3.5
        let pad2 = cos(phase * 6.5) * 3.5

        composeAnimal(&g) { body in
            // Fluffy cinnamon-roll Shiba tail wagging fast behind
            let wag = sin(phase * 5.0) * 2.2
            fillCircle(&body, cx: bx - 8.5 + wag * 0.4, cy: 38.0, r: 4.0, ch: "B")
            fillCircle(&body, cx: bx - 8.0 + wag * 0.4, cy: 38.2, r: 1.9, ch: "W")

            // Far air-paddling paws
            fillLimb(&body, x0: midX + 3, y0: 29, x1: midX + 8, y1: 31, x2: midX + 11, y2: 34 + pad1, rUpper: 2.0, rLower: 1.6, fill: "S", hi: "B")
            fillCircle(&body, cx: midX + 11, cy: 34 + pad1, r: 1.6, ch: "W")
            fillLimb(&body, x0: bx - 3, y0: 42, x1: bx - 5, y1: 48, x2: bx - 6, y2: 53 + pad2, rUpper: 2.1, rLower: 1.7, fill: "S", hi: "B")
            fillCircle(&body, cx: bx - 6, cy: 53 + pad2, r: 1.7, ch: "W")

            // Plump Shiba torso
            fillEllipse(&body, cx: (ax + bx) * 0.5, cy: 34.5, rx: 8.8, ry: 9.8, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 3.2, cy: 35.5, rx: 5.0, ry: 6.8, base: "W", hi: "W", shade: "W")

            // Near air-paddling paws (凌空狗刨)
            fillLimb(&body, x0: midX + 4, y0: 30, x1: midX + 9, y1: 33, x2: midX + 12, y2: 37 - pad1, rUpper: 2.1, rLower: 1.7, fill: "B", hi: "L")
            fillCircle(&body, cx: midX + 12, cy: 37 - pad1, r: 1.7, ch: "W")
            fillLimb(&body, x0: bx + 1, y0: 43, x1: bx + 2, y1: 49, x2: bx + 3, y2: 55 - pad2, rUpper: 2.2, rLower: 1.8, fill: "B", hi: "L")
            fillCircle(&body, cx: bx + 3, cy: 55 - pad2, r: 1.8, ch: "W")

            // Red collar + swinging gold bell
            fillTube(&body, points: [(hx - 5.5, 26.5), (hx + 2.0, 28.5)], r: 1.2, fill: "R", hi: "R")
            fillCircle(&body, cx: hx + 2.8, cy: 29.5, r: 1.5, ch: "A")

            // Scruff pinch + 3/4 Shiba head with airplane ears + cream mask
            drawScruffPinch(&body, x: ax - 2.0, y: 12.0, fill: "B")
            fillTube(&body, points: [(hx - 4, hy - 4), (hx - 10, hy - 5.5)], r: 1.8, fill: "S", hi: "B")
            fillTube(&body, points: [(hx + 1, hy - 4), (hx - 3, hy - 8.5)], r: 1.8, fill: "B", hi: "L")
            fillEllipse(&body, cx: hx, cy: hy, rx: 8.6, ry: 7.2, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: hx + 3.0, cy: hy + 2.4, rx: 6.4, ry: 4.2, base: "W", hi: "W", shade: "W")
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy - 4, ix + 3, "W"); setRaw(&g, iy - 4, ix + 4, "W")
        plotRaw(&g, [(iy + 1, ix + 8), (iy + 2, ix + 8), (iy + 1, ix + 7)], "O")
        let pant = Int(round(sin(phase * 6.0) * 0.8))
        plotRaw(&g, [(iy + 4, ix + 5), (iy + 5 + pant, ix + 5), (iy + 5 + pant, ix + 6)], "P")
        drawStartledEyeRaw(&g, cx: ix + 3, cy: iy - 1, phase: phase)
        drawLiftSparkleRaw(&g, x: ax - 2.0, y: 7.5, phase: phase)
    }

    // MARK: 11. 亥猪 — 3/4 圆滚滚扑腾小短蹄

    private static func renderLiftedPig(_ g: inout [[Character]], swing: Double, phase: Double) {
        let ax = 28.0
        let midX = ax + swing * 4.0
        let bx = ax + swing * 7.2
        let hx = ax + 4.0 + swing * 1.3
        let hy = 22.0
        let w = sin(phase * 7.5) * 2.5

        composeAnimal(&g) { body in
            // Curly pink tail behind
            let b = sin(phase * 3.0) * 1.0
            fillTube(&body, points: [(bx - 10, 38), (bx - 13, 36 + b), (bx - 14.5, 38.5 + b), (bx - 12.5, 39.5 + b)], r: 1.0, fill: "P", hi: "W")

            // Four short frantic wiggling trotters!
            fillCapsule(&body, x0: midX + 5, y0: 33, x1: midX + 11, y1: 34 + w, r: 1.8, fill: "P", hi: "B")
            fillCapsule(&body, x0: midX + 6, y0: 37, x1: midX + 12, y1: 39 - w, r: 1.8, fill: "P", hi: "B")
            fillCapsule(&body, x0: bx - 4, y0: 44, x1: bx - 5, y1: 50 - w, r: 2.0, fill: "P", hi: "B")
            fillCapsule(&body, x0: bx + 3, y0: 44, x1: bx + 5, y1: 50 + w, r: 2.0, fill: "P", hi: "B")

            // Ultra-round squishy 3/4 pink piglet body + head merged smoothly
            fillEllipse(&body, cx: (ax + bx) * 0.5, cy: 36.0, rx: 11.2, ry: 11.2, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: (ax + bx) * 0.5 + 3.5, cy: 37.0, rx: 6.5, ry: 7.2, base: "W", hi: "W", shade: "B")

            drawScruffPinch(&body, x: ax - 2.0, y: 13.5, fill: "B")
            fillEllipse(&body, cx: hx, cy: hy, rx: 8.6, ry: 7.4, base: "B", hi: "L", shade: "S")
            // Floppy folded ears
            fillEllipse(&body, cx: hx - 3.5, cy: hy - 5.5, rx: 3.4, ry: 2.6, base: "S", hi: "B", shade: "S")
            fillEllipse(&body, cx: hx + 1.5, cy: hy - 5.2, rx: 3.2, ry: 2.5, base: "B", hi: "L", shade: "S")
            // Signature upturned pink oval snout
            fillEllipse(&body, cx: hx + 8.5, cy: hy + 1.0, rx: 3.6, ry: 4.2, base: "P", hi: "W", shade: "S")
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy + 1, ix + 8, "O"); setRaw(&g, iy + 1, ix + 10, "O")
        plotRaw(&g, [(iy + 3, ix + 3), (iy + 3, ix + 4)], "P")
        drawSquintEyeRaw(&g, cx: ix + 3, cy: iy - 2)
        drawLiftSparkleRaw(&g, x: ax - 2.0, y: 9.0, phase: phase)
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

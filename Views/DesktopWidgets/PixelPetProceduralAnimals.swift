import AppKit
import Foundation

// MARK: - Unified Procedural Pet Posture & Motion Model (All 11 Non-Dragon Zodiacs)

enum PetActionPosture: String, CaseIterable {
    case idle
    case roaming
    case signatureA   // 招牌动作 1（啃奶酪/刨蹄/伏地蓄势/啃萝卜/盘身昂首/扬蹄长嘶/嚼三叶草/吃香蕉/晨鸣/乖巧坐/嗅宝）
    case signatureB   // 招牌动作 2（立耳探风/悠闲反刍/虎啸山林/竖耳望月/吐信探路/低头吃草/云端欢跃/搭凉棚远眺/低头啄米/前趴邀玩/啃苹果）
    case signatureC   // 招牌动作 3（洗脸理须/仰首哞鸣/伸懒腰/洗耳朵/灵蛇游韵/甩鬃踏步/蓬松抖毛/翻跟头/振翅炫羽/叼骨头/打滚撒娇）
    case signatureD   // 招牌动作 4（踏星腾跃 / 御云飞姿）
    case signatureE   // 招牌动作 5（星宿显圣 / 仰望星穹）

    static var showcasePostures: [PetActionPosture] {
        [.signatureA, .signatureB, .signatureC, .signatureD, .signatureE]
    }

    func poeticBubble(for theme: PixelPetTheme) -> String {
        switch theme {
        case .zodiacRat:
            switch self {
            case .signatureA: return L("咔嚓啃奶酪 ~", "Nibbling cheese ~")
            case .signatureB: return L("立耳嗅动静 ~", "Sniffing around ~")
            case .signatureC: return L("理理小胡须 ~", "Grooming whiskers ~")
            case .signatureD: return L("踏星轻跃 ~", "Starlight leap ~")
            case .signatureE: return L("虚日鼠 · 观星祈瑞", "Xu Rat · Stargazing")
            default:          return theme.petGreeting
            }
        case .zodiacOx:
            switch self {
            case .signatureA: return L("刨蹄蓄力中 ~", "Pawing the ground ~")
            case .signatureB: return L("卧地反刍慢悠悠 ~", "Resting & chewing cud ~")
            case .signatureC: return L("哞——稳如泰山！", "Moo — steady as a rock!")
            case .signatureD: return L("瑞牛踏云奔腾 ~", "Cloud-treading gallop ~")
            case .signatureE: return L("牛金牛 · 承星镇宇", "Niu Ox · Star Guardian")
            default:          return theme.petGreeting
            }
        case .zodiacTiger:
            switch self {
            case .signatureA: return L("伏地蓄势 ~", "Crouching to pounce ~")
            case .signatureB: return L("嗷呜——虎啸山林！", "Roar — king of beasts!")
            case .signatureC: return L("大猫伸懒腰 ~", "Big cat stretch ~")
            case .signatureD: return L("飞虎越星涧！", "Soaring star pounce!")
            case .signatureE: return L("尾火虎 · 啸月引星", "Wei Tiger · Moonlit Star")
            default:          return theme.petGreeting
            }
        case .zodiacRabbit:
            switch self {
            case .signatureA: return L("嘎嘣脆萝卜 ~", "Munching carrot ~")
            case .signatureB: return L("竖耳望月 ~", "Ears up listening ~")
            case .signatureC: return L("洗洗长耳朵 ~", "Grooming long ears ~")
            case .signatureD: return L("玉兔奔月 ~", "Leaping to the moon ~")
            case .signatureE: return L("房日兔 · 桂影映星", "Fang Rabbit · Lunar Aura")
            default:          return theme.petGreeting
            }
        case .zodiacSnake:
            switch self {
            case .signatureA: return L("盘身昂首 ~", "Coiled & alert ~")
            case .signatureB: return L("吐信探路 ~", "Scenting the air ~")
            case .signatureC: return L("灵蛇游韵 ~", "Swaying gracefully ~")
            case .signatureD: return L("腾蛇乘雾 ~", "Gliding through mist ~")
            case .signatureE: return L("翼火蛇 · 盘星吐翠", "Yi Snake · Jade Star")
            default:          return theme.petGreeting
            }
        case .zodiacHorse:
            switch self {
            case .signatureA: return L("扬蹄长嘶！", "Rearing proudly!")
            case .signatureB: return L("悠然啃青草 ~", "Grazing peacefully ~")
            case .signatureC: return L("哒哒踏清风 ~", "Prancing in the breeze ~")
            case .signatureD: return L("天马行空！", "Celestial steed soaring!")
            case .signatureE: return L("星日马 · 昂首望河汉", "Xing Horse · Milky Way")
            default:          return theme.petGreeting
            }
        case .zodiacGoat:
            switch self {
            case .signatureA: return L("嚼嚼三叶草 ~", "Nibbling clover ~")
            case .signatureB: return L("咩咩云端跃 ~", "Bouncy wool hop ~")
            case .signatureC: return L("抖抖蓬松毛 ~", "Fluffy wool shake ~")
            case .signatureD: return L("瑞羊踏云漫步 ~", "Floating on starlight ~")
            case .signatureE: return L("鬼金羊 · 沐星拂云", "Gui Goat · Starlit Mist")
            default:          return theme.petGreeting
            }
        case .zodiacMonkey:
            switch self {
            case .signatureA: return L("香甜仙桃 ~", "Juicy celestial peach ~")
            case .signatureB: return L("火眼金睛观四方 ~", "Golden gaze scanning ~")
            case .signatureC: return L("凌空舞棒破苍穹！", "Spinning Jingu Bang!")
            case .signatureD: return L("大圣御筋斗云去！", "Wukong riding Somersault Cloud!")
            case .signatureE: return L("觜火猴 · 揽星戏月", "Zui Monkey · Star Catcher")
            default:          return theme.petGreeting
            }
        case .zodiacRooster:
            switch self {
            case .signatureA: return L("喔喔喔——破晓啦！", "Cock-a-doodle-doo!")
            case .signatureB: return L("笃笃啄金米 ~", "Pecking golden grain ~")
            case .signatureC: return L("抖擞锦羽 ~", "Flapping proud wings ~")
            case .signatureD: return L("金鸡凌风展翅 ~", "Gliding on golden wings ~")
            case .signatureE: return L("昴日鸡 · 鸣晓唤星", "Mao Rooster · Dawn Star")
            default:          return theme.petGreeting
            }
        case .zodiacDog:
            switch self {
            case .signatureA: return L("汪汪！乖巧坐好 ~", "Good boy sit ~")
            case .signatureB: return L("前趴邀你玩 ~", "Play bow! Let's play ~")
            case .signatureC: return L("抱啃大骨头真香 ~", "Gnawing a big bone ~")
            case .signatureD: return L("天犬逐流星 ~", "Chasing a shooting star ~")
            case .signatureE: return L("娄金狗 · 守星望夜", "Lou Dog · Starry Watch")
            default:          return theme.petGreeting
            }
        case .zodiacPig:
            switch self {
            case .signatureA: return L("拱鼻寻宝中 ~", "Snuffling for luck ~")
            case .signatureB: return L("咔哧红苹果 ~", "Munching crisp apple ~")
            case .signatureC: return L("福气满满哒 ~", "Rolling in good luck ~")
            case .signatureD: return L("福猪御云游 ~", "Drifting on lucky cloud ~")
            case .signatureE: return L("室火猪 · 聚星纳福", "Shi Pig · Lucky Stars")
            default:          return theme.petGreeting
            }
        case .zodiacDragon:
            return theme.petGreeting
        }
    }
}

struct PetMotionState: Equatable {
    var posture: PetActionPosture = .idle
    var speed: Double = 0.0
    var breathScale: Double = 1.0
}

// MARK: - Stylized Native 64x64 Silhouette-First Pixel-Art Engine

enum ProceduralPetComposer {
    static let cols = 64
    static let rows = 64
    static let groundY: Double = 55.0

    struct Flags {
        var walking: Bool = false
        var happy: Bool = false
        var typing: Bool = false
        var typingRight: Bool = false
        var overheated: Bool = false
        var sleeping: Bool = false
        var scanning: Bool = false
        var cleaning: Bool = false
        var peekingEdge: PetScreenEdge? = nil
        var peekLook: PetPeekDirection = .center
    }

    static func grid(
        for theme: PixelPetTheme,
        state: PixelPetState,
        phase: Double,
        motion: PetMotionState = PetMotionState()
    ) -> [[Character]] {
        #if !PET_WORLD_SCREENSAVER
        switch state {
        case .dragging(let swing):
            return PetLiftComposer.grid(for: theme, swing: swing, phase: phase)
        case .stageExit(let progress):
            return PetStageComposer.grid(for: theme, isEntrance: false, progress: progress, phase: phase)
        case .stageEntrance(let progress):
            return PetStageComposer.grid(for: theme, isEntrance: true, progress: progress, phase: phase)
        default:
            break
        }
        #endif
        var g = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)
        let f = extractFlags(state)

        let activePosture: PetActionPosture
        if f.walking {
            activePosture = .roaming
        } else if f.happy || f.typing || f.sleeping || f.scanning || f.cleaning || f.peekingEdge != nil {
            activePosture = .idle
        } else {
            activePosture = motion.posture
        }

        // Subtle background atmospheric cloud only for celestial postures (never obscuring feet!)
        if (activePosture == .signatureD || activePosture == .signatureE) && !f.sleeping && f.peekingEdge == nil {
            let drift = sin(phase * 0.55) * 2.2
            drawMistBank(&g, cx: 32.0 + drift, cy: 55.0, rx: 21.0, ry: 4.0, ch: "N")
        }

        if activePosture == .signatureD && !f.sleeping {
            renderCelestialLeap(&g, theme: theme, phase: phase)
        } else if activePosture == .signatureE && !f.sleeping {
            renderStarMansionAscension(&g, theme: theme, phase: phase)
        } else {
            switch theme {
            case .zodiacRat:     renderRat(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacOx:      renderOx(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacTiger:   renderTiger(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacRabbit:  renderRabbit(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacSnake:   renderSnake(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacHorse:   renderHorse(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacGoat:    renderGoat(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacMonkey:  renderMonkey(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacRooster: renderRooster(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacDog:     renderDog(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacPig:     renderPig(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacDragon:  break
            }
        }

        if let edge = f.peekingEdge {
            applyEdgePeekOverlay(&g, edge: edge, look: f.peekLook, phase: phase)
        }
        applyCommonOverlays(&g, theme: theme, flags: f, phase: phase)
        return g
    }

    private static func extractFlags(_ state: PixelPetState) -> Flags {
        var f = Flags()
        switch state {
        case .idle: break
        case .walking: f.walking = true
        case .typing(let right, let hot):
            f.typing = true; f.typingRight = right; f.overheated = hot
        case .happy: f.happy = true
        case .sleeping: f.sleeping = true
        case .scanningSkill: f.scanning = true
        case .cleaningSkill: f.cleaning = true
        case .peeking(let edge, let look):
            f.peekingEdge = edge; f.peekLook = look
        case .dragging, .stageExit, .stageEntrance, .crossingScreen:
            break
        }
        return f
    }

    // MARK: - Silhouette-First Unified Outliner (Eliminates "Sausage-Limb" Joints)

    private static func composeAnimal(_ g: inout [[Character]], draw: (inout [[Character]]) -> Void) {
        var body = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)
        draw(&body)
        // 1px crisp external outline around the unified solid silhouette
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

    // MARK: - STYLE A: 威严神兽系 — 寅虎 (Tiger) & 丑牛 (Ox)

    private static func renderTiger(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.39) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -3.0 : (f.peekLook == .down ? 3.0 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 4.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.7
            composeAnimal(&g) { body in
                // Curled mighty tiger resting with chin on paws
                fillTube(&body, points: [(16, 48), (9, 43), (11, 35), (17, 34)], r: 1.9, fill: "B", hi: "L")
                fillEllipse(&body, cx: 29, cy: 47 + b * 0.5, rx: 14.5, ry: 7.5, base: "B", hi: "L", shade: "B")
                fillEllipse(&body, cx: 30, cy: 51 + b * 0.5, rx: 10.0, ry: 3.0, base: "W", hi: "W", shade: "M")
                applyTigerStripes(&body, cx: 28, cy: 43 + b * 0.5, spanX: 11, height: 6)
                fillCapsule(&body, x0: 40, y0: 52, x1: 49, y1: 53, r: 2.2, fill: "W", hi: "W")
                drawTigerHeadBody(&body, hx: 44, hy: 42 + b * 0.4, roar: false)
            }
            drawClosedEyeRaw(&g, cx: 46, cy: 41 + Int(round(b * 0.4)))
            return
        }

        let isCrouch = (posture == .signatureA)
        let isRoar = (posture == .signatureB || f.cleaning)
        let isStretch = (posture == .signatureC)
        let stride = f.walking ? phase * 2.8 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.6 : sin(phase * 1.0) * 0.6
        let cx = 27.0 + peekDx
        let cy = (isCrouch ? 41.0 : (isRoar ? 37.5 : 39.0)) - bob

        let hx = cx + 15.0
        let hy = (isCrouch ? cy + 1.0 : (isRoar ? cy - 8.5 : (isStretch ? cy + 3.0 : cy - 6.5))) + peekDy * 0.7

        composeAnimal(&g) { body in
            // 1. Thick sweeping striped tiger tail
            var tailPts: [(Double, Double)] = []
            for i in 0...9 {
                let u = Double(i) / 9.0
                let wave = sin(phase * (isCrouch ? 3.2 : 1.4) - u * 2.8) * (1.5 + u * 2.5)
                let tx = (cx - 12.0) - u * 9.5
                let ty = (cy - 1.0) - sin(u * .pi * 0.85) * (isStretch ? 15.0 : 12.5) + wave
                tailPts.append((tx, ty))
            }
            fillTube(&body, points: tailPts, r: 2.0, fill: "B", hi: "L")
            for i in Swift.stride(from: 2, to: tailPts.count - 1, by: 2) {
                fillCircle(&body, cx: tailPts[i].0, cy: tailPts[i].1, r: 1.6, ch: "S")
            }

            let sA = f.walking ? sin(stride) * 4.5 : 0
            let sB = f.walking ? sin(stride + .pi) * 4.5 : 0

            // 2. Far muscular legs (darker tone "M"/"B" for depth, merged seamlessly!)
            fillLimb(&body, x0: cx - 9, y0: cy + 3, x1: cx - 11 + sB * 0.5, y1: cy + 9, x2: cx - 10 + sB, y2: groundY, rUpper: 3.0, rLower: 2.2, fill: "B", hi: "B")
            if isRoar {
                fillLimb(&body, x0: cx + 7, y0: cy + 1, x1: cx + 13, y1: cy + 4, x2: cx + 16, y2: cy + 8, rUpper: 2.8, rLower: 2.1, fill: "B", hi: "B")
            } else {
                let fx = isStretch ? cx + 16 : (cx + 8 + sA)
                fillLimb(&body, x0: cx + 7, y0: cy + 3, x1: cx + 9 + sA * 0.4, y1: cy + 9, x2: fx, y2: groundY, rUpper: 3.0, rLower: 2.2, fill: "B", hi: "B")
            }

            // 3. Mighty broad-shouldered feline torso
            if isStretch {
                fillTube(&body, points: [(cx - 11, cy - 5), (cx - 2, cy - 1), (cx + 8, cy + 5), (cx + 13, cy + 6)], r: 6.2, fill: "B", hi: "L")
            } else if isCrouch {
                fillTube(&body, points: [(cx - 11, cy - 5), (cx - 1, cy - 1), (cx + 9, cy + 4)], r: 6.6, fill: "B", hi: "L")
            } else {
                fillEllipse(&body, cx: cx - 2, cy: cy + 0.5, rx: 12.5, ry: 6.8, base: "B", hi: "L", shade: "B")
                fillEllipse(&body, cx: cx + 7, cy: cy - 1.5, rx: 8.5, ry: 7.2, base: "B", hi: "L", shade: "B") // proud chest/shoulder
                fillEllipse(&body, cx: cx + 2, cy: cy + 5.0, rx: 9.0, ry: 2.6, base: "W", hi: "W", shade: "M")
            }
            applyTigerStripes(&body, cx: cx, cy: cy - 3.5, spanX: 11, height: 6)

            // 4. Near muscular legs + white tiger paws
            fillLimb(&body, x0: cx - 7, y0: cy + 4, x1: cx - 9 + sA * 0.5, y1: cy + 10, x2: cx - 8 + sA, y2: groundY, rUpper: 3.2, rLower: 2.3, fill: "B", hi: "L")
            fillEllipse(&body, cx: cx - 7 + sA, cy: groundY - 0.8, rx: 2.8, ry: 1.6, base: "W", hi: "W", shade: "M")
            // Subtle inner crease separating thigh from belly
            drawCrease(&body, x0: cx - 9, y0: cy + 4, x1: cx - 6, y1: cy + 7, ch: "S")

            if isRoar {
                let lift = sin(phase * 3.0) * 1.8
                fillLimb(&body, x0: cx + 9, y0: cy + 1, x1: cx + 15, y1: cy + 4 - lift, x2: cx + 19, y2: cy + 7 - lift, rUpper: 3.0, rLower: 2.3, fill: "B", hi: "L")
                fillCircle(&body, cx: cx + 19, cy: cy + 7 - lift, r: 2.3, ch: "W")
            } else if isStretch {
                fillLimb(&body, x0: cx + 9, y0: cy + 6, x1: cx + 16, y1: groundY - 2, x2: cx + 22, y2: groundY, rUpper: 3.0, rLower: 2.2, fill: "B", hi: "L")
                fillEllipse(&body, cx: cx + 22, cy: groundY - 0.8, rx: 2.8, ry: 1.6, base: "W", hi: "W", shade: "M")
            } else {
                let tapY = (f.typing && f.typingRight) ? -3.0 : 0.0
                fillLimb(&body, x0: cx + 9, y0: cy + 3.5, x1: cx + 10.5 + sB * 0.5, y1: cy + 10 + tapY * 0.4, x2: cx + 10.5 + sB, y2: groundY + tapY, rUpper: 3.2, rLower: 2.3, fill: "B", hi: "L")
                fillEllipse(&body, cx: cx + 11.5 + sB, cy: groundY - 0.8 + tapY, rx: 2.8, ry: 1.6, base: "W", hi: "W", shade: "M")
                drawCrease(&body, x0: cx + 6, y0: cy + 3, x1: cx + 9, y1: cy + 7, ch: "S")
            }

            // 5. Noble Wide-Browed Tiger Head
            drawTigerHeadBody(&body, hx: hx, hy: hy, roar: isRoar)
        }

        // Fierce amber tiger eyes + whiskers + roar arcs
        let ex = Int(round(hx + 2.5)), ey = Int(round(hy - 0.5))
        if f.happy {
            drawHappyEyeRaw(&g, cx: ex, cy: ey)
        } else if blink {
            drawClosedEyeRaw(&g, cx: ex, cy: ey)
        } else {
            // Fierce brow + amber-black-white eye
            plotRaw(&g, [(ey - 2, ex - 1), (ey - 2, ex), (ey - 2, ex + 1), (ey - 1, ex + 2)], "O")
            plotRaw(&g, [(ey - 1, ex), (ey, ex), (ey, ex + 1)], "E")
            setRaw(&g, ey - 1, ex + 1, "W")
            setRaw(&g, ey, ex - 1, "A")
        }
        drawWhiskersRaw(&g, x: Int(round(hx + 5)), y: Int(round(hy + 3)), dir: 1, phase: phase)
        if isRoar {
            drawSoundArcsRaw(&g, x: Int(round(hx + 11)), y: Int(round(hy + 1)), phase: phase, ch: "A")
        }
    }

    private static func drawTigerHeadBody(_ body: inout [[Character]], hx: Double, hy: Double, roar: Bool) {
        // Rounded tiger ears
        fillCircle(&body, cx: hx - 5.5, cy: hy - 6.8, r: 3.2, ch: "S")
        fillCircle(&body, cx: hx + 3.5, cy: hy - 6.8, r: 3.2, ch: "B")
        fillCircle(&body, cx: hx + 3.5, cy: hy - 6.5, r: 1.6, ch: "P")

        // Broad majestic feline cranium + fuller white cheek ruffs
        fillEllipse(&body, cx: hx, cy: hy, rx: 9.4, ry: 8.0, base: "B", hi: "L", shade: "B")
        fillEllipse(&body, cx: hx - 2.5, cy: hy + 3.4, rx: 5.8, ry: 4.0, base: "W", hi: "W", shade: "M")
        fillEllipse(&body, cx: hx + 5.2, cy: hy + 2.7, rx: 4.4, ry: 3.4, base: "W", hi: "W", shade: "M")

        // Bold forehead "王" mark + cheek stripes
        let fx = Int(round(hx + 0.5)), fy = Int(round(hy - 5.5))
        plotRaw(&body, [
            (fy - 2, fx - 2), (fy - 2, fx - 1), (fy - 2, fx), (fy - 2, fx + 1), (fy - 2, fx + 2),
            (fy - 1, fx),
            (fy, fx - 2), (fy, fx - 1), (fy, fx), (fy, fx + 1), (fy, fx + 2),
            (fy + 1, fx),
            (fy + 2, fx - 1), (fy + 2, fx), (fy + 2, fx + 1)
        ], "S")
        plotRaw(&body, [(fy + 3, fx - 6), (fy + 4, fx - 5), (fy + 5, fx - 6)], "S")

        // Pink nose + roaring fangs
        fillCircle(&body, cx: hx + 8.0, cy: hy + 1.2, r: 1.3, ch: "P")
        if roar {
            fillCircle(&body, cx: hx + 6.5, cy: hy + 4.2, r: 1.8, ch: "R")
            setRaw(&body, Int(round(hy + 3.2)), Int(round(hx + 7.8)), "W")
            setRaw(&body, Int(round(hy + 5.0)), Int(round(hx + 7.2)), "W")
        }
    }

    private static func applyTigerStripes(_ body: inout [[Character]], cx: Double, cy: Double, spanX: Int, height: Int) {
        let bx = Int(round(cx)), by = Int(round(cy))
        for offset in stride(from: -spanX + 2, through: spanX - 2, by: 4) {
            for dy in 0..<height {
                let r = by + dy
                let c = bx + offset - (dy / 2)
                for dc in 0...1 {
                    let cc = c + dc
                    if body.indices.contains(r) && body[r].indices.contains(cc) && (body[r][cc] == "B" || body[r][cc] == "L") {
                        body[r][cc] = "S"
                    }
                }
            }
        }
    }

    private static func renderOx(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.36) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.5 : (f.peekLook == .down ? 2.5 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.55) * 0.6
            drawGrassPatchRaw(&g, x: 12, y: 55, width: 38)
            composeAnimal(&g) { body in
                fillTube(&body, points: [(13, 47), (9, 50), (12, 53)], r: 1.1, fill: "S", hi: "B")
                fillEllipse(&body, cx: 28, cy: 46 + b * 0.5, rx: 16.0, ry: 8.5, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 25, cy: 42 + b * 0.5, rx: 7.0, ry: 4.5, base: "S", hi: "B", shade: "S")
                drawOxHeadBody(&body, hx: 44, hy: 43 + b * 0.4, tilt: 0.15, bellow: false, chew: false, phase: phase)
            }
            drawClosedEyeRaw(&g, cx: 46, cy: 42 + Int(round(b * 0.4)))
            return
        }

        let isPawing = (posture == .signatureA)
        let isChewing = (posture == .signatureB)
        let isBellow = (posture == .signatureC || f.cleaning)
        let stride = f.walking ? phase * 2.1 : phase * 0.8
        let bob = f.walking ? abs(sin(stride)) * 1.2 : sin(phase * 0.9) * 0.5
        let cx = 27.0 + peekDx

        if isChewing {
            let b = sin(phase * 0.8) * 0.4
            let cy = 46.5 + b * 0.4
            let hx = cx + 15.5
            let hy = cy - 3.5 + peekDy * 0.5
            drawGrassPatchRaw(&g, x: 11, y: Int(groundY), width: 40)
            composeAnimal(&g) { body in
                let tailSway = sin(phase * 1.4) * 2.0
                fillTube(&body, points: [(cx - 14, cy + 1), (cx - 18, cy + 5 + tailSway * 0.3), (cx - 15, cy + 8)], r: 1.1, fill: "S", hi: "B")
                fillCircle(&body, cx: cx - 15, cy: cy + 8.5, r: 2.0, ch: "S")
                fillCapsule(&body, x0: cx - 9, y0: cy + 5, x1: cx - 4, y1: groundY - 0.5, r: 2.4, fill: "S", hi: "B")
                fillCapsule(&body, x0: cx + 6, y0: cy + 5, x1: cx + 11, y1: groundY - 0.5, r: 2.5, fill: "B", hi: "L")
                fillEllipse(&body, cx: cx - 1, cy: cy, rx: 15.0, ry: 8.2, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 6.5, cy: cy - 4.0, rx: 7.5, ry: 5.5, base: "B", hi: "L", shade: "B")
                fillEllipse(&body, cx: cx - 2.0, cy: cy - 2.0, rx: 6.5, ry: 4.0, base: "S", hi: "B", shade: "S")
                drawOxHeadBody(&body, hx: hx, hy: hy, tilt: 0.08, bellow: false, chew: true, phase: phase)
            }
            let ex = Int(round(hx + 2.5)), ey = Int(round(hy - 1.5))
            if f.happy {
                drawHappyEyeRaw(&g, cx: ex, cy: ey)
            } else if blink {
                drawClosedEyeRaw(&g, cx: ex, cy: ey)
            } else {
                drawBrightEyeRaw(&g, cx: ex, cy: ey)
            }
            let nx = Int(round(hx + 7.0)), ny = Int(round(hy + 2.8))
            setRaw(&g, ny, nx - 1, "O"); setRaw(&g, ny, nx + 2, "O")
            plotRaw(&g, [(ny + 2, nx - 1), (ny + 3, nx), (ny + 3, nx + 1), (ny + 2, nx + 2)], "A")
            plotRaw(&g, [(ny + 2, nx + 3), (ny + 1, nx + 4), (ny + 1, nx + 5), (ny, nx + 6)], "G")
            return
        }

        let cy = 37.5 - bob + (isPawing ? 2.2 : (isBellow ? -1.5 : 0))
        let hx = cx + 15.5
        let hy = cy - 4.5 + (isPawing ? 6.0 : (isBellow ? -4.5 : 0)) + peekDy * 0.7
        let tilt = isPawing ? 0.45 : (isBellow ? -0.45 : 0.0)

        composeAnimal(&g) { body in
            let tailSway = sin(phase * (isPawing ? 3.8 : 1.5)) * 3.0
            fillTube(&body, points: [(cx - 13, cy - 2), (cx - 17, cy + 4), (cx - 18 + tailSway, cy + 11)], r: 1.1, fill: "S", hi: "B")
            fillCircle(&body, cx: cx - 18 + tailSway, cy: cy + 12.5, r: 2.2, ch: "S")

            let sA = f.walking ? sin(stride) * 3.6 : 0
            let sB = f.walking ? sin(stride + .pi) * 3.6 : 0

            fillLimb(&body, x0: cx - 9, y0: cy + 5, x1: cx - 10 + sB * 0.5, y1: cy + 11, x2: cx - 10 + sB, y2: groundY, rUpper: 3.1, rLower: 2.2, fill: "S", hi: "S")
            fillLimb(&body, x0: cx + 8, y0: cy + 5, x1: cx + 9 + sA * 0.5, y1: cy + 11, x2: cx + 9 + sA, y2: groundY, rUpper: 3.2, rLower: 2.2, fill: "S", hi: "S")

            fillEllipse(&body, cx: cx - 1, cy: cy + 0.5, rx: 14.0, ry: 9.0, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: cx + 6.5, cy: cy - 4.2, rx: 8.0, ry: 6.5, base: "B", hi: "L", shade: "B")
            fillEllipse(&body, cx: cx - 2.0, cy: cy - 2.0, rx: 6.5, ry: 4.5, base: "S", hi: "B", shade: "S")
            fillEllipse(&body, cx: cx + 1.5, cy: cy + 6.2, rx: 9.0, ry: 2.5, base: "W", hi: "W", shade: "M")

            fillLimb(&body, x0: cx - 7, y0: cy + 5, x1: cx - 8 + sA * 0.5, y1: cy + 12, x2: cx - 8 + sA, y2: groundY, rUpper: 3.2, rLower: 2.3, fill: "B", hi: "L")
            fillEllipse(&body, cx: cx - 8 + sA, cy: groundY - 0.8, rx: 2.5, ry: 1.5, base: "S", hi: "S", shade: "S")
            drawCrease(&body, x0: cx - 9, y0: cy + 5, x1: cx - 6, y1: cy + 8, ch: "S")

            if isPawing {
                let scrape = sin(phase * 4.5)
                let pawX = cx + 11.5 + scrape * 4.5
                let pawY = groundY - max(0, scrape) * 4.2
                fillLimb(&body, x0: cx + 10, y0: cy + 5, x1: cx + 13.5, y1: cy + 10, x2: pawX, y2: pawY, rUpper: 3.2, rLower: 2.3, fill: "B", hi: "L")
                fillEllipse(&body, cx: pawX, cy: pawY - 0.8, rx: 2.5, ry: 1.5, base: "S", hi: "S", shade: "S")
            } else {
                let tapY = (f.typing && f.typingRight) ? -2.5 : 0.0
                fillLimb(&body, x0: cx + 10, y0: cy + 5, x1: cx + 11 + sB * 0.5, y1: cy + 12 + tapY * 0.4, x2: cx + 11 + sB, y2: groundY + tapY, rUpper: 3.2, rLower: 2.3, fill: "B", hi: "L")
                fillEllipse(&body, cx: cx + 11 + sB, cy: groundY - 0.8 + tapY, rx: 2.5, ry: 1.5, base: "S", hi: "S", shade: "S")
            }

            drawOxHeadBody(&body, hx: hx, hy: hy, tilt: tilt, bellow: isBellow, chew: false, phase: phase)
        }

        let ex = Int(round(hx + 2.5)), ey = Int(round(hy - 1.5))
        if f.happy {
            drawHappyEyeRaw(&g, cx: ex, cy: ey)
        } else if blink {
            drawClosedEyeRaw(&g, cx: ex, cy: ey)
        } else {
            plotRaw(&g, [(ey - 2, ex - 1), (ey - 2, ex), (ey - 2, ex + 1)], "O")
            drawBrightEyeRaw(&g, cx: ex, cy: ey)
        }
        let nx = Int(round(hx + 7.0)), ny = Int(round(hy + 2.5 + tilt * 3.5))
        setRaw(&g, ny, nx - 1, "O"); setRaw(&g, ny, nx + 2, "O")
        plotRaw(&g, [(ny + 2, nx - 1), (ny + 3, nx), (ny + 3, nx + 1), (ny + 2, nx + 2)], "A")

        if isPawing {
            let dustStep = Int(phase * 4.5) % 3
            plotRaw(&g, [(Int(groundY) - 1, Int(round(cx + 4 - Double(dustStep)))), (Int(groundY) - 2, Int(round(cx + 2 - Double(dustStep) * 1.5))), (Int(groundY) - 1, Int(round(cx + 1 - Double(dustStep))))], "M")
            if Int(phase * 3) % 2 == 0 {
                drawCloudPuffRaw(&g, cx: nx + 5, cy: ny + 1, ch: "W")
            }
        }
        if isBellow {
            drawSoundArcsRaw(&g, x: Int(round(hx + 12)), y: Int(round(hy - 2)), phase: phase, ch: "A")
        }
    }

    private static func drawOxHeadBody(_ body: inout [[Character]], hx: Double, hy: Double, tilt: Double, bellow: Bool, chew: Bool, phase: Double) {
        fillTube(&body, points: [(hx - 2, hy - 5), (hx - 5, hy - 11), (hx - 1, hy - 15)], r: 1.7, fill: "A", hi: "W")
        fillTube(&body, points: [(hx + 3, hy - 5), (hx + 7, hy - 11), (hx + 4, hy - 15)], r: 1.8, fill: "A", hi: "W")
        fillEllipse(&body, cx: hx - 5.5, cy: hy - 2.5, rx: 3.2, ry: 1.8, base: "S", hi: "B", shade: "S")
        fillEllipse(&body, cx: hx, cy: hy, rx: 7.5, ry: 6.5, base: "B", hi: "L", shade: "S")
        let chewDy = chew ? sin(phase * 3.5) * 0.8 : 0
        fillEllipse(&body, cx: hx + 5.8, cy: hy + 2.8 + tilt * 3.5 + chewDy, rx: 4.5, ry: 3.6, base: "P", hi: "W", shade: "P")
        if bellow {
            fillCircle(&body, cx: hx + 6.5, cy: hy + 4.8 + tilt * 3.5, r: 1.7, ch: "R")
        }
    }

    // MARK: - STYLE B: 俊逸灵韵系 — 午马 (Horse), 酉鸡 (Rooster), 巳蛇 (Snake)

    private static func renderHorse(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.37) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -3.0 : (f.peekLook == .down ? 3.0 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.55) * 0.6
            drawGrassPatchRaw(&g, x: 12, y: 55, width: 38)
            composeAnimal(&g) { body in
                fillTube(&body, points: [(16, 47), (10, 50), (8, 54)], r: 2.1, fill: "S", hi: "S")
                fillEllipse(&body, cx: 29, cy: 47 + b * 0.5, rx: 14.0, ry: 7.2, base: "B", hi: "L", shade: "S")
                fillTube(&body, points: [(39, 44 + b * 0.4), (44, 39 + b * 0.4)], r: 3.8, fill: "B", hi: "L")
                drawHorseHeadBody(&body, hx: 46, hy: 39 + b * 0.4, tilt: 0.45, neigh: false)
            }
            drawClosedEyeRaw(&g, cx: 47, cy: 38 + Int(round(b * 0.4)))
            return
        }

        let isRear = (posture == .signatureA || f.cleaning)
        let isGraze = (posture == .signatureB)
        let isPrance = (posture == .signatureC)
        let stride = f.walking ? phase * 3.4 : (isPrance ? phase * 2.6 : phase * 1.0)
        let bob = f.walking ? abs(sin(stride)) * 2.0 : (isPrance ? abs(sin(stride)) * 1.6 : sin(phase * 0.9) * 0.5)
        let cx = 27.0 + peekDx
        let cy = (isRear ? 37.0 : 37.5) - bob

        var eyeX = Int(round(cx + 18))
        var eyeY = Int(round(cy - 16))

        composeAnimal(&g) { body in
            // Flowing billowing horse tail
            let tailWave = sin(phase * (f.walking ? 3.5 : 1.6)) * 2.6
            fillTube(&body, points: [
                (cx - 12, cy - 1),
                (cx - 17, cy + 2 + tailWave * 0.4),
                (cx - 20, cy + 9 + tailWave),
                (cx - 19 + tailWave * 0.5, cy + 15)
            ], r: 2.3, fill: "S", hi: "S")

            if isRear {
                let pawWave = sin(phase * 3.6) * 2.5
                fillLimb(&body, x0: cx - 7, y0: cy + 5, x1: cx - 10, y1: cy + 12, x2: cx - 7, y2: groundY, rUpper: 2.5, rLower: 1.6, fill: "S", hi: "S")
                fillLimb(&body, x0: cx - 4, y0: cy + 6, x1: cx - 6, y1: cy + 13, x2: cx - 3, y2: groundY, rUpper: 2.6, rLower: 1.7, fill: "B", hi: "L")
                fillTube(&body, points: [(cx - 6, cy + 5), (cx + 2, cy - 2), (cx + 9, cy - 10)], r: 6.4, fill: "B", hi: "L")
                fillLimb(&body, x0: cx + 7, y0: cy - 7, x1: cx + 15, y1: cy - 5 + pawWave, x2: cx + 14, y2: cy + 2 + pawWave, rUpper: 2.3, rLower: 1.5, fill: "S", hi: "S")
                fillLimb(&body, x0: cx + 9, y0: cy - 5, x1: cx + 17, y1: cy - 2 - pawWave, x2: cx + 18, y2: cy + 5 - pawWave, rUpper: 2.4, rLower: 1.6, fill: "B", hi: "L")
                fillTube(&body, points: [(cx + 8, cy - 11), (cx + 11, cy - 20)], r: 3.6, fill: "B", hi: "L")
                drawHorseManeBody(&body, pts: [(cx + 5, cy - 19), (cx + 3.5, cy - 14), (cx + 2.5, cy - 9)], phase: phase)
                let hx = cx + 12.5, hy = cy - 22.0
                drawHorseHeadBody(&body, hx: hx, hy: hy, tilt: -0.25, neigh: true)
                eyeX = Int(round(hx + 1.5)); eyeY = Int(round(hy - 1.0))
            } else {
                let sA = (f.walking || isPrance) ? sin(stride) * 4.8 : 0
                let sB = (f.walking || isPrance) ? sin(stride + .pi) * 4.8 : 0
                let liftA = (f.walking || isPrance) ? max(0, sin(stride)) * (isPrance ? 5.5 : 3.5) : 0
                let liftB = (f.walking || isPrance) ? max(0, sin(stride + .pi)) * (isPrance ? 5.5 : 3.5) : 0

                // Far athletic legs
                if isGraze {
                    fillLimb(&body, x0: cx - 9, y0: cy + 4, x1: cx - 12, y1: cy + 11, x2: cx - 13, y2: groundY, rUpper: 2.4, rLower: 1.5, fill: "S", hi: "S")
                    fillLimb(&body, x0: cx + 8, y0: cy + 4, x1: cx + 11, y1: cy + 11, x2: cx + 13, y2: groundY, rUpper: 2.4, rLower: 1.5, fill: "S", hi: "S")
                } else {
                    fillLimb(&body, x0: cx - 9, y0: cy + 4, x1: cx - 11 + sB * 0.5, y1: cy + 11, x2: cx - 10 + sB, y2: groundY - liftB, rUpper: 2.4, rLower: 1.5, fill: "S", hi: "S")
                    fillLimb(&body, x0: cx + 8, y0: cy + 4, x1: cx + 9.5 + sA * 0.5, y1: cy + 11 - liftA * 0.5, x2: cx + 10 + sA, y2: groundY - liftA, rUpper: 2.4, rLower: 1.5, fill: "S", hi: "S")
                }

                // Sleek athletic thoroughbred barrel
                fillEllipse(&body, cx: cx, cy: cy, rx: 13.0, ry: 6.8, base: "B", hi: "L", shade: "S")

                // Near athletic legs + dark hooves
                if isGraze {
                    fillLimb(&body, x0: cx - 7, y0: cy + 4.5, x1: cx - 10, y1: cy + 11.5, x2: cx - 11, y2: groundY, rUpper: 2.5, rLower: 1.6, fill: "B", hi: "L")
                    fillEllipse(&body, cx: cx - 11, cy: groundY - 0.8, rx: 2.0, ry: 1.3, base: "S", hi: "S", shade: "S")
                    fillLimb(&body, x0: cx + 10, y0: cy + 4.5, x1: cx + 13, y1: cy + 11, x2: cx + 15, y2: groundY, rUpper: 2.5, rLower: 1.6, fill: "B", hi: "L")
                    fillEllipse(&body, cx: cx + 15, cy: groundY - 0.8, rx: 2.0, ry: 1.3, base: "S", hi: "S", shade: "S")
                } else if isPrance {
                    let step = max(0, sin(stride))
                    let kneeX = cx + 14.5 + step * 2.0
                    let kneeY = cy + 3.0 - step * 3.0
                    let hoofX = cx + 12.5 + step * 1.5
                    let hoofY = cy + 9.5 - step * 2.0
                    fillLimb(&body, x0: cx - 7, y0: cy + 4.5, x1: cx - 9, y1: cy + 11.5, x2: cx - 8, y2: groundY, rUpper: 2.5, rLower: 1.6, fill: "B", hi: "L")
                    fillEllipse(&body, cx: cx - 8, cy: groundY - 0.8, rx: 2.0, ry: 1.3, base: "S", hi: "S", shade: "S")
                    fillLimb(&body, x0: cx + 10, y0: cy + 4.0, x1: kneeX, y1: kneeY, x2: hoofX, y2: hoofY, rUpper: 2.5, rLower: 1.6, fill: "B", hi: "L")
                    fillEllipse(&body, cx: hoofX, cy: hoofY, rx: 1.9, ry: 1.3, base: "S", hi: "S", shade: "S")
                } else {
                    let tapY = (f.typing && f.typingRight) ? -3.5 : 0.0
                    fillLimb(&body, x0: cx - 7, y0: cy + 4.5, x1: cx - 9 + sA * 0.5, y1: cy + 11.5, x2: cx - 8 + sA, y2: groundY - liftA, rUpper: 2.5, rLower: 1.6, fill: "B", hi: "L")
                    fillEllipse(&body, cx: cx - 8 + sA, cy: groundY - 0.8 - liftA, rx: 2.0, ry: 1.3, base: "S", hi: "S", shade: "S")
                    fillLimb(&body, x0: cx + 10, y0: cy + 4.5, x1: cx + 12 + sB * 0.5, y1: cy + 11 - liftB * 0.5 + tapY * 0.4, x2: cx + 11.5 + sB, y2: groundY - liftB + tapY, rUpper: 2.5, rLower: 1.6, fill: "B", hi: "L")
                    fillEllipse(&body, cx: cx + 11.5 + sB, cy: groundY - 0.8 - liftB + tapY, rx: 2.0, ry: 1.3, base: "S", hi: "S", shade: "S")
                }
                drawCrease(&body, x0: cx - 9, y0: cy + 3, x1: cx - 6, y1: cy + 7, ch: "S")

                if isGraze {
                    let munch = sin(phase * 3.5) * 1.1
                    fillTube(&body, points: [(cx + 10, cy - 1), (cx + 16, cy + 6), (cx + 19, cy + 12 + munch)], r: 3.6, fill: "B", hi: "L")
                    drawHorseManeBody(&body, pts: [(cx + 11.5, cy - 3), (cx + 15.8, cy + 2.5), (cx + 19.5, cy + 8)], phase: phase, dx: 3.4, dy: -2.6)
                    let hx = cx + 20, hy = cy + 14 + munch
                    drawHorseHeadBody(&body, hx: hx, hy: hy, tilt: 0.78, neigh: false)
                    eyeX = Int(round(hx + 1.2)); eyeY = Int(round(hy - 0.8))
                } else {
                    let nod = isPrance ? sin(stride) * 1.8 : 0
                    fillTube(&body, points: [(cx + 9.5, cy - 1), (cx + 13.0, cy - 8.0)], r: 4.3, fill: "B", hi: "L")
                    fillTube(&body, points: [(cx + 13.0, cy - 8.0), (cx + 14.5, cy - 14.5 + nod + peekDy * 0.5)], r: 3.0, fill: "B", hi: "L")
                    drawHorseManeBody(&body, pts: [(cx + 11.5, cy - 14.5 + nod), (cx + 10.0, cy - 11.0 + nod * 0.6), (cx + 8.5, cy - 7.5), (cx + 7.0, cy - 3.8)], phase: phase)
                    let hx = cx + 16.0, hy = cy - 16.0 + nod + peekDy * 0.7
                    drawHorseHeadBody(&body, hx: hx, hy: hy, tilt: isPrance ? 0.42 : 0.28, neigh: false)
                    eyeX = Int(round(hx + 1.5)); eyeY = Int(round(hy - 1.0))
                }
            }
        }

        if isGraze {
            drawGrassPatchRaw(&g, x: Int(round(cx + 16)), y: Int(groundY), width: 14)
        }
        if isRear {
            drawSoundArcsRaw(&g, x: Int(round(cx + 22)), y: Int(round(cy - 22)), phase: phase, ch: "A")
        }
        if f.happy || isGraze {
            drawHappyEyeRaw(&g, cx: eyeX, cy: eyeY)
        } else if blink {
            drawClosedEyeRaw(&g, cx: eyeX, cy: eyOr(eyeY))
        } else {
            drawBrightEyeRaw(&g, cx: eyeX, cy: eyeY)
        }
        if isPrance || f.walking {
            let sw = Int(phase * 5) % 5
            setRaw(&g, Int(round(cy - 13)), Int(round(cx - 14 - Double(sw))), "M")
            setRaw(&g, Int(round(cy - 8)), Int(round(cx - 18 - Double(sw))), "C")
        }
    }

    private static func eyOr(_ y: Int) -> Int { y }

    private static func drawHorseManeBody(_ body: inout [[Character]], pts: [(Double, Double)], phase: Double, dx: Double = -4.2, dy: Double = 1.6) {
        for (idx, p) in pts.enumerated() {
            let w = sin(phase * 2.4 + Double(idx)) * 1.4
            fillTube(&body, points: [p, (p.0 + dx + w, p.1 + dy)], r: 1.25, fill: "S", hi: "S")
        }
    }

    private static func drawHorseHeadBody(_ body: inout [[Character]], hx: Double, hy: Double, tilt: Double, neigh: Bool) {
        // Pointed equine ears
        fillTube(&body, points: [(hx - 2, hy - 3.5), (hx - 3, hy - 8.5)], r: 1.2, fill: "S", hi: "B")
        fillTube(&body, points: [(hx + 1, hy - 3.5), (hx + 1.5, hy - 8.8)], r: 1.25, fill: "B", hi: "L")
        // Forelock
        fillCircle(&body, cx: hx + 2.5, cy: hy - 4.0, r: 1.4, ch: "S")
        // Sculpted angular horse cranium tapering to muzzle
        fillCircle(&body, cx: hx, cy: hy, r: 4.3, ch: "B")
        let mx = hx + cos(tilt) * 7.2
        let my = hy + sin(tilt) * 7.2 + 1.5
        fillTube(&body, points: [(hx + 1, hy + 0.5), (mx, my)], r: 2.8, fill: "B", hi: "L")
        // Crisp white blaze stripe on snout bridge
        fillTube(&body, points: [(hx + 2.5, hy - 1.5), (mx + 1.2, my - 1.0)], r: 0.9, fill: "W", hi: "W")
        if neigh {
            fillCircle(&body, cx: mx + 0.5, cy: my + 2.0, r: 1.2, ch: "R")
        }
    }

    private static func renderRooster(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.42) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.5 : (f.peekLook == .down ? 2.5 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.6
            composeAnimal(&g) { body in
                drawRoosterTailBody(&body, x: 18, y: 45 + b * 0.4, phase: phase * 0.3)
                fillEllipse(&body, cx: 30, cy: 48 + b * 0.5, rx: 12.5, ry: 7.5, base: "B", hi: "W", shade: "M")
                fillEllipse(&body, cx: 29, cy: 49 + b * 0.5, rx: 7.5, ry: 4.0, base: "S", hi: "A", shade: "S")
                drawRoosterHeadBody(&body, hx: 41, hy: 43 + b * 0.4, crow: false)
            }
            drawClosedEyeRaw(&g, cx: 42, cy: 42 + Int(round(b * 0.4)))
            return
        }

        let isCrow = (posture == .signatureA || f.cleaning)
        let isPeck = (posture == .signatureB)
        let isFlap = (posture == .signatureC || f.happy)
        let stride = f.walking ? phase * 3.0 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.8 : (isFlap ? abs(sin(phase * 4.5)) * 2.5 : 0)
        let cx = 30.0 + peekDx
        let cy = 41.0 - bob
        var eyeX = Int(round(cx + 10)), eyeY = Int(round(cy - 14))

        composeAnimal(&g) { body in
            let sA = f.walking ? sin(stride) * 4.2 : 0
            let sB = f.walking ? sin(stride + .pi) * 4.2 : 0
            drawBirdLegBody(&body, x0: cx - 2, y0: cy + 6, x1: cx - 2 + sB, y1: groundY)
            drawBirdLegBody(&body, x0: cx + 3, y0: cy + 6, x1: cx + 3 + sA, y1: groundY)

            // Lush 3-plume arching emerald/crimson/teal tail
            drawRoosterTailBody(&body, x: cx - 10, y: cy - 2, phase: phase)

            // Proud puffed breast + feathered body
            fillEllipse(&body, cx: cx, cy: cy, rx: 11.5, ry: 8.2, base: "B", hi: "W", shade: "M")
            fillEllipse(&body, cx: cx + 5, cy: cy + 1, rx: 6.5, ry: 6.5, base: "W", hi: "W", shade: "B")
            let flapLift = (isFlap || isCrow) ? abs(sin(phase * 5.2)) * 6.5 : 0
            fillEllipse(&body, cx: cx - 1.5, cy: cy + 0.5 - flapLift, rx: 7.5, ry: 4.2, base: "S", hi: "A", shade: "S")

            if isPeck {
                let peckPulse = max(0, sin(phase * 5.5))
                let hx = cx + 12.5 + peckPulse * 2.5
                let hy = cy - 4.0 + peckPulse * 14.0
                fillTube(&body, points: [(cx + 7, cy - 2), (hx - 2, hy + 1.5)], r: 3.5, fill: "S", hi: "A")
                drawRoosterHeadBody(&body, hx: hx, hy: hy, crow: false)
                eyeX = Int(round(hx + 1.5)); eyeY = Int(round(hy - 1.0))
            } else {
                let lift = isCrow ? 5.0 : 0.0
                let strut = f.walking ? sin(stride) * 1.6 : 0
                let hx = cx + 8.5 + strut
                let hy = cy - 12.5 - lift + peekDy * 0.7
                fillTube(&body, points: [(cx + 7, cy - 3), (hx - 0.5, hy + 3)], r: 3.8, fill: "S", hi: "A")
                drawRoosterHeadBody(&body, hx: hx, hy: hy, crow: isCrow)
                eyeX = Int(round(hx + 1.5)); eyeY = Int(round(hy - 1.0))
            }
        }

        if isPeck {
            plotRaw(&g, [(Int(groundY), Int(round(cx + 17))), (Int(groundY), Int(round(cx + 20))), (Int(groundY) - 1, Int(round(cx + 18)))], "A")
        } else if isCrow {
            drawSoundArcsRaw(&g, x: eyeX + 9, y: eyeY - 2, phase: phase, ch: "A")
            let sunR = eyeY - 9, sunC = eyeX + 12
            plotRaw(&g, [(sunR, sunC), (sunR - 2, sunC), (sunR, sunC + 2), (sunR - 1, sunC + 1)], "A")
        }

        if f.happy {
            drawHappyEyeRaw(&g, cx: eyeX, cy: eyeY)
        } else if blink {
            drawClosedEyeRaw(&g, cx: eyeX, cy: eyeY)
        } else {
            drawBrightEyeRaw(&g, cx: eyeX, cy: eyeY)
        }
    }

    private static func drawRoosterTailBody(_ body: inout [[Character]], x: Double, y: Double, phase: Double) {
        let sway = sin(phase * 1.8) * 2.0
        fillTube(&body, points: [(x, y), (x - 7, y - 9), (x - 14, y - 5 + sway)], r: 2.0, fill: "R", hi: "A")
        fillTube(&body, points: [(x, y + 1.5), (x - 9, y - 5), (x - 15, y + 1 + sway)], r: 1.9, fill: "T", hi: "G")
        fillTube(&body, points: [(x + 1, y + 3), (x - 7, y - 1), (x - 12, y + 5 + sway)], r: 1.7, fill: "G", hi: "A")
    }

    private static func drawRoosterHeadBody(_ body: inout [[Character]], hx: Double, hy: Double, crow: Bool) {
        // Bold 3-lobed crimson crown comb
        fillCircle(&body, cx: hx - 2.2, cy: hy - 6.2, r: 1.8, ch: "R")
        fillCircle(&body, cx: hx + 0.2, cy: hy - 7.2, r: 2.0, ch: "R")
        fillCircle(&body, cx: hx + 2.5, cy: hy - 5.8, r: 1.7, ch: "R")
        fillCircle(&body, cx: hx, cy: hy, r: 5.2, ch: "B")
        // Red wattle
        fillCircle(&body, cx: hx + 2.8, cy: hy + 4.8, r: 1.8, ch: "R")
        // Sharp golden beak
        let cx = Int(round(hx)), cy = Int(round(hy))
        if crow {
            plotRaw(&body, [(cy - 2, cx + 5), (cy - 2, cx + 6), (cy - 3, cx + 8), (cy + 1, cx + 5), (cy + 1, cx + 6), (cy + 2, cx + 8)], "A")
            setRaw(&body, cy, cx + 5, "R")
        } else {
            plotRaw(&body, [(cy - 1, cx + 5), (cy, cx + 5), (cy, cx + 6), (cy, cx + 7), (cy, cx + 8), (cy + 1, cx + 5), (cy + 1, cx + 6)], "A")
        }
    }

    private static func drawBirdLegBody(_ body: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double) {
        fillTube(&body, points: [(x0, y0), ((x0 + x1) * 0.5 - 1.5, (y0 + y1) * 0.5), (x1, y1)], r: 1.0, fill: "A", hi: "A")
        let fx = Int(round(x1)), fy = Int(round(y1))
        plotRaw(&body, [(fy, fx - 2), (fy, fx - 1), (fy, fx), (fy, fx + 1), (fy, fx + 2), (fy, fx + 3)], "A")
    }

    private static func renderSnake(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.38) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -3.2 : (f.peekLook == .down ? 3.2 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.5
            var pts: [(Double, Double, Double)] = []
            for i in 0..<38 {
                let t = Double(i) / 37.0
                let ang = t * .pi * 3.4 + 0.4
                let rx = 18.0 - t * 11.0
                let ry = 7.2 - t * 4.0
                let x = 32.0 + cos(ang) * rx
                let y = 49.0 + sin(ang) * ry - t * 4.5 + b
                let r = 1.4 + sin(min(1.0, t * 1.3) * .pi * 0.7) * 2.5
                pts.append((x, y, r))
            }
            drawSerpentSpineRaw(&g, nodes: pts)
            let head = pts.last!
            drawSnakeHeadRaw(&g, hx: head.0 + 2.0, hy: head.1, phase: phase, blink: true, happy: false, tongueOut: false, flaredHood: false)
            return
        }

        let isCoiledHood = (posture == .signatureA || f.cleaning)
        let isTasteAir = (posture == .signatureB)
        let isSway = (posture == .signatureC)
        let isIdleCoiled = (posture == .idle && !f.walking && f.peekingEdge == nil)

        var nodes: [(Double, Double, Double)] = []
        let count = 38
        if isCoiledHood || isIdleCoiled {
            // Regal coiled emerald serpent with proud S-arched neck (no longer looks like a worm!)
            let sway = sin(phase * 1.4) * (isCoiledHood ? 2.0 : 1.1)
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let x: Double
                let y: Double
                if t < 0.58 {
                    let u = t / 0.58
                    let ang = u * .pi * 2.15 + 0.3
                    x = 30.0 + cos(ang) * (15.5 - u * 5.5)
                    y = 51.5 + sin(ang) * (4.4 - u * 1.2) - u * 5.0
                } else {
                    let u = (t - 0.58) / 0.42
                    x = 35.5 + sin(u * .pi * 0.95) * 4.5 + sway * u
                    y = 45.5 - u * (isCoiledHood ? 24.5 : 21.5)
                }
                let r = 1.3 + sin(min(1.0, t * 1.25) * .pi * 0.75) * 2.5
                nodes.append((x, y, r))
            }
        } else {
            // Graceful dynamic slither wave when walking / swaying / peeking
            let waveSpeed = f.walking ? phase * 3.4 : (isSway ? phase * 2.2 : phase * 1.3)
            let amp = f.walking ? 4.2 : (isSway ? 4.8 : 2.8)
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let x = 9.0 + peekDx + t * 37.0
                let baseWave = sin(t * .pi * 2.6 - waveSpeed) * amp * (1.0 - t * 0.3)
                let neckLift = (t > 0.70) ? pow((t - 0.70) / 0.30, 1.3) * (isTasteAir ? 19.0 : 15.0) : 0.0
                let y = 50.5 + baseWave - neckLift + (t > 0.70 ? peekDy : 0)
                let r = 1.25 + sin(min(1.0, t * 1.25) * .pi * 0.75) * 2.55
                nodes.append((x, y, r))
            }
        }

        drawSerpentSpineRaw(&g, nodes: nodes)
        let head = nodes.last!
        let tongueOut = isTasteAir || f.typing || (sin(phase * 2.2) > 0.35)
        drawSnakeHeadRaw(
            &g,
            hx: head.0 + 2.0,
            hy: head.1,
            phase: phase,
            blink: blink,
            happy: f.happy,
            tongueOut: tongueOut,
            flaredHood: isCoiledHood
        )
        if isTasteAir && tongueOut {
            let sp = Int(phase * 4) % 2
            setRaw(&g, Int(round(head.1)) - 3, Int(round(head.0 + 12.0 + Double(sp))), "K")
            setRaw(&g, Int(round(head.1)) + 3, Int(round(head.0 + 13.0 - Double(sp))), "A")
        }
    }

    private static func drawSerpentSpineRaw(_ g: inout [[Character]], nodes: [(Double, Double, Double)]) {
        for (x, y, r) in nodes {
            let ro = Int(ceil(r + 1.0))
            let cx = Int(round(x)), cy = Int(round(y))
            for dy in -ro...ro {
                for dx in -ro...ro where hypot(Double(dx), Double(dy)) <= r + 0.95 {
                    setRaw(&g, cy + dy, cx + dx, "O")
                }
            }
        }
        for (idx, (x, y, r)) in nodes.enumerated() {
            let ri = Int(ceil(r))
            let cx = Int(round(x)), cy = Int(round(y))
            for dy in -ri...ri {
                for dx in -ri...ri where hypot(Double(dx), Double(dy)) <= r - 0.05 {
                    let ch: Character
                    if Double(dy) >= r * 0.35 {
                        ch = (idx % 3 == 0) ? "A" : "W"
                    } else if Double(dy) <= -r * 0.42 && (idx + dx) % 2 == 0 {
                        ch = "L"
                    } else if (idx + dx + dy) % 4 == 0 && (dy % 2 == 0) {
                        ch = "S"
                    } else {
                        ch = "B"
                    }
                    setRaw(&g, cy + dy, cx + dx, ch)
                }
            }
        }
    }

    private static func drawSnakeHeadRaw(
        _ g: inout [[Character]],
        hx: Double, hy: Double, phase: Double,
        blink: Bool, happy: Bool, tongueOut: Bool, flaredHood: Bool
    ) {
        composeAnimal(&g) { body in
            if flaredHood {
                fillEllipse(&body, cx: hx - 3.5, cy: hy + 4.5, rx: 5.8, ry: 5.2, base: "S", hi: "B", shade: "S")
                fillEllipse(&body, cx: hx - 2.0, cy: hy + 4.5, rx: 2.8, ry: 3.6, base: "W", hi: "A", shade: "W")
            }
            // Angular triangular spirit-viper head
            fillEllipse(&body, cx: hx + 1.0, cy: hy, rx: 6.4, ry: 4.0, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: hx + 2.2, cy: hy + 2.0, rx: 4.4, ry: 1.6, base: "W", hi: "W", shade: "W")
            // Golden brow crest
            plotRaw(&body, [(Int(round(hy - 2.8)), Int(round(hx + 1))), (Int(round(hy - 2.8)), Int(round(hx + 2.5)))], "A")
        }
        let ex = Int(round(hx + 3.0)), ey = Int(round(hy - 1.2))
        if happy {
            drawHappyEyeRaw(&g, cx: ex, cy: ey)
        } else if blink {
            drawClosedEyeRaw(&g, cx: ex, cy: ey)
        } else {
            plotRaw(&g, [(ey, ex - 1), (ey, ex), (ey, ex + 1)], "A")
            setRaw(&g, ey, ex + 1, "E")
        }
        if tongueOut {
            let flick = Int(round(sin(phase * 8.0) * 1.0))
            let tx = Int(round(hx + 8.0)), ty = Int(round(hy + 0.5))
            plotRaw(&g, [(ty, tx), (ty, tx + 1), (ty, tx + 2), (ty - 1 + flick, tx + 3), (ty + 1 + flick, tx + 3)], "R")
        }
    }

    // MARK: - STYLE C: 软糯 Q 萌系 — 卯兔, 戌狗, 亥猪, 子鼠, 未羊 (大头圆身短腿)

    private static func renderRabbit(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.44) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.8 : (f.peekLook == .down ? 2.8 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 4.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.65) * 0.6
            drawCarrotRaw(&g, x: 48, y: 50)
            composeAnimal(&g) { body in
                fillCircle(&body, cx: 16, cy: 48 + b * 0.4, r: 4.0, ch: "W")
                fillEllipse(&body, cx: 29, cy: 48 + b * 0.5, rx: 12.5, ry: 7.2, base: "B", hi: "W", shade: "M")
                fillTube(&body, points: [(35, 42 + b * 0.4), (27, 41 + b * 0.4), (19, 42 + b * 0.4)], r: 2.3, fill: "B", hi: "W")
                fillTube(&body, points: [(32, 42 + b * 0.4), (23, 42 + b * 0.4)], r: 0.9, fill: "P", hi: "P")
                fillEllipse(&body, cx: 40, cy: 46 + b * 0.4, rx: 6.5, ry: 5.5, base: "B", hi: "W", shade: "M")
            }
            setRaw(&g, Int(round(46 + b * 0.4)), 46, "P")
            drawClosedEyeRaw(&g, cx: 40, cy: 45 + Int(round(b * 0.4)))
            return
        }

        // Chibi 1.5-head cute bunny proportions!
        let hopPhase = f.walking ? phase * 3.2 : phase * 1.1
        let hopSin = sin(hopPhase)
        let airLift = f.walking ? max(0.0, hopSin) * 8.5 : 0.0
        let nibble = (posture == .signatureA) ? sin(phase * 4.0) : 0.0
        let cx = 27.0 + peekDx
        let cy = 44.0 - airLift
        let hx = cx + 7.5
        let hy = cy - 12.5 + (posture == .signatureA ? nibble * 0.7 : 0) + peekDy * 0.6
        let earSweep = f.walking ? max(0.0, hopSin) * 6.5 : sin(phase * 1.5) * 1.4

        composeAnimal(&g) { body in
            // Fluffy cotton ball tail
            fillCircle(&body, cx: cx - 10.5, cy: cy + 3.0, r: 4.2, ch: "W")
            // Plump chibi pear body
            fillEllipse(&body, cx: cx, cy: cy + 1.5, rx: 9.8, ry: 8.5, base: "B", hi: "W", shade: "M")
            fillEllipse(&body, cx: cx + 3.0, cy: cy + 2.5, rx: 5.2, ry: 6.2, base: "W", hi: "W", shade: "W")
            // Stubby cute hind foot & front paw
            let kick = f.walking ? max(0.0, hopSin) * 5.0 : 0.0
            fillCapsule(&body, x0: cx - 3, y0: cy + 8.5, x1: cx + 2 - kick, y1: min(groundY, cy + 10.5), r: 2.2, fill: "B", hi: "W")
            let tapY = (f.typing && f.typingRight) ? -2.8 : 0.0
            if posture == .signatureA {
                fillCapsule(&body, x0: cx + 5, y0: cy + 1, x1: hx + 8, y1: hy + 6 + nibble * 0.8, r: 1.8, fill: "B", hi: "W")
            } else {
                fillCapsule(&body, x0: cx + 6, y0: cy + 5, x1: cx + 9, y1: min(groundY, cy + 10.5) + tapY, r: 1.9, fill: "B", hi: "W")
                drawCrease(&body, x0: cx + 4.5, y0: cy + 3.5, x1: cx + 6.5, y1: cy + 7.5, ch: "M")
            }

            // Long expressive pink-lined ears
            if posture == .signatureC {
                drawRabbitEarBody(&body, x0: hx - 3, y0: hy - 6, x1: hx - 6, y1: hy - 18)
                drawRabbitEarBody(&body, x0: hx + 2, y0: hy - 5, x1: hx + 8, y1: hy + 3 + sin(phase * 4.0) * 1.5)
            } else if posture == .signatureB {
                drawRabbitEarBody(&body, x0: hx - 3, y0: hy - 6, x1: hx - 4, y1: hy - 20)
                drawRabbitEarBody(&body, x0: hx + 2, y0: hy - 6, x1: hx + 7, y1: hy - 15 + sin(phase * 1.8) * 1.5)
            } else {
                drawRabbitEarBody(&body, x0: hx - 3, y0: hy - 6, x1: hx - 7 - earSweep, y1: hy - 18 + earSweep * 0.5)
                drawRabbitEarBody(&body, x0: hx + 1.5, y0: hy - 6, x1: hx - 1.5 - earSweep, y1: hy - 19 + earSweep * 0.5)
            }

            // Big round fluffy bunny head
            fillEllipse(&body, cx: hx, cy: hy, rx: 9.2, ry: 7.8, base: "B", hi: "W", shade: "M")
        }

        // Cute pink nose, 2x2 cheek blush & big sparkling ruby eye
        let ex = Int(round(hx + 3.5)), ey = Int(round(hy - 1.5))
        setRaw(&g, Int(round(hy + 1.0)), Int(round(hx + 8.5)), "P")
        plotRaw(&g, [(ey + 3, ex), (ey + 3, ex + 1), (ey + 4, ex), (ey + 4, ex + 1)], "P")
        if f.happy || posture == .signatureA {
            drawHappyEyeRaw(&g, cx: ex, cy: ey)
        } else if blink || posture == .signatureC {
            drawClosedEyeRaw(&g, cx: ex, cy: ey)
        } else {
            // Big sparkling ruby eye (3x4 with white shine)
            for dy in -1...2 { for dx in 0...2 { setRaw(&g, ey + dy, ex + dx, "E") } }
            setRaw(&g, ey - 1, ex + 2, "W")
        }
        if posture == .signatureA || f.happy {
            drawCarrotRaw(&g, x: Int(round(hx + 10.5)), y: Int(round(hy + 6.0 + nibble * 0.8)))
        } else if posture == .signatureB {
            plotRaw(&g, [(12, 48), (13, 47), (14, 47), (15, 48), (13, 48)], "A")
        }
    }

    private static func drawRabbitEarBody(_ body: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double) {
        fillTube(&body, points: [(x0, y0), ((x0 + x1) * 0.5, (y0 + y1) * 0.5), (x1, y1)], r: 2.3, fill: "B", hi: "W")
        fillTube(&body, points: [(x0 + (x1 - x0) * 0.25, y0 + (y1 - y0) * 0.25), (x0 + (x1 - x0) * 0.78, y0 + (y1 - y0) * 0.78)], r: 0.9, fill: "P", hi: "P")
    }

    private static func renderDog(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.43) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.8 : (f.peekLook == .down ? 2.8 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 4.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.6
            composeAnimal(&g) { body in
                fillCircle(&body, cx: 18, cy: 46 + b * 0.4, r: 4.5, ch: "B")
                fillEllipse(&body, cx: 30, cy: 48 + b * 0.5, rx: 13.5, ry: 7.5, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 30, cy: 51 + b * 0.5, rx: 9.0, ry: 2.8, base: "W", hi: "W", shade: "W")
                drawDogHeadBody(&body, hx: 41, hy: 44 + b * 0.4, tilt: 0)
            }
            setRaw(&g, Int(round(45 + b * 0.4)), 49, "O")
            drawClosedEyeRaw(&g, cx: 43, cy: 43 + Int(round(b * 0.4)))
            return
        }

        let isSit = (posture == .signatureA)
        let isPlayBow = (posture == .signatureB)
        let isBone = (posture == .signatureC)
        let wag = sin(phase * (isPlayBow || f.happy || isSit ? 6.0 : 3.2)) * 2.5
        let stride = f.walking ? phase * 3.2 : phase * 1.2
        let bob = f.walking ? abs(sin(stride)) * 1.6 : sin(phase * 1.1) * 0.5

        let cx = 27.0 + peekDx
        let cy = (isSit ? 43.5 : (isPlayBow ? 44.0 : (isBone ? 48.0 : 42.5))) - (isSit || isBone ? 0 : bob)
        let hx = isSit ? cx + 6.0 : (isBone ? cx + 11.5 : cx + 10.5)
        let hy = (isSit ? cy - 14.5 : (isPlayBow ? cy - 4.0 : (isBone ? cy - 5.0 : cy - 13.0))) + peekDy * 0.7

        composeAnimal(&g) { body in
            fillCircle(&body, cx: cx - 11.0 + wag * 0.5, cy: cy - 3.0 + (isPlayBow ? -3.0 : (isBone ? -1.5 : 0)), r: 4.4, ch: "B")
            fillCircle(&body, cx: cx - 10.5 + wag * 0.5, cy: cy - 2.5 + (isPlayBow ? -3.0 : (isBone ? -1.5 : 0)), r: 2.1, ch: "W")

            let sA = f.walking ? sin(stride) * 4.0 : 0
            let sB = f.walking ? sin(stride + .pi) * 4.0 : 0

            if isSit {
                fillEllipse(&body, cx: cx - 2, cy: cy + 5, rx: 7.5, ry: 6.5, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 2, cy: cy + 1, rx: 8.2, ry: 9.2, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 5.5, cy: cy + 2, rx: 4.5, ry: 6.5, base: "W", hi: "W", shade: "W")
                fillLimb(&body, x0: cx + 5, y0: cy + 3, x1: cx + 6, y1: cy + 8, x2: cx + 7, y2: groundY, rUpper: 2.2, rLower: 1.8, fill: "B", hi: "L")
                fillCircle(&body, cx: cx + 7.5, cy: groundY - 0.5, r: 1.8, ch: "W")
            } else if isBone {
                fillCapsule(&body, x0: cx - 7, y0: cy + 3, x1: cx - 15, y1: groundY - 0.5, r: 2.2, fill: "S", hi: "B")
                fillEllipse(&body, cx: cx - 1, cy: cy + 0.5, rx: 11.2, ry: 6.2, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 1.5, cy: cy + 4.2, rx: 7.5, ry: 2.4, base: "W", hi: "W", shade: "W")
                fillCapsule(&body, x0: cx + 7, y0: cy + 3.5, x1: cx + 17.5, y1: groundY - 0.5, r: 2.1, fill: "B", hi: "L")
                fillCircle(&body, cx: cx + 18.0, cy: groundY - 0.6, r: 1.9, ch: "W")
            } else {
                fillLimb(&body, x0: cx - 7, y0: cy + 4, x1: cx - 8 + sB * 0.5, y1: cy + 9, x2: cx - 7 + sB, y2: groundY, rUpper: 2.2, rLower: 1.7, fill: "S", hi: "B")
                if isPlayBow {
                    fillLimb(&body, x0: cx + 6, y0: cy + 5, x1: cx + 12, y1: groundY - 2, x2: cx + 17, y2: groundY, rUpper: 2.1, rLower: 1.7, fill: "S", hi: "B")
                } else {
                    fillLimb(&body, x0: cx + 6, y0: cy + 4, x1: cx + 7 + sA * 0.5, y1: cy + 9, x2: cx + 7 + sA, y2: groundY, rUpper: 2.2, rLower: 1.7, fill: "S", hi: "B")
                }

                if isPlayBow {
                    fillTube(&body, points: [(cx - 8, cy - 4), (cx, cy + 1), (cx + 8, cy + 5)], r: 6.4, fill: "B", hi: "L")
                } else {
                    fillEllipse(&body, cx: cx, cy: cy, rx: 10.5, ry: 7.0, base: "B", hi: "L", shade: "S")
                    fillEllipse(&body, cx: cx + 2.5, cy: cy + 4.0, rx: 7.2, ry: 2.6, base: "W", hi: "W", shade: "W")
                }

                fillLimb(&body, x0: cx - 5, y0: cy + 4.5, x1: cx - 6 + sA * 0.5, y1: cy + 9.5, x2: cx - 5 + sA, y2: groundY, rUpper: 2.3, rLower: 1.8, fill: "B", hi: "L")
                fillCircle(&body, cx: cx - 4.5 + sA, cy: groundY - 0.5, r: 1.8, ch: "W")
                if isPlayBow {
                    fillLimb(&body, x0: cx + 8, y0: cy + 6, x1: cx + 14, y1: groundY - 1.5, x2: cx + 19, y2: groundY, rUpper: 2.2, rLower: 1.8, fill: "B", hi: "L")
                    fillCircle(&body, cx: cx + 19, cy: groundY - 0.5, r: 1.8, ch: "W")
                } else {
                    let tapY = (f.typing && f.typingRight) ? -3.0 : 0.0
                    fillLimb(&body, x0: cx + 7.5, y0: cy + 4.5, x1: cx + 8.5 + sB * 0.5, y1: cy + 9.5 + tapY * 0.4, x2: cx + 8.5 + sB, y2: groundY + tapY, rUpper: 2.3, rLower: 1.8, fill: "B", hi: "L")
                    fillCircle(&body, cx: cx + 9.0 + sB, cy: groundY - 0.5 + tapY, r: 1.8, ch: "W")
                }
            }

            let collarY = isSit ? cy - 5.5 : (isPlayBow ? cy + 1.5 : (isBone ? cy + 1.0 : cy - 3.5))
            fillTube(&body, points: [(hx - 5.5, collarY), (hx + 1.2, collarY + 2.4)], r: 1.25, fill: "R", hi: "R")
            fillCircle(&body, cx: hx + 2.2, cy: collarY + 3.4, r: 1.5, ch: "A")

            drawDogHeadBody(&body, hx: hx, hy: hy, tilt: isBone ? 0.15 : 0)
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy - 4, ix + 3, "W"); setRaw(&g, iy - 4, ix + 4, "W")
        plotRaw(&g, [(iy + 1, ix + 9), (iy + 2, ix + 9), (iy + 1, ix + 8)], "O")

        if isBone {
            let gnaw = Int(round(sin(phase * 4.2) * 0.6))
            let bx = ix + 10, by = Int(groundY) - 2 + gnaw
            plotRaw(&g, [
                (by - 2, bx - 1), (by - 2, bx + 6),
                (by - 1, bx - 2), (by - 1, bx), (by - 1, bx + 1), (by - 1, bx + 2), (by - 1, bx + 3), (by - 1, bx + 4), (by - 1, bx + 5), (by - 1, bx + 7),
                (by, bx - 2), (by, bx + 7),
                (by + 1, bx - 2), (by + 1, bx), (by + 1, bx + 1), (by + 1, bx + 2), (by + 1, bx + 3), (by + 1, bx + 4), (by + 1, bx + 5), (by + 1, bx + 7),
                (by + 2, bx - 1), (by + 2, bx + 6)
            ], "O")
            plotRaw(&g, [(by, bx), (by, bx + 1), (by, bx + 2), (by, bx + 3), (by, bx + 4), (by, bx + 5), (by - 1, bx - 1), (by + 1, bx - 1), (by - 1, bx + 6), (by + 1, bx + 6)], "W")
            setRaw(&g, by, bx - 1, "A"); setRaw(&g, by, bx + 6, "A")
        } else if f.walking || f.happy || isSit || isPlayBow || f.typing {
            let pant = Int(round(sin(phase * 6.0) * 0.8))
            plotRaw(&g, [(iy + 4, ix + 6), (iy + 5 + pant, ix + 6), (iy + 5 + pant, ix + 7)], "P")
        }

        if f.happy || isPlayBow || isSit || isBone {
            drawHappyEyeRaw(&g, cx: ix + 3, cy: iy - 1)
        } else if blink {
            drawClosedEyeRaw(&g, cx: ix + 3, cy: iy - 1)
        } else {
            drawBrightEyeRaw(&g, cx: ix + 3, cy: iy - 1)
        }
    }

    private static func drawDogHeadBody(_ body: inout [[Character]], hx: Double, hy: Double, tilt: Double) {
        // Perky triangular Shiba ears
        fillTube(&body, points: [(hx - 4, hy - 5), (hx - 5, hy - 12)], r: 2.0, fill: "S", hi: "B")
        fillTube(&body, points: [(hx + 2, hy - 5), (hx + 3, hy - 12.5)], r: 2.1, fill: "B", hi: "L")
        setRaw(&body, Int(round(hy - 8.5)), Int(round(hx + 2.5)), "P")
        setRaw(&body, Int(round(hy - 9.5)), Int(round(hx + 2.5)), "P")
        // Big round Shiba head + signature cream-white cheek & muzzle mask
        fillEllipse(&body, cx: hx, cy: hy, rx: 9.2, ry: 7.8, base: "B", hi: "L", shade: "S")
        fillEllipse(&body, cx: hx + 3.2, cy: hy + 2.5, rx: 7.0, ry: 4.5, base: "W", hi: "W", shade: "W")
    }

    private static func renderPig(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.40) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.5 : (f.peekLook == .down ? 2.5 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 4.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.65) * 0.7
            composeAnimal(&g) { body in
                drawCurlyPigTailBody(&body, x: 15, y: 45 + b * 0.4, phase: phase * 0.4)
                fillEllipse(&body, cx: 31, cy: 45.5 + b * 0.5, rx: 16.0, ry: 10.2, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 46.5, cy: 46.5 + b * 0.4, rx: 3.8, ry: 4.4, base: "P", hi: "W", shade: "S")
            }
            setRaw(&g, Int(round(46.5 + b * 0.4)), 46, "O"); setRaw(&g, Int(round(46.5 + b * 0.4)), 48, "O")
            drawClosedEyeRaw(&g, cx: 40, cy: 43 + Int(round(b * 0.4)))
            let br = 2.2 + abs(sin(phase * 0.8)) * 1.8
            drawShadedCircleRaw(&g, cx: 52, cy: 43, r: br, base: "K", hi: "C", shade: "K")
            return
        }

        if posture == .signatureC {
            let wiggle = sin(phase * 5.0) * 1.6
            let cy = 43.0 - abs(sin(phase * 3.0)) * 2.5
            composeAnimal(&g) { body in
                drawCurlyPigTailBody(&body, x: 16.5, y: cy + 1.5, phase: phase)
                fillCapsule(&body, x0: 21, y0: cy - 6.5, x1: 17 + wiggle, y1: cy - 12.2, r: 1.8, fill: "B", hi: "L")
                fillCapsule(&body, x0: 25, y0: cy - 7.5, x1: 22 - wiggle, y1: cy - 12.8, r: 1.8, fill: "B", hi: "L")
                fillCapsule(&body, x0: 38, y0: cy - 7.5, x1: 40 + wiggle, y1: cy - 12.8, r: 1.8, fill: "B", hi: "L")
                fillCapsule(&body, x0: 42, y0: cy - 6.5, x1: 46 - wiggle, y1: cy - 12.0, r: 1.8, fill: "B", hi: "L")
                fillCircle(&body, cx: 17 + wiggle, cy: cy - 12.5, r: 1.4, ch: "S")
                fillCircle(&body, cx: 22 - wiggle, cy: cy - 13.0, r: 1.4, ch: "S")
                fillCircle(&body, cx: 40 + wiggle, cy: cy - 13.0, r: 1.4, ch: "S")
                fillCircle(&body, cx: 46 - wiggle, cy: cy - 12.2, r: 1.4, ch: "S")
                fillEllipse(&body, cx: 32 + wiggle * 0.4, cy: cy, rx: 15.5, ry: 10.8, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 32 + wiggle * 0.4, cy: cy - 2, rx: 9.5, ry: 6.0, base: "W", hi: "W", shade: "B")
                fillEllipse(&body, cx: 40, cy: cy + 8.5, rx: 3.5, ry: 2.6, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 47.5, cy: cy + 1.5, rx: 3.8, ry: 4.4, base: "P", hi: "W", shade: "S")
            }
            setRaw(&g, Int(round(cy + 1.5)), 47, "O"); setRaw(&g, Int(round(cy + 1.5)), 49, "O")
            plotRaw(&g, [(Int(round(cy + 4.5)), 41), (Int(round(cy + 4.5)), 42)], "P")
            drawHappyEyeRaw(&g, cx: 40, cy: Int(round(cy + 0.5)))
            plotRaw(&g, [(20, 18), (18, 32), (20, 46)], "A")
            return
        }

        let isSniff = (posture == .signatureA)
        let isApple = (posture == .signatureB)
        let stride = f.walking ? phase * 2.8 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.6 : sin(phase * 1.0) * 0.5
        let cx = 29.5 + peekDx
        let cy = 40.5 - bob + (isSniff ? 2.0 : 0)
        let snuffle = isSniff ? sin(phase * 6.0) * 1.4 : (f.typing ? sin(phase * 5.0) * 0.7 : 0)
        let snoutX = cx + 16.5
        let snoutY = cy + (isSniff ? 5.5 : 0.5) + snuffle + peekDy * 0.7

        composeAnimal(&g) { body in
            drawCurlyPigTailBody(&body, x: cx - 16.0, y: cy - 1.0, phase: phase)
            let sA = f.walking ? sin(stride) * 3.2 : 0
            let sB = f.walking ? sin(stride + .pi) * 3.2 : 0
            // Shorter stubby trotters
            fillCapsule(&body, x0: cx - 8, y0: cy + 8.5, x1: cx - 8 + sB, y1: groundY, r: 2.2, fill: "S", hi: "B")
            fillCapsule(&body, x0: cx + 8, y0: cy + 8.5, x1: cx + 8 + sA, y1: groundY, r: 2.2, fill: "S", hi: "B")
            // Ultra-round squishy lucky piglet silhouette!
            fillEllipse(&body, cx: cx, cy: cy, rx: 16.5, ry: 12.0, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: cx + 1.0, cy: cy + 5.8, rx: 10.5, ry: 4.5, base: "W", hi: "W", shade: "B")
            let tapY = (f.typing && f.typingRight) ? -2.2 : 0.0
            fillCapsule(&body, x0: cx - 6, y0: cy + 8.5, x1: cx - 6 + sA, y1: groundY, r: 2.3, fill: "B", hi: "L")
            fillCapsule(&body, x0: cx + 9.5, y0: cy + 8.5, x1: cx + 9.5 + sB, y1: groundY + tapY, r: 2.3, fill: "B", hi: "L")
            // Closer soft floppy folded ears
            let earBob = sin(phase * 2.6) * 0.9
            fillEllipse(&body, cx: cx + 5.0, cy: cy - 11.2 + earBob, rx: 3.8, ry: 3.2, base: "S", hi: "B", shade: "S")
            fillEllipse(&body, cx: cx + 10.0, cy: cy - 10.5 - earBob, rx: 3.8, ry: 3.0, base: "B", hi: "L", shade: "S")
            // Slightly larger oval upturned pig snout
            fillEllipse(&body, cx: snoutX, cy: snoutY, rx: 4.0, ry: 4.8, base: "P", hi: "W", shade: "S")
        }

        // Nostrils, rosy blush & sparkling eyes
        setRaw(&g, Int(round(snoutY)), Int(round(snoutX)), "O")
        setRaw(&g, Int(round(snoutY)), Int(round(snoutX + 2)), "O")
        plotRaw(&g, [(Int(round(cy + 2.5)), Int(round(cx + 10))), (Int(round(cy + 2.5)), Int(round(cx + 11)))], "P")
        let ex = Int(round(cx + 9.5)), ey = Int(round(cy - 3.0 + (isSniff ? 2.5 : 0)))
        if f.happy || isApple {
            drawHappyEyeRaw(&g, cx: ex, cy: ey)
        } else if blink {
            drawClosedEyeRaw(&g, cx: ex, cy: ey)
        } else {
            drawBrightEyeRaw(&g, cx: ex, cy: ey)
        }

        if isSniff {
            let sp = Int(phase * 4) % 3
            setRaw(&g, Int(groundY) - 3 - sp, Int(round(snoutX + 5)), "A")
            setRaw(&g, Int(groundY) - 2, Int(round(snoutX + 7 - Double(sp))), "G")
        } else if isApple {
            let ax = Int(round(snoutX + 5.0)), ay = Int(round(groundY - 3.5 + sin(phase * 4.0) * 0.8))
            drawShadedCircleRaw(&g, cx: Double(ax), cy: Double(ay), r: 3.2, base: "R", hi: "P", shade: "R")
            setRaw(&g, ay - 4, ax, "G"); setRaw(&g, ay - 4, ax + 1, "G")
        }
    }

    private static func drawCurlyPigTailBody(_ body: inout [[Character]], x: Double, y: Double, phase: Double) {
        let b = sin(phase * 3.0) * 1.0
        fillTube(&body, points: [(x, y), (x - 3.5, y - 2 + b), (x - 5.0, y + 0.8 + b), (x - 2.8, y + 1.8 + b), (x - 5.5, y - 0.8 + b)], r: 1.0, fill: "P", hi: "W")
    }

    private static func renderRat(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.42) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.8 : (f.peekLook == .down ? 2.8 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 4.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.7) * 0.6
            drawCheeseRaw(&g, x: 49, y: 50)
            composeAnimal(&g) { body in
                fillTube(&body, points: [(20, 52), (13, 53), (9, 47), (12, 41), (20, 39)], r: 1.1, fill: "P", hi: "W")
                fillEllipse(&body, cx: 30, cy: 48 + b * 0.5, rx: 12.0, ry: 7.5, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 32, cy: 51 + b * 0.5, rx: 7.5, ry: 3.0, base: "W", hi: "W", shade: "M")
                fillCircle(&body, cx: 34, cy: 40 + b * 0.4, r: 4.8, ch: "B")
                fillCircle(&body, cx: 34.5, cy: 40.2 + b * 0.4, r: 2.8, ch: "P")
                fillEllipse(&body, cx: 40, cy: 47 + b * 0.4, rx: 6.2, ry: 4.5, base: "B", hi: "L", shade: "S")
            }
            setRaw(&g, Int(round(47 + b * 0.4)), 46, "P")
            drawClosedEyeRaw(&g, cx: 40, cy: 46 + Int(round(b * 0.4)))
            return
        }

        // Cute big-eared Chibi Mouse!
        let isNibble = (posture == .signatureA)
        let isSentinel = (posture == .signatureB)
        let isGroom = (posture == .signatureC)
        let isUpright = isNibble || isSentinel || isGroom
        let nibble = isNibble ? sin(phase * 3.8) : 0.0
        let stride = f.walking ? phase * 3.8 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.6 : sin(phase * 1.3) * 0.5

        let cx = (isUpright ? 30.0 : 28.0) + peekDx
        let cy = (isSentinel ? 40.5 : (isGroom ? 45.5 : (isNibble ? 41.5 : 43.0))) - (isUpright ? 0 : bob)
        let hx = isSentinel ? cx + 2.5 : (isGroom ? cx + 4.5 : (isNibble ? cx + 4.0 : cx + 10.2))
        let hy = (isSentinel ? cy - 15.0 : (isGroom ? cy - 8.5 : (isNibble ? cy - 13.0 + nibble * 0.8 : cy - 9.8))) + peekDy * 0.6

        composeAnimal(&g) { body in
            var tailPts: [(Double, Double)] = []
            for i in 0...9 {
                let u = Double(i) / 9.0
                let tx = (cx - 10.5) - u * 13.0
                let wave = sin(phase * (f.walking ? 3.2 : 1.4) - u * 3.2) * (1.5 + u * 2.5)
                let ty = (cy + 3.0) - u * 9.0 + wave
                tailPts.append((tx, ty))
            }
            fillTube(&body, points: tailPts, r: 1.05, fill: "P", hi: "W")

            if isSentinel {
                fillCapsule(&body, x0: cx - 3, y0: groundY - 0.5, x1: cx + 5, y1: groundY, r: 1.9, fill: "P", hi: "W")
                fillEllipse(&body, cx: cx, cy: cy + 1.0, rx: 6.8, ry: 12.2, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 2.2, cy: cy + 2.0, rx: 3.8, ry: 8.5, base: "W", hi: "W", shade: "M")
                fillCapsule(&body, x0: cx + 2.5, y0: cy - 3.5, x1: cx + 6.5, y1: cy - 1.0, r: 1.5, fill: "P", hi: "W")
            } else if isGroom {
                fillCapsule(&body, x0: cx - 3, y0: groundY - 0.5, x1: cx + 6, y1: groundY, r: 1.9, fill: "P", hi: "W")
                fillEllipse(&body, cx: cx, cy: cy + 1.5, rx: 9.8, ry: 8.2, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 3.2, cy: cy + 2.5, rx: 5.5, ry: 5.5, base: "W", hi: "W", shade: "M")
            } else if isNibble {
                fillCapsule(&body, x0: cx - 3, y0: groundY - 0.5, x1: cx + 6, y1: groundY, r: 1.9, fill: "P", hi: "W")
                fillEllipse(&body, cx: cx, cy: cy, rx: 9.2, ry: 10.4, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 3.2, cy: cy + 1.5, rx: 5.2, ry: 7.2, base: "W", hi: "W", shade: "M")
            } else {
                let sA = f.walking ? sin(stride) * 3.2 : 0
                let sB = f.walking ? sin(stride + .pi) * 3.2 : 0
                fillCapsule(&body, x0: cx - 6, y0: cy + 6, x1: cx - 6 + sA, y1: groundY, r: 1.8, fill: "P", hi: "W")
                fillEllipse(&body, cx: cx, cy: cy, rx: 11.8, ry: 8.8, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 2.2, cy: cy + 4.5, rx: 7.8, ry: 3.5, base: "W", hi: "W", shade: "M")
                let tapY = (f.typing && f.typingRight) ? -2.5 : 0.0
                fillCapsule(&body, x0: cx + 7, y0: cy + 6, x1: cx + 9 + sB, y1: groundY + tapY, r: 1.8, fill: "P", hi: "W")
            }

            let earBob = sin(phase * 2.2) * 0.7
            fillCircle(&body, cx: hx - 4.2, cy: hy - 8.2 - earBob, r: 5.2, ch: "S")
            fillCircle(&body, cx: hx - 3.7, cy: hy - 7.8 - earBob, r: 2.9, ch: "P")
            fillEllipse(&body, cx: hx + 1.0, cy: hy, rx: 9.4, ry: 7.0, base: "B", hi: "L", shade: "S")
            fillCircle(&body, cx: hx - 1.5, cy: hy - 8.8 + earBob, r: 5.8, ch: "B")
            fillCircle(&body, cx: hx - 1.0, cy: hy - 8.3 + earBob, r: 3.5, ch: "P")

            if isNibble {
                fillCapsule(&body, x0: cx + 3, y0: cy - 2, x1: hx + 9, y1: hy + 6.5 + nibble * 0.8, r: 1.6, fill: "P", hi: "W")
            } else if isGroom {
                let rub = sin(phase * 4.5) * 1.6
                fillCapsule(&body, x0: cx + 3, y0: cy - 2, x1: hx + 6.5, y1: hy + 2 + rub, r: 1.6, fill: "P", hi: "W")
            }
        }

        let nx = Int(round(hx + 10.0)), ny = Int(round(hy + 1.0))
        plotRaw(&g, [(ny, nx - 1), (ny, nx), (ny + 1, nx - 1)], "P")
        plotRaw(&g, [(ny + 2, nx - 5), (ny + 2, nx - 4)], "P")
        drawWhiskersRaw(&g, x: nx - 2, y: ny + 1, dir: 1, phase: phase)
        let ex = Int(round(hx + 4.2)), ey = Int(round(hy - 1.5))
        if f.happy {
            drawHappyEyeRaw(&g, cx: ex, cy: ey)
            drawCheeseRaw(&g, x: nx + 4, y: Int(groundY) - 4)
        } else if blink || isNibble || isGroom {
            drawClosedEyeRaw(&g, cx: ex, cy: ey)
        } else {
            drawBrightEyeRaw(&g, cx: ex, cy: ey)
        }
        if isNibble {
            drawCheeseRaw(&g, x: Int(round(hx + 10.5)), y: Int(round(hy + 6.5 + nibble * 0.8)))
        } else if isSentinel {
            drawSoundArcsRaw(&g, x: nx + 2, y: ny - 1, phase: phase, ch: "K")
        }
    }

    private static func renderGoat(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.41) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.8 : (f.peekLook == .down ? 2.8 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.6
            composeAnimal(&g) { body in
                drawWoolCloudBody(&body, cx: 28, cy: 47 + b * 0.5, rx: 13.5, ry: 8.0)
                drawGoatHeadBody(&body, hx: 42, hy: 44 + b * 0.4, phase: phase, chew: false)
            }
            drawClosedEyeRaw(&g, cx: 44, cy: 43 + Int(round(b * 0.4)))
            return
        }

        let isClover = (posture == .signatureA)
        let isWoolHop = (posture == .signatureB)
        let isShake = (posture == .signatureC)
        let hopLift = isWoolHop ? max(0, sin(phase * 3.8)) * 9.0 : 0
        let shakeDx = isShake ? sin(phase * 11.0) * 1.8 : 0
        let stride = f.walking ? phase * 2.5 : phase * 1.0
        let bob = f.walking ? abs(sin(stride)) * 1.5 : sin(phase * 1.0) * 0.5
        let cx = 27.5 + peekDx + shakeDx
        let cy = 39.5 - bob - hopLift
        let hx = cx + 13.2
        let hy = cy - 7.8 + peekDy * 0.7

        composeAnimal(&g) { body in
            let sA = f.walking ? sin(stride) * 3.4 : (isWoolHop ? sin(phase * 3.8) * 2.4 : 0)
            let sB = f.walking ? sin(stride + .pi) * 3.4 : (isWoolHop ? -sin(phase * 3.8) * 2.4 : 0)

            // Far hooves
            fillLimb(&body, x0: cx - 8, y0: cy + 6, x1: cx - 8 + sB * 0.5, y1: cy + 11, x2: cx - 8 + sB, y2: min(groundY, cy + 15.5), rUpper: 2.0, rLower: 1.4, fill: "S", hi: "S")
            fillLimb(&body, x0: cx + 6, y0: cy + 6, x1: cx + 6 + sA * 0.5, y1: cy + 11, x2: cx + 6 + sA, y2: min(groundY, cy + 15.5), rUpper: 2.0, rLower: 1.4, fill: "S", hi: "S")

            // Fluffy scalloped cloud-wool fleece body + cotton tail
            fillCircle(&body, cx: cx - 14.5, cy: cy - 1.0 + sin(phase * 2.5) * 0.7, r: 3.6, ch: "W")
            drawWoolCloudBody(&body, cx: cx, cy: cy, rx: 13.5, ry: 8.8)

            // Near hooves (warm brown/dark hooves)
            let tapY = (f.typing && f.typingRight) ? -2.5 : 0.0
            fillLimb(&body, x0: cx - 6, y0: cy + 6.5, x1: cx - 6 + sA * 0.5, y1: cy + 11.5, x2: cx - 6 + sA, y2: min(groundY, cy + 15.5), rUpper: 2.1, rLower: 1.5, fill: "B", hi: "W")
            fillCircle(&body, cx: cx - 6 + sA, cy: min(groundY, cy + 15.5) - 0.5, r: 1.5, ch: "S")
            fillLimb(&body, x0: cx + 8, y0: cy + 6.5, x1: cx + 8 + sB * 0.5, y1: cy + 11.5 + tapY * 0.4, x2: cx + 8 + sB, y2: min(groundY, cy + 15.5) + tapY, rUpper: 2.1, rLower: 1.5, fill: "B", hi: "W")
            fillCircle(&body, cx: cx + 8 + sB, cy: min(groundY, cy + 15.5) - 0.5 + tapY, r: 1.5, ch: "S")

            // Sweet lamb face
            drawGoatHeadBody(&body, hx: hx, hy: hy, phase: phase, chew: isClover)
        }

        // Cute pink blush, nose & gentle bright eyes
        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy + 2, ix + 4, "P"); setRaw(&g, iy + 2, ix + 5, "P")
        setRaw(&g, iy + 1, ix + 7, "O")
        if f.happy || isWoolHop {
            drawHappyEyeRaw(&g, cx: ix + 2, cy: iy - 1)
        } else if blink {
            drawClosedEyeRaw(&g, cx: ix + 2, cy: iy - 1)
        } else {
            drawBrightEyeRaw(&g, cx: ix + 2, cy: iy - 1)
        }
        if isClover {
            let cxC = ix + 8, cyC = iy + 3 + Int(round(sin(phase * 3.8) * 0.7))
            plotRaw(&g, [(cyC, cxC), (cyC - 1, cxC + 1), (cyC, cxC + 2), (cyC + 1, cxC + 1)], "G")
        }
        if isShake {
            let p = Int(phase * 5) % 3
            drawCloudPuffRaw(&g, cx: Int(round(cx - 14 - Double(p))), cy: Int(round(cy - 8 - Double(p))), ch: "W")
            drawCloudPuffRaw(&g, cx: Int(round(cx + 3 + Double(p))), cy: Int(round(cy - 12 - Double(p))), ch: "C")
        }
    }

    private static func drawWoolCloudBody(_ body: inout [[Character]], cx: Double, cy: Double, rx: Double, ry: Double) {
        let puffs: [(Double, Double, Double)] = [
            (-rx * 0.65, -ry * 0.2, 5.5),
            (-rx * 0.25, -ry * 0.55, 6.2),
            (rx * 0.28, -ry * 0.55, 6.2),
            (rx * 0.68, -ry * 0.15, 5.5),
            (-rx * 0.55, ry * 0.35, 5.4),
            (0.0, ry * 0.45, 6.0),
            (rx * 0.55, ry * 0.35, 5.4),
            (0.0, 0.0, 7.2)
        ]
        for (dx, dy, r) in puffs {
            let x0 = cx + dx, y0 = cy + dy
            let ir = Int(ceil(r))
            let ix = Int(round(x0)), iy = Int(round(y0))
            for py in -ir...ir {
                for px in -ir...ir where hypot(Double(px), Double(py)) <= r {
                    let ch: Character = (dy + Double(py) > ry * 0.45) ? "M" : ((Double(py) < -r * 0.35) ? "L" : "W")
                    setRaw(&body, iy + py, ix + px, ch)
                }
            }
        }
        // Subtle wool curl accents inside fleece
        plotRaw(&body, [
            (Int(round(cy - 2)), Int(round(cx - 4))), (Int(round(cy - 1)), Int(round(cx - 3))),
            (Int(round(cy + 1)), Int(round(cx + 2))), (Int(round(cy + 2)), Int(round(cx + 3)))
        ], "S")
    }

    private static func drawGoatHeadBody(_ body: inout [[Character]], hx: Double, hy: Double, phase: Double, chew: Bool) {
        fillTube(&body, points: [(hx - 2, hy - 5), (hx - 5, hy - 10.5), (hx - 9, hy - 7)], r: 1.6, fill: "A", hi: "W")
        fillTube(&body, points: [(hx + 2, hy - 5), (hx - 1, hy - 11.5), (hx - 5, hy - 9)], r: 1.7, fill: "A", hi: "W")
        fillCircle(&body, cx: hx - 0.5, cy: hy - 5.2, r: 3.8, ch: "W")
        fillEllipse(&body, cx: hx + 1.5, cy: hy, rx: 6.8, ry: 5.7, base: "B", hi: "L", shade: "S")
        fillTube(&body, points: [(hx - 4, hy - 1), (hx - 7, hy + 2.5)], r: 1.5, fill: "B", hi: "L")
        let chewDy = chew ? sin(phase * 3.8) * 0.8 : 0
        fillTube(&body, points: [(hx + 3, hy + 4.5 + chewDy), (hx + 4, hy + 8 + chewDy)], r: 1.2, fill: "W", hi: "W")
    }

    // MARK: - STYLE D: 机敏戏谑系 — 申猴 (Monkey / Sun Wukong)

    private static func renderMonkey(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.45) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -3.0 : (f.peekLook == .down ? 3.0 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 4.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.65) * 0.6
            composeAnimal(&g) { body in
                fillTube(&body, points: [(21, 52), (13, 51), (12, 42), (18, 37), (26, 38)], r: 1.5, fill: "B", hi: "L")
                fillEllipse(&body, cx: 31, cy: 47 + b * 0.5, rx: 11.0, ry: 7.2, base: "B", hi: "L", shade: "S")
                drawMonkeyHeadBody(&body, hx: 40, hy: 44 + b * 0.4, headband: false, phase: phase)
            }
            drawClosedEyeRaw(&g, cx: 42, cy: 43 + Int(round(b * 0.4)))
            return
        }

        if posture == .signatureC {
            let cx = 31.0 + peekDx
            let bob = sin(phase * 4.0) * 2.5
            let cy = 34.0 + bob
            let hx = cx + 2.5
            let hy = cy - 12.5
            let spin = phase * 5.2
            let dx = cos(spin) * 14.0
            let dy = sin(spin) * 14.0

            composeAnimal(&g) { body in
                fillTube(&body, points: [(cx - 7, cy + 3), (cx - 15, cy - 2), (cx - 18, cy - 10), (cx - 13, cy - 15)], r: 1.25, fill: "B", hi: "L")
                fillLimb(&body, x0: cx - 4, y0: cy + 5, x1: cx - 9, y1: cy + 10, x2: cx - 5, y2: cy + 14, rUpper: 2.2, rLower: 1.7, fill: "S", hi: "B")
                fillLimb(&body, x0: cx + 3, y0: cy + 5, x1: cx + 8, y1: cy + 8, x2: cx + 5, y2: cy + 13, rUpper: 2.2, rLower: 1.7, fill: "B", hi: "L")
                fillEllipse(&body, cx: cx, cy: cy, rx: 7.8, ry: 8.6, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: cx + 2.2, cy: cy + 1.0, rx: 4.6, ry: 5.8, base: "W", hi: "W", shade: "W")
                fillTube(&body, points: [(cx - 6.5, cy - 5.5), (cx + 1.0, cy - 4.0), (cx + 5.5, cy - 5.5)], r: 2.0, fill: "R", hi: "R")
                fillCircle(&body, cx: cx + 2.5, cy: cy - 3.8, r: 1.2, ch: "A")
                fillTube(&body, points: [(cx - 6.5, cy + 3.8), (cx + 6.5, cy + 3.8)], r: 1.15, fill: "A", hi: "A")
                drawMonkeyHeadBody(&body, hx: hx, hy: hy, headband: true, phase: phase)
                drawJinguBangBody(&body, x0: cx + 2.0 - dx, y0: cy - 1.0 - dy, x1: cx + 2.0 + dx, y1: cy - 1.0 + dy)
                fillCapsule(&body, x0: cx + 3.5, y0: cy - 2.0, x1: cx + 5.0 + cos(spin) * 4.0, y1: cy - 1.0 + sin(spin) * 4.0, r: 1.8, fill: "B", hi: "L")
            }
            for step in 1...4 {
                let a = spin - Double(step) * 0.35
                let tx = Int(round(cx + 2.0 + cos(a) * 14.5))
                let ty = Int(round(cy - 1.0 + sin(a) * 14.5))
                setRaw(&g, ty, tx, step % 2 == 0 ? "A" : "R")
                let tx2 = Int(round(cx + 2.0 - cos(a) * 14.5))
                let ty2 = Int(round(cy - 1.0 - sin(a) * 14.5))
                setRaw(&g, ty2, tx2, step % 2 == 0 ? "R" : "A")
            }
            let ix = Int(round(hx)), iy = Int(round(hy))
            setRaw(&g, iy + 2, ix + 4, "P"); setRaw(&g, iy + 2, ix + 5, "P")
            drawBrightEyeRaw(&g, cx: ix + 2, cy: iy - 1)
            setRaw(&g, iy - 1, ix + 3, "A")
            return
        }

        let isPeach = (posture == .signatureA)
        let isLookout = (posture == .signatureB)
        let stride = f.walking ? phase * 3.4 : phase * 1.2
        let hopLift = f.walking ? max(0, sin(stride)) * 4.5 : 0
        let cx = (isLookout ? 31.5 : 30.0) + peekDx
        let cy = (isLookout ? 40.0 : (isPeach ? 42.5 : 41.5)) - hopLift
        let hx = cx + (isLookout ? 4.8 : 3.2)
        let hy = cy - (isLookout ? 13.5 : 14.5) + peekDy * 0.7

        composeAnimal(&g) { body in
            var tailPts: [(Double, Double)] = []
            for i in 0...9 {
                let u = Double(i) / 9.0
                let wave = sin(phase * 1.8 - u * 2.5) * 1.8
                let tx = (cx - 8.2) - u * 12.0 - sin(u * .pi * 0.85) * 4.5 + wave * u
                let ty = (cy + 4.0) - u * 22.0 - sin(u * .pi * 1.2) * 3.0
                tailPts.append((tx, ty))
            }
            fillTube(&body, points: tailPts, r: 1.2, fill: "B", hi: "L")

            let sA = f.walking ? sin(stride) * 4.2 : 0
            let sB = f.walking ? sin(stride + .pi) * 4.2 : 0
            if isPeach {
                fillCapsule(&body, x0: cx - 5, y0: cy + 7.5, x1: cx + 5, y1: groundY, r: 2.3, fill: "B", hi: "L")
                drawJinguBangBody(&body, x0: cx - 12.0, y0: cy - 11.0, x1: cx + 7.0, y1: cy + 8.0)
            } else {
                fillLimb(&body, x0: cx - 4.5, y0: cy + 5.5, x1: cx - 6.5 + sB * 0.5, y1: cy + 9.5, x2: cx - 5.5 + sB, y2: min(groundY, cy + 13.5), rUpper: 2.3, rLower: 1.8, fill: "S", hi: "B")
                fillLimb(&body, x0: cx + 3.5, y0: cy + 5.5, x1: cx + 5.5 + sA * 0.5, y1: cy + 9.5, x2: cx + 5.5 + sA, y2: min(groundY, cy + 13.5), rUpper: 2.3, rLower: 1.8, fill: "B", hi: "L")
            }

            fillEllipse(&body, cx: cx, cy: cy + 0.5, rx: 8.2, ry: 9.4, base: "B", hi: "L", shade: "S")
            fillEllipse(&body, cx: cx + 2.8, cy: cy + 1.5, rx: 4.8, ry: 6.4, base: "W", hi: "W", shade: "W")
            fillTube(&body, points: [(cx - 7.0, cy - 6.0), (cx + 1.5, cy - 4.2), (cx + 6.5, cy - 6.0)], r: 2.1, fill: "R", hi: "R")
            fillCircle(&body, cx: cx + 3.0, cy: cy - 3.8, r: 1.2, ch: "A")
            fillTube(&body, points: [(cx - 7.0, cy + 4.5), (cx + 7.0, cy + 4.5)], r: 1.2, fill: "A", hi: "A")

            let munch = isPeach ? sin(phase * 4.0) * 1.0 : 0
            drawMonkeyHeadBody(&body, hx: hx, hy: hy + munch * 0.5, headband: true, phase: phase)

            if isPeach {
                fillCapsule(&body, x0: cx + 4.5, y0: cy - 1, x1: hx + 8.5, y1: hy + 6.5 + munch, r: 1.9, fill: "B", hi: "L")
            } else if isLookout {
                fillLimb(&body, x0: cx + 5.0, y0: cy - 2.5, x1: cx + 13.0, y1: cy - 5.5, x2: hx + 6.5, y2: hy - 5.5, rUpper: 1.9, rLower: 1.6, fill: "B", hi: "L")
                drawJinguBangBody(&body, x0: cx - 10.0, y0: cy - 16.0, x1: cx - 13.0, y1: groundY)
                fillLimb(&body, x0: cx - 5.0, y0: cy - 1.5, x1: cx - 9.0, y1: cy + 1.5, x2: cx - 11.0, y2: cy + 1.5, rUpper: 1.9, rLower: 1.6, fill: "B", hi: "L")
            } else {
                let tapY = (f.typing && f.typingRight) ? -3.0 : 0.0
                drawJinguBangBody(&body, x0: cx + 12.5, y0: cy - 17.0 + tapY * 0.3, x1: cx + 10.5, y1: groundY)
                fillLimb(&body, x0: cx + 4.5, y0: cy - 2.0, x1: cx + 8.5, y1: cy - 1.5 + tapY * 0.5, x2: cx + 11.5, y2: cy - 2.0 + tapY, rUpper: 1.9, rLower: 1.6, fill: "B", hi: "L")
            }
        }

        let ix = Int(round(hx)), iy = Int(round(hy))
        setRaw(&g, iy + 2, ix + 4, "P"); setRaw(&g, iy + 2, ix + 5, "P")
        if f.happy || isPeach {
            drawHappyEyeRaw(&g, cx: ix + 2, cy: iy - 1)
        } else if blink {
            drawClosedEyeRaw(&g, cx: ix + 2, cy: iy - 1)
        } else {
            drawBrightEyeRaw(&g, cx: ix + 2, cy: iy - 1)
            setRaw(&g, iy - 1, ix + 3, "A")
        }
        if isPeach {
            drawPeachRaw(&g, x: ix + 10, y: iy + 6 + Int(round(sin(phase * 4.0))))
        } else if f.happy {
            drawPeachRaw(&g, x: Int(round(cx + 15)), y: Int(round(cy + 3)))
        }
    }

    private static func drawJinguBangBody(_ body: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double) {
        let mx0 = x0 + (x1 - x0) * 0.22
        let my0 = y0 + (y1 - y0) * 0.22
        let mx1 = x0 + (x1 - x0) * 0.78
        let my1 = y0 + (y1 - y0) * 0.78
        fillTube(&body, points: [(mx0, my0), (mx1, my1)], r: 1.15, fill: "R", hi: "R")
        fillTube(&body, points: [(x0, y0), (mx0, my0)], r: 1.45, fill: "A", hi: "A")
        fillTube(&body, points: [(mx1, my1), (x1, y1)], r: 1.45, fill: "A", hi: "A")
    }

    private static func drawMonkeyHeadBody(_ body: inout [[Character]], hx: Double, hy: Double, headband: Bool, phase: Double = 0) {
        fillCircle(&body, cx: hx - 7.5, cy: hy - 0.5, r: 3.4, ch: "B")
        fillCircle(&body, cx: hx - 7.3, cy: hy - 0.5, r: 1.8, ch: "W")
        fillCircle(&body, cx: hx + 7.0, cy: hy - 0.5, r: 3.2, ch: "B")
        fillCircle(&body, cx: hx + 6.7, cy: hy - 0.5, r: 1.6, ch: "W")
        fillCircle(&body, cx: hx, cy: hy, r: 8.0, ch: "B")
        fillEllipse(&body, cx: hx + 1.8, cy: hy + 1.2, rx: 5.6, ry: 4.8, base: "W", hi: "W", shade: "W")
        fillCircle(&body, cx: hx + 0.4, cy: hy - 1.5, r: 2.6, ch: "W")
        fillCircle(&body, cx: hx + 3.6, cy: hy - 1.5, r: 2.6, ch: "W")
        if headband {
            let hyBand = Int(round(hy - 5.2))
            for dx in -5...5 {
                setRaw(&body, hyBand, Int(round(hx)) + dx, "A")
                if abs(dx) <= 4 { setRaw(&body, hyBand - 1, Int(round(hx)) + dx, "A") }
            }
            setRaw(&body, hyBand - 1, Int(round(hx + 1.5)), "R")
            let sway = sin(phase * 2.5) * 1.6
            fillTube(&body, points: [(hx - 1.0, hy - 7.0), (hx - 6.0, hy - 13.0 + sway * 0.4), (hx - 12.0, hy - 15.0 + sway)], r: 0.9, fill: "A", hi: "R")
            fillTube(&body, points: [(hx + 1.0, hy - 7.0), (hx - 3.0, hy - 14.0 - sway * 0.4), (hx - 8.5, hy - 17.5 - sway)], r: 0.9, fill: "R", hi: "A")
        }
    }

    // MARK: - Signature D (踏星腾跃) & Signature E (星宿显圣)

    private static func renderCelestialLeap(_ g: inout [[Character]], theme: PixelPetTheme, phase: Double) {
        let bob = sin(phase * 2.2) * 3.0
        drawStarCloudRaw(&g, cx: 20, cy: 52, scale: 1.0, goldRim: theme == .zodiacMonkey || theme == .zodiacPig)
        drawStarCloudRaw(&g, cx: 44, cy: 50, scale: 1.1, goldRim: theme == .zodiacMonkey || theme == .zodiacPig)
        var f = Flags()
        f.happy = (theme == .zodiacDog || theme == .zodiacPig || theme == .zodiacGoat)
        var temp = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)
        switch theme {
        case .zodiacRat:
            composeAnimal(&temp) { body in
                fillTube(&body, points: [(18, 42), (10, 44), (5, 41)], r: 1.05, fill: "P", hi: "W")
                fillCapsule(&body, x0: 19, y0: 41, x1: 12, y1: 47, r: 1.8, fill: "P", hi: "W")
                fillEllipse(&body, cx: 28, cy: 38, rx: 11.5, ry: 7.2, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 30, cy: 41.5, rx: 7.5, ry: 2.8, base: "W", hi: "W", shade: "M")
                fillCapsule(&body, x0: 36, y0: 40, x1: 44, y1: 35, r: 1.8, fill: "P", hi: "W")
                fillCircle(&body, cx: 35, cy: 25, r: 5.0, ch: "S")
                fillCircle(&body, cx: 35.5, cy: 25.3, r: 2.8, ch: "P")
                fillEllipse(&body, cx: 40, cy: 33, rx: 9.0, ry: 6.6, base: "B", hi: "L", shade: "S")
                fillCircle(&body, cx: 37.5, cy: 24.5, r: 5.6, ch: "B")
                fillCircle(&body, cx: 38.0, cy: 25.0, r: 3.3, ch: "P")
            }
            plotRaw(&temp, [(34, 49), (34, 50), (35, 49)], "P")
            drawWhiskersRaw(&temp, x: 47, y: 35, dir: 1, phase: phase)
            drawBrightEyeRaw(&temp, cx: 43, cy: 31)
        case .zodiacOx:
            composeAnimal(&temp) { body in
                fillTube(&body, points: [(14, 35), (9, 38), (6, 43)], r: 1.1, fill: "S", hi: "B")
                fillLimb(&body, x0: 19, y0: 41, x1: 14, y1: 46, x2: 10, y2: 49, rUpper: 3.0, rLower: 2.1, fill: "S", hi: "S")
                fillLimb(&body, x0: 36, y0: 41, x1: 42, y1: 44, x2: 47, y2: 46, rUpper: 3.0, rLower: 2.1, fill: "B", hi: "L")
                fillEllipse(&body, cx: 27, cy: 36, rx: 14.0, ry: 8.6, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 34, cy: 31, rx: 7.8, ry: 6.2, base: "B", hi: "L", shade: "B")
                drawOxHeadBody(&body, hx: 43, hy: 32, tilt: 0.12, bellow: false, chew: false, phase: phase)
            }
            drawBrightEyeRaw(&temp, cx: 45, cy: 30)
            plotRaw(&temp, [(35, 49), (35, 51)], "O")
            plotRaw(&temp, [(37, 49), (38, 50), (38, 51), (37, 52)], "A")
        case .zodiacTiger:   renderTiger(&temp, flags: f, posture: .signatureA, phase: phase)
        case .zodiacRabbit:  renderRabbit(&temp, flags: f, posture: .roaming, phase: phase)
        case .zodiacSnake:   renderSnake(&temp, flags: f, posture: .signatureC, phase: phase)
        case .zodiacHorse:
            composeAnimal(&temp) { body in
                fillTube(&body, points: [(14, 34), (9, 36), (5, 40)], r: 2.2, fill: "S", hi: "S")
                fillLimb(&body, x0: 18, y0: 39, x1: 13, y1: 44, x2: 9, y2: 48, rUpper: 2.4, rLower: 1.5, fill: "S", hi: "S")
                fillLimb(&body, x0: 36, y0: 39, x1: 43, y1: 41, x2: 49, y2: 43, rUpper: 2.4, rLower: 1.5, fill: "B", hi: "L")
                fillEllipse(&body, cx: 27, cy: 35, rx: 13.0, ry: 6.4, base: "B", hi: "L", shade: "S")
                fillTube(&body, points: [(37, 34), (42, 27), (45, 22)], r: 3.4, fill: "B", hi: "L")
                drawHorseManeBody(&body, pts: [(42, 22), (40, 26), (38, 30)], phase: phase)
                drawHorseHeadBody(&body, hx: 46, hy: 21, tilt: 0.2, neigh: false)
            }
            drawBrightEyeRaw(&temp, cx: 47, cy: 20)
        case .zodiacGoat:    renderGoat(&temp, flags: f, posture: .signatureB, phase: phase)
        case .zodiacMonkey:
            composeAnimal(&temp) { body in
                fillTube(&body, points: [(21, 39), (13, 35), (10, 27)], r: 1.2, fill: "B", hi: "L")
                fillLimb(&body, x0: 25, y0: 41, x1: 21, y1: 46, x2: 19, y2: 50, rUpper: 2.2, rLower: 1.7, fill: "S", hi: "B")
                fillLimb(&body, x0: 34, y0: 41, x1: 39, y1: 44, x2: 43, y2: 48, rUpper: 2.2, rLower: 1.7, fill: "B", hi: "L")
                fillEllipse(&body, cx: 30, cy: 36, rx: 8.0, ry: 8.6, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 32.5, cy: 37, rx: 4.5, ry: 5.8, base: "W", hi: "W", shade: "W")
                fillTube(&body, points: [(23, 30), (31, 32), (36, 30)], r: 2.1, fill: "R", hi: "R")
                fillCircle(&body, cx: 33, cy: 32, r: 1.2, ch: "A")
                fillTube(&body, points: [(23, 40), (37, 40)], r: 1.2, fill: "A", hi: "A")
                drawMonkeyHeadBody(&body, hx: 34, hy: 22, headband: true, phase: phase)
                drawJinguBangBody(&body, x0: 18, y0: 20, x1: 44, y1: 38)
                fillCapsule(&body, x0: 35, y0: 33, x1: 42, y1: 35, r: 1.8, fill: "B", hi: "L")
            }
            setRaw(&temp, 24, 38, "P"); setRaw(&temp, 24, 39, "P")
            drawBrightEyeRaw(&temp, cx: 36, cy: 21)
            setRaw(&temp, 21, 37, "A")
        case .zodiacRooster: renderRooster(&temp, flags: f, posture: .signatureC, phase: phase)
        case .zodiacDog:
            composeAnimal(&temp) { body in
                fillCircle(&body, cx: 16, cy: 34, r: 4.2, ch: "B")
                fillCircle(&body, cx: 16.5, cy: 34.5, r: 2.0, ch: "W")
                fillLimb(&body, x0: 21, y0: 41, x1: 16, y1: 46, x2: 12, y2: 50, rUpper: 2.2, rLower: 1.7, fill: "S", hi: "B")
                fillEllipse(&body, cx: 28, cy: 37, rx: 10.5, ry: 6.8, base: "B", hi: "L", shade: "S")
                fillEllipse(&body, cx: 30, cy: 40.5, rx: 7.2, ry: 2.5, base: "W", hi: "W", shade: "W")
                fillLimb(&body, x0: 35, y0: 40, x1: 42, y1: 39, x2: 47, y2: 36, rUpper: 2.2, rLower: 1.7, fill: "B", hi: "L")
                fillCircle(&body, cx: 47.5, cy: 36, r: 1.8, ch: "W")
                fillTube(&body, points: [(33, 33), (39, 35)], r: 1.25, fill: "R", hi: "R")
                fillCircle(&body, cx: 40, cy: 36, r: 1.5, ch: "A")
                drawDogHeadBody(&body, hx: 39, hy: 25, tilt: -0.1)
            }
            setRaw(&temp, 21, 42, "W"); setRaw(&temp, 21, 43, "W")
            plotRaw(&temp, [(26, 48), (27, 48), (26, 47)], "O")
            drawHappyEyeRaw(&temp, cx: 42, cy: 24)
        case .zodiacPig:     renderPig(&temp, flags: f, posture: .roaming, phase: phase)
        case .zodiacDragon:  break
        }
        let lift = Int(round(7.0 + bob))
        for r in 0..<rows {
            for c in 0..<cols where temp[r][c] != "." {
                let nr = r - lift
                if nr >= 0 && nr < rows { g[nr][c] = temp[r][c] }
            }
        }
        drawGlowingStarRaw(&g, cx: 14, cy: 16, phase: phase)
        drawGlowingStarRaw(&g, cx: 50, cy: 14, phase: phase + 1.3)
    }

    private static func renderStarMansionAscension(_ g: inout [[Character]], theme: PixelPetTheme, phase: Double) {
        // Astral ritual ring on ground
        for i in 0..<24 {
            let a = Double(i) * (.pi * 2.0 / 24.0) + phase * 0.6
            let rx = Int(round(32.0 + cos(a) * 20.5))
            let ry = Int(round(56.0 + sin(a) * 3.5))
            if g.indices.contains(ry) && g[ry].indices.contains(rx) && (g[ry][rx] == "." || g[ry][rx] == "N") {
                g[ry][rx] = (i % 2 == 0) ? "K" : "A"
            }
        }
        let f = Flags()
        switch theme {
        case .zodiacRat:     renderRat(&g, flags: f, posture: .signatureB, phase: phase)
        case .zodiacOx:      renderOx(&g, flags: f, posture: .signatureC, phase: phase)
        case .zodiacTiger:   renderTiger(&g, flags: f, posture: .signatureB, phase: phase)
        case .zodiacRabbit:  renderRabbit(&g, flags: f, posture: .signatureB, phase: phase)
        case .zodiacSnake:   renderSnake(&g, flags: f, posture: .signatureA, phase: phase)
        case .zodiacHorse:   renderHorse(&g, flags: f, posture: .signatureC, phase: phase)
        case .zodiacGoat:    renderGoat(&g, flags: f, posture: .idle, phase: phase)
        case .zodiacMonkey:  renderMonkey(&g, flags: f, posture: .signatureB, phase: phase)
        case .zodiacRooster: renderRooster(&g, flags: f, posture: .signatureA, phase: phase)
        case .zodiacDog:     renderDog(&g, flags: f, posture: .signatureA, phase: phase)
        case .zodiacPig:     renderPig(&g, flags: f, posture: .signatureA, phase: phase)
        case .zodiacDragon:  break
        }
        applyStarMansionResonance(&g, theme: theme, phase: phase)
    }

    private static func applyStarMansionResonance(_ g: inout [[Character]], theme: PixelPetTheme, phase: Double) {
        let nodes: [(Int, Int)]
        switch theme {
        case .zodiacRat:     nodes = [(9, 17), (7, 29), (11, 41), (8, 52)]
        case .zodiacOx:      nodes = [(11, 16), (7, 25), (9, 35), (5, 44), (11, 51)]
        case .zodiacTiger:   nodes = [(12, 13), (8, 23), (7, 33), (9, 44), (13, 51)]
        case .zodiacRabbit:  nodes = [(7, 21), (9, 29), (8, 39), (11, 47)]
        case .zodiacSnake:   nodes = [(11, 15), (7, 24), (11, 33), (7, 43), (11, 52)]
        case .zodiacHorse:   nodes = [(9, 16), (5, 27), (8, 37), (5, 48)]
        case .zodiacGoat:    nodes = [(8, 21), (5, 32), (11, 32), (8, 43)]
        case .zodiacMonkey:  nodes = [(9, 20), (5, 32), (9, 44)]
        case .zodiacRooster: nodes = [(8, 19), (5, 27), (9, 32), (5, 39), (9, 47)]
        case .zodiacDog:     nodes = [(9, 19), (7, 31), (8, 44)]
        case .zodiacPig:     nodes = [(7, 21), (7, 41), (12, 24), (12, 44)]
        case .zodiacDragon:  nodes = []
        }
        if nodes.count >= 2 {
            for i in 0..<(nodes.count - 1) {
                let p0 = nodes[i], p1 = nodes[i + 1]
                let steps = max(2, max(abs(p1.0 - p0.0), abs(p1.1 - p0.1)))
                for s in 1..<steps where s % 2 == 0 {
                    let r = p0.0 + Int(round(Double(p1.0 - p0.0) * Double(s) / Double(steps)))
                    let c = p0.1 + Int(round(Double(p1.1 - p0.1) * Double(s) / Double(steps)))
                    if g.indices.contains(r) && g[r].indices.contains(c) && (g[r][c] == "." || g[r][c] == "N") {
                        g[r][c] = "K"
                    }
                }
            }
        }
        for (idx, (r, c)) in nodes.enumerated() {
            let pulse = sin(phase * 2.4 + Double(idx) * 1.1) > 0.25
            if g.indices.contains(r) && g[r].indices.contains(c) && (g[r][c] == "." || g[r][c] == "N") {
                g[r][c] = pulse ? "W" : "A"
            }
        }
    }

    // MARK: - Overlays & Cleaning Skills

    private static func applyEdgePeekOverlay(_ g: inout [[Character]], edge: PetScreenEdge, look: PetPeekDirection, phase: Double) {
        let twinkle = Int(phase * 3) % 2 == 0
        let r: Int, c: Int
        switch edge {
        case .left, .right:
            r = (look == .up) ? 13 : ((look == .down) ? 40 : 27)
            c = 57
        case .top:    r = 48; c = 45
        case .bottom: r = 13; c = 45
        }
        if g.indices.contains(r) && g[r].indices.contains(c) && (g[r][c] == "." || g[r][c] == "N") {
            plotRaw(&g, [(r, c), (r - 1, c), (r + 1, c), (r, c - 1), (r, c + 1)], twinkle ? "A" : "K")
            setRaw(&g, r, c, "W")
        }
    }

    private static func applyCommonOverlays(_ g: inout [[Character]], theme: PixelPetTheme, flags f: Flags, phase: Double) {
        if f.sleeping {
            let zLift = Int(round(sin(phase * 1.2) * 2.0))
            let zc = 45, zr = 26 + zLift
            plotRaw(&g, [(zr, zc), (zr, zc + 1), (zr, zc + 2), (zr + 1, zc + 1), (zr + 2, zc), (zr + 2, zc + 1), (zr + 2, zc + 2)], "Z")
            plotRaw(&g, [(zr - 5, zc + 5), (zr - 5, zc + 6), (zr - 4, zc + 6), (zr - 3, zc + 5), (zr - 3, zc + 6)], "Z")
            return
        }
        if f.happy {
            let lift = Int(round(sin(phase * 2.5) * 2.0))
            let hc = 37, hr = 11 + lift
            plotRaw(&g, [
                (hr, hc - 1), (hr, hc + 1),
                (hr + 1, hc - 2), (hr + 1, hc - 1), (hr + 1, hc), (hr + 1, hc + 1), (hr + 1, hc + 2),
                (hr + 2, hc - 1), (hr + 2, hc), (hr + 2, hc + 1),
                (hr + 3, hc)
            ], "H")
        }
        if f.overheated {
            let sft = Int(phase * 3) % 4
            plotRaw(&g, [(16 - sft, 32), (15 - sft, 33), (14 - sft, 32)], "C")
            plotRaw(&g, [(17 - sft, 40), (16 - sft, 41), (15 - sft, 40)], "C")
        }
        if f.scanning {
            let sweepX = 5 + (Int(phase * 11.0) % (cols - 10))
            for r in 8..<(rows - 8) where g[r][sweepX] == "." || g[r][sweepX] == "N" {
                if (r + Int(phase * 4)) % 2 == 0 {
                    g[r][sweepX] = (r % 4 == 0) ? "A" : "K"
                }
            }
        }
        if f.cleaning {
            switch theme {
            case .zodiacRat:
                let sweep = phase * 5.2
                for k in 0..<3 {
                    let a0 = sweep + Double(k) * (.pi * 2.0 / 3.0)
                    for s in 0..<8 {
                        let a = a0 + Double(s) * 0.18
                        let r = 14.0 + Double(s) * 1.8
                        let rx = Int(round(32.0 + cos(a) * r)), ry = Int(round(35.0 + sin(a) * r * 0.72))
                        if g.indices.contains(ry) && g[ry].indices.contains(rx) && g[ry][rx] == "." { g[ry][rx] = (s % 2 == 0) ? "A" : "W" }
                    }
                }
            case .zodiacOx:
                let rad = 8 + (Int(phase * 8) % 16)
                for dx in -rad...rad where abs(dx) > rad - 3 {
                    setRaw(&g, 54, 32 + dx, "A"); setRaw(&g, 53, 32 + dx, "K")
                }
            case .zodiacTiger:
                let off = Int(phase * 5) % 4
                for i in 0..<10 {
                    setRaw(&g, 16 + i + off, 45 + i / 2, "A")
                    setRaw(&g, 19 + i + off, 49 + i / 2, "R")
                    setRaw(&g, 22 + i + off, 53 + i / 2, "W")
                }
            case .zodiacRabbit:
                let drop = Int(phase * 6) % 12
                for idx in 0..<6 {
                    let px = 12 + idx * 8, py = 14 + ((drop + idx * 4) % 32)
                    if g.indices.contains(py) && g[py].indices.contains(px) && g[py][px] == "." { g[py][px] = (idx % 2 == 0) ? "A" : "K" }
                }
            case .zodiacSnake:
                for h in 0..<34 {
                    let y = 52 - h
                    let w1 = Int(round(32.0 + sin(Double(h) * 0.28 - phase * 4.5) * 18.5))
                    if g.indices.contains(y) && g[y].indices.contains(w1) && g[y][w1] == "." { g[y][w1] = (h % 3 == 0) ? "A" : "G" }
                }
            case .zodiacHorse:
                for k in 0..<3 {
                    let y0 = 16 + k * 12
                    for x in 8..<56 {
                        let y = y0 + Int(round(sin(Double(x) * 0.26 - phase * 4.0 + Double(k)) * 2.6))
                        if g.indices.contains(y) && g[y].indices.contains(x) && g[y][x] == "." { g[y][x] = (x % 3 == 0) ? "C" : "K" }
                    }
                }
            case .zodiacGoat:
                for i in 0..<4 {
                    let a = phase * 2.6 + Double(i) * (.pi * 0.5)
                    drawCloudPuffRaw(&g, cx: Int(round(32.0 + cos(a) * 19.0)), cy: Int(round(32.0 + sin(a) * 14.0)), ch: (i % 2 == 0) ? "W" : "C")
                }
            case .zodiacMonkey:
                let ang = phase * 4.5
                for step in -12...12 {
                    let rx = Int(round(32.0 + cos(ang) * Double(step)))
                    let ry = Int(round(16.0 + sin(ang) * Double(step) * 0.45))
                    setRaw(&g, ry, rx, abs(step) >= 9 ? "A" : "R")
                }
            case .zodiacRooster:
                drawGlowingStarRaw(&g, cx: 48, cy: 14, phase: phase)
            case .zodiacDog:
                let r = 9.0 + Double(Int(phase * 11) % 16)
                for i in 0..<20 {
                    let a = Double(i) * (.pi * 2.0 / 20.0)
                    let rx = Int(round(32.0 + cos(a) * r)), ry = Int(round(36.0 + sin(a) * r * 0.78))
                    if g.indices.contains(ry) && g[ry].indices.contains(rx) && g[ry][rx] == "." { g[ry][rx] = (i % 2 == 0) ? "A" : "K" }
                }
            case .zodiacPig:
                let fall = Int(phase * 5) % 12
                for (idx, ic) in [13, 25, 38, 50].enumerated() {
                    let r = 10 + ((fall + idx * 4) % 20)
                    if g.indices.contains(r) && g[r].indices.contains(ic) && g[r][ic] == "." {
                        plotRaw(&g, [(r, ic - 1), (r, ic), (r, ic + 1), (r - 1, ic)], "A")
                    }
                }
            case .zodiacDragon:
                break
            }
        }
    }

    // MARK: - Native 64x64 Drawing Primitives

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

    private static func drawCrease(_ g: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double, ch: Character) {
        let steps = max(2, Int(ceil(hypot(x1 - x0, y1 - y0))))
        for s in 0...steps {
            let u = Double(s) / Double(steps)
            setRaw(&g, Int(round(y0 + (y1 - y0) * u)), Int(round(x0 + (x1 - x0) * u)), ch)
        }
    }

    private static func drawBrightEyeRaw(_ g: inout [[Character]], cx: Int, cy: Int) {
        for dy in 0...2 { for dx in 0...2 { setRaw(&g, cy + dy, cx + dx, "E") } }
        setRaw(&g, cy, cx + 2, "W")
    }

    private static func drawClosedEyeRaw(_ g: inout [[Character]], cx: Int, cy: Int) {
        plotRaw(&g, [(cy + 1, cx), (cy + 1, cx + 1), (cy + 1, cx + 2)], "O")
    }

    private static func drawHappyEyeRaw(_ g: inout [[Character]], cx: Int, cy: Int) {
        plotRaw(&g, [(cy + 2, cx - 1), (cy + 1, cx), (cy, cx + 1), (cy + 1, cx + 2), (cy + 2, cx + 3)], "O")
    }

    private static func drawWhiskersRaw(_ g: inout [[Character]], x: Int, y: Int, dir: Int, phase: Double) {
        let w = Int(round(sin(phase * 2.2) * 0.8))
        setRaw(&g, y - 2 + w, x + dir * 2, "O"); setRaw(&g, y - 2 + w, x + dir * 3, "O"); setRaw(&g, y - 2 + w, x + dir * 4, "O")
        setRaw(&g, y + 1 - w, x + dir * 2, "O"); setRaw(&g, y + 1 - w, x + dir * 3, "O"); setRaw(&g, y + 1 - w, x + dir * 4, "O")
    }

    private static func drawCheeseRaw(_ g: inout [[Character]], x: Int, y: Int) {
        plotRaw(&g, [
            (y - 3, x), (y - 2, x - 1), (y - 2, x), (y - 2, x + 1),
            (y - 1, x - 2), (y - 1, x - 1), (y - 1, x), (y - 1, x + 1), (y - 1, x + 2),
            (y, x - 3), (y, x - 2), (y, x - 1), (y, x), (y, x + 1), (y, x + 2), (y, x + 3),
            (y + 1, x - 3), (y + 1, x - 2), (y + 1, x - 1), (y + 1, x), (y + 1, x + 1), (y + 1, x + 2), (y + 1, x + 3)
        ], "A")
        setRaw(&g, y, x, "S"); setRaw(&g, y, x - 2, "S"); setRaw(&g, y - 2, x, "W")
    }

    private static func drawCarrotRaw(_ g: inout [[Character]], x: Int, y: Int) {
        plotRaw(&g, [(y - 4, x - 1), (y - 4, x + 1), (y - 3, x), (y - 3, x - 1), (y - 3, x + 1)], "G")
        plotRaw(&g, [
            (y - 2, x - 1), (y - 2, x), (y - 2, x + 1),
            (y - 1, x - 1), (y - 1, x), (y - 1, x + 1),
            (y, x - 1), (y, x), (y, x + 1),
            (y + 1, x), (y + 2, x), (y + 3, x)
        ], "S")
        setRaw(&g, y - 1, x, "A")
    }

    private static func drawPeachRaw(_ g: inout [[Character]], x: Int, y: Int) {
        plotRaw(&g, [(y - 2, x), (y - 1, x - 2), (y - 1, x - 1), (y - 1, x), (y - 1, x + 1), (y - 1, x + 2), (y, x - 2), (y, x - 1), (y, x), (y, x + 1), (y, x + 2), (y + 1, x - 1), (y + 1, x), (y + 1, x + 1), (y + 2, x)], "P")
        plotRaw(&g, [(y - 2, x), (y - 1, x), (y - 1, x + 1)], "R")
        plotRaw(&g, [(y, x - 1), (y + 1, x - 1)], "W")
        plotRaw(&g, [(y + 2, x - 1), (y + 2, x + 1), (y + 3, x - 2), (y + 3, x + 2)], "G")
    }

    private static func drawBananaRaw(_ g: inout [[Character]], x: Int, y: Int) {
        plotRaw(&g, [(y - 3, x - 1), (y - 2, x), (y - 1, x + 1), (y, x + 1), (y + 1, x + 1), (y + 2, x), (y + 3, x - 1)], "A")
        setRaw(&g, y - 1, x + 2, "W")
    }

    private static func drawGrassPatchRaw(_ g: inout [[Character]], x: Int, y: Int, width: Int) {
        for dx in stride(from: 0, through: width, by: 5) {
            setRaw(&g, y, x + dx, "G"); setRaw(&g, y - 1, x + dx + 1, "G")
            setRaw(&g, y - 2, x + dx + 2, "G"); setRaw(&g, y, x + dx + 3, "G")
        }
    }

    private static func drawCloudPuffRaw(_ g: inout [[Character]], cx: Int, cy: Int, ch: Character) {
        plotRaw(&g, [(cy, cx - 2), (cy, cx - 1), (cy, cx), (cy, cx + 1), (cy, cx + 2), (cy - 1, cx - 1), (cy - 1, cx), (cy - 1, cx + 1)], ch)
    }

    private static func drawSoundArcsRaw(_ g: inout [[Character]], x: Int, y: Int, phase: Double, ch: Character) {
        let p = Int(phase * 4) % 4
        let d1 = 2 + p, d2 = 6 + p
        plotRaw(&g, [(y - 3, x + d1), (y - 1, x + d1 + 1), (y + 1, x + d1 + 1), (y + 3, x + d1)], ch)
        plotRaw(&g, [(y - 4, x + d2), (y - 2, x + d2 + 1), (y, x + d2 + 2), (y + 2, x + d2 + 1), (y + 4, x + d2)], ch)
    }

    private static func drawStarCloudRaw(_ g: inout [[Character]], cx: Double, cy: Double, scale s: Double, goldRim: Bool) {
        let puffs: [(Double, Double, Double)] = [(-6.5 * s, 1.3 * s, 4.0 * s), (0, -1.0 * s, 5.0 * s), (6.5 * s, 1.3 * s, 4.0 * s)]
        let rimCh: Character = goldRim ? "A" : "K"
        let fillCh: Character = goldRim ? "A" : "C"
        for (dx, dy, r) in puffs {
            let x = cx + dx, y = cy + dy
            let ir = Int(ceil(r + 1.0))
            let ix = Int(round(x)), iy = Int(round(y))
            for py in -ir...ir {
                for px in -ir...ir {
                    let d = hypot(Double(px), Double(py))
                    if d <= r {
                        setRaw(&g, iy + py, ix + px, (py < 0) ? "W" : fillCh)
                    } else if d <= r + 0.95 {
                        let rr = iy + py, cc = ix + px
                        if g.indices.contains(rr) && g[rr].indices.contains(cc) && (g[rr][cc] == "." || g[rr][cc] == "N") {
                            g[rr][cc] = rimCh
                        }
                    }
                }
            }
        }
    }

    private static func drawGlowingStarRaw(_ g: inout [[Character]], cx: Int, cy: Int, phase: Double) {
        let bright = sin(phase * 3.5) > 0
        setRaw(&g, cy, cx, "W")
        plotRaw(&g, [(cy - 1, cx), (cy + 1, cx), (cy, cx - 1), (cy, cx + 1)], bright ? "A" : "K")
        if bright {
            plotRaw(&g, [(cy - 2, cx), (cy + 2, cx), (cy, cx - 2), (cy, cx + 2)], "K")
        }
    }

    private static func drawShadedCircleRaw(_ g: inout [[Character]], cx: Double, cy: Double, r: Double, base: Character, hi: Character, shade: Character) {
        let ir = Int(ceil(r + 0.5))
        let icx = Int(round(cx)), icy = Int(round(cy))
        for dy in -ir...ir {
            for dx in -ir...ir where hypot(Double(dx), Double(dy)) <= r {
                let ch: Character = (Double(dy) < -r * 0.35 && Double(dx) < r * 0.35) ? hi : ((Double(dy) > r * 0.45) ? shade : base)
                setRaw(&g, icy + dy, icx + dx, ch)
            }
        }
    }

    private static func drawMistBank(_ g: inout [[Character]], cx: Double, cy: Double, rx: Double, ry: Double, ch: Character) {
        let minX = max(1, Int(floor(cx - rx))), maxX = min(cols - 2, Int(ceil(cx + rx)))
        let minY = max(1, Int(floor(cy - ry))), maxY = min(rows - 2, Int(ceil(cy + ry)))
        guard minX <= maxX && minY <= maxY else { return }
        for y in minY...maxY {
            for x in minX...maxX {
                let nx = (Double(x) - cx) / max(rx, 0.5), ny = (Double(y) - cy) / max(ry, 0.5)
                let d = nx * nx + ny * ny
                if d <= 1.0 && !(d > 0.78 && ((x + y) & 1) == 1) && g[y][x] == "." {
                    g[y][x] = ch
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
}

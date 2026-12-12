import AppKit
import Foundation

// MARK: - Unified Procedural Pet Posture & Motion Model (All 15 Non-Dragon Pets)

enum PetActionPosture: String, CaseIterable {
    case idle
    case roaming
    case signatureA   // 招牌动作 1（啃奶酪/刨蹄/伏地蓄势/啃萝卜/盘身昂首/扬蹄长嘶/嚼三叶草/吃香蕉/晨鸣/乖巧坐/嗅宝）
    case signatureB   // 招牌动作 2（立耳探风/悠闲反刍/虎啸山林/竖耳望月/吐信探路/低头吃草/云端欢跃/搭凉棚远眺/低头啄米/前趴邀玩/啃苹果）
    case signatureC   // 招牌动作 3（洗脸理须/仰首哞鸣/伸懒腰/洗耳朵/灵蛇游韵/甩鬃踏步/蓬松抖毛/翻跟头/振翅炫羽/叼骨头/打滚撒娇）
    case signatureD   // 招牌动作 4（踏星腾跃 / 御云飞姿：对标辰龙的优雅腾空、踏云、奔月、行空等动态仪态）
    case signatureE   // 招牌动作 5（星宿显圣 / 仰望星穹：二十八星宿星图共鸣与星轨光晕仪态）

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
            case .signatureB: return L("慢嚼青草香 ~", "Chewing grass ~")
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
            case .signatureA: return L("香甜大香蕉 ~", "Enjoying a banana ~")
            case .signatureB: return L("搭凉棚远眺 ~", "Scanning the horizon ~")
            case .signatureC: return L("翻个跟头玩 ~", "Playful handstand ~")
            case .signatureD: return L("筋斗腾云去！", "Riding Somersault Cloud!")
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
            case .signatureC: return L("叼着小骨头 ~", "Guarding my bone ~")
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

struct PetMotionState {
    var posture: PetActionPosture = .idle
    var speed: Double = 0.0
    var breathScale: Double = 1.0
}

// MARK: - Procedural 64x64 High-Precision Pixel-Art Engine for 11 Non-Dragon Chinese Zodiac Animals

enum ProceduralPetComposer {
    static let cols = 64
    static let rows = 64
    static let groundY: Double = 42.0 // Logical 48x48 baseline; mapped to raw 64x64 (~56.0)
    private static let scale: Double = 64.0 / 48.0

    @inline(__always) private static func sx(_ x: Double) -> Double { x * scale }
    @inline(__always) private static func sy(_ y: Double) -> Double { y * scale }
    @inline(__always) private static func si(_ v: Int) -> Int { Int(round(Double(v) * scale)) }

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

        // Effective posture resolves explicit states first, then autonomous signature postures
        let activePosture: PetActionPosture
        if f.walking {
            activePosture = .roaming
        } else if f.happy || f.typing || f.sleeping || f.scanning || f.cleaning || f.peekingEdge != nil {
            activePosture = .idle
        } else {
            activePosture = motion.posture
        }

        // Translucent backdrop atmospheric mist/cloud layer (species-specific "N" depth layer)
        renderBackdropAtmosphere(&g, theme: theme, flags: f, posture: activePosture, phase: phase)

        if activePosture == .signatureD && !f.sleeping {
            renderCelestialLeap(&g, theme: theme, phase: phase)
        } else if activePosture == .signatureE && !f.sleeping {
            renderStarMansionAscension(&g, theme: theme, phase: phase)
        } else {
            switch theme {
            case .zodiacRat:
                renderRat(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacOx:
                renderOx(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacTiger:
                renderTiger(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacRabbit:
                renderRabbit(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacSnake:
                renderSnake(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacHorse:
                renderHorse(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacGoat:
                renderGoat(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacMonkey:
                renderMonkey(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacRooster:
                renderRooster(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacDog:
                renderDog(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacPig:
                renderPig(&g, flags: f, posture: activePosture, phase: phase)
            case .zodiacDragon:
                break
            }
        }

        // Translucent foreground veil/wisp layer across lower body & feet (species-specific "F" depth layer)
        renderForegroundAtmosphere(&g, theme: theme, flags: f, posture: activePosture, phase: phase)

        // Edge-peeking curiosity glint & border grip polish
        if let edge = f.peekingEdge {
            applyEdgePeekOverlay(&g, edge: edge, look: f.peekLook, phase: phase)
        }

        // Species-themed skill VFX, typing overheat steam, happy hearts, sleep Zzz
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
        case .dragging, .stageExit, .stageEntrance:
            break
        }
        return f
    }

    // MARK: - 1. 子鼠 (Zodiac Rat) — 灵巧啃奶酪 · 立耳探风 · 洗脸理须

    private static func renderRat(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.42) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.2 : (f.peekLook == .down ? 2.2 : 0))
            : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            // Curled cozy mouse ball wrapped by pink tail next to a cheese wedge
            let b = sin(phase * 0.7) * 0.6
            drawCheese(&g, x: 37, y: 38, scale: 0.9)
            drawTube(&g, points: [(16, 40), (11, 41), (8, 37), (10, 32), (16, 30)], r: 0.85, fill: "P", hi: "W", outline: "O")
            drawShadedEllipse(&g, cx: 23, cy: 36.5 + b * 0.5, rx: 9.5, ry: 5.8, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 25, cy: 39.2 + b * 0.5, rx: 5.5, ry: 2.3, base: "W", hi: "W", shade: "M", outlined: false)
            // Big round ear & tucked head
            drawShadedCircle(&g, cx: 26, cy: 30.5 + b * 0.4, r: 3.6, base: "B", hi: "L", shade: "S")
            drawCircleFill(&g, cx: 26.4, cy: 30.8 + b * 0.4, r: 2.0, ch: "P")
            drawShadedEllipse(&g, cx: 31, cy: 35.8 + b * 0.4, rx: 4.8, ry: 3.4, base: "B", hi: "L", shade: "S")
            set(&g, Int(round(35.8 + b * 0.4)), 35, "P") // pink nose
            drawClosedEye(&g, cx: 31, cy: 35 + Int(round(b * 0.4)))
            return
        }

        let isUpright = (posture == .signatureA || posture == .signatureB || posture == .signatureC)
        if isUpright {
            // Upright sitting/standing mouse!
            let nibble = sin(phase * 3.8)
            let sway = sin(phase * 1.1) * 0.9
            let standTall = (posture == .signatureB)
            let bodyY = standTall ? 31.0 : 33.5

            // Curving pink tail behind
            var tailPts: [(Double, Double)] = []
            for i in 0...7 {
                let u = Double(i) / 7.0
                let tx = 19.0 - u * 12.0
                let ty = 39.5 - sin(u * .pi * 1.3 + phase * 1.4) * 3.2 - u * 4.5
                tailPts.append((tx, ty))
            }
            drawTube(&g, points: tailPts, r: 0.75, fill: "P", hi: "W", outline: "O")

            // Hind feet planted
            drawCapsule(&g, x0: 20, y0: 41, x1: 26, y1: 41.5, r: 1.3, fill: "P", hi: "W")
            // Pear-shaped upright torso
            drawShadedEllipse(&g, cx: 23, cy: bodyY + 2.5, rx: 6.2, ry: standTall ? 8.2 : 7.0, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 25.2, cy: bodyY + 3.2, rx: 3.4, ry: 5.2, base: "W", hi: "W", shade: "M", outlined: false)

            // Head
            let hx = 25.5 + (standTall ? sway * 0.6 : 0)
            let hy = (standTall ? 20.5 : 24.5) + (posture == .signatureA ? nibble * 0.6 : 0)
            // Far ear & near big round pink-lined ear
            let earWig = sin(phase * 2.6) * (standTall ? 1.1 : 0.4)
            drawShadedCircle(&g, cx: hx - 4.2, cy: hy - 4.5 - earWig * 0.5, r: 3.4, base: "S", hi: "B", shade: "S")
            drawCircleFill(&g, cx: hx - 3.8, cy: hy - 4.3 - earWig * 0.5, r: 1.8, ch: "P")
            drawShadedEllipse(&g, cx: hx + 1.5, cy: hy, rx: 6.2, ry: 4.3, base: "B", hi: "L", shade: "S")
            drawShadedCircle(&g, cx: hx - 1.6, cy: hy - 4.8 + earWig * 0.5, r: 3.8, base: "B", hi: "L", shade: "S")
            drawCircleFill(&g, cx: hx - 1.2, cy: hy - 4.6 + earWig * 0.5, r: 2.2, ch: "P")

            // Pointed snout & twitching pink nose + whiskers
            let noseX = Int(round(hx + 7.5))
            let noseY = Int(round(hy + 0.5 + (standTall ? sin(phase * 5.0) * 0.6 : 0)))
            set(&g, noseY, noseX, "P"); set(&g, noseY, noseX - 1, "P")
            drawWhiskers(&g, x: hx + 5.5, y: hy + 1.0, dir: 1, phase: phase)

            if posture == .signatureA {
                // Nibbling golden Swiss cheese!
                drawClosedEye(&g, cx: Int(round(hx + 2.5)), cy: Int(round(hy - 0.8)))
                drawCheese(&g, x: Int(round(hx + 7.0)), y: Int(round(hy + 5.5 + nibble * 0.7)), scale: 1.0)
                // Both tiny pink paws clutching the cheese
                drawCapsule(&g, x0: 25, y0: bodyY, x1: hx + 5.5, y1: hy + 5.0 + nibble * 0.6, r: 1.1, fill: "P", hi: "W")
                if Int(phase * 4) % 2 == 0 {
                    set(&g, Int(round(hy + 3.0)), Int(round(hx + 10.5)), "A")
                    set(&g, Int(round(hy + 7.5)), Int(round(hx + 11.5)), "W")
                }
            } else if posture == .signatureB {
                // Alert sniffing upright
                drawBrightEye(&g, cx: Int(round(hx + 2.5)), cy: Int(round(hy - 0.8)), blink: blink)
                drawCapsule(&g, x0: 25, y0: bodyY - 1, x1: 30, y1: bodyY + 1, r: 1.1, fill: "P", hi: "W")
                // Little scent sparkles in front of nose
                let sp = Int(phase * 3) % 3
                set(&g, noseY - 2 - sp, noseX + 3 + sp, "K")
                set(&g, noseY - 1, noseX + 5 - sp, "A")
            } else {
                // Grooming whiskers with both paws
                drawClosedEye(&g, cx: Int(round(hx + 2.5)), cy: Int(round(hy - 0.8)))
                let rub = sin(phase * 4.5) * 1.4
                drawCapsule(&g, x0: 25, y0: bodyY, x1: hx + 4.5, y1: hy + 1.5 + rub, r: 1.1, fill: "P", hi: "W")
                drawCapsule(&g, x0: 23, y0: bodyY + 1, x1: hx + 3.5, y1: hy + 2.5 - rub, r: 1.1, fill: "P", hi: "W")
            }
            return
        }

        // Standard sleek side-profile mouse (idle / walking / typing / happy / peeking / skill)
        let stride = f.walking ? phase * 3.8 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.4 : sin(phase * 1.3) * 0.5
        let cx = 22.0 + peekDx
        let cy = 34.5 - bob + peekDy * 0.4

        // Long sinuous curling pink tail
        var tailPts: [(Double, Double)] = []
        for i in 0...9 {
            let u = Double(i) / 9.0
            let tx = (cx - 8.0) - u * 11.0
            let wave = sin(phase * (f.walking ? 3.2 : 1.4) - u * 3.2) * (1.2 + u * 2.2)
            let ty = (cy + 2.5) - u * 6.5 + wave
            tailPts.append((tx, ty))
        }
        drawTube(&g, points: tailPts, r: 0.75, fill: "P", hi: "W", outline: "O")

        // Far legs
        let sA = f.walking ? sin(stride) * 2.5 : 0
        let sB = f.walking ? sin(stride + .pi) * 2.5 : 0
        drawCapsule(&g, x0: cx - 5, y0: cy + 3, x1: cx - 5 + sB, y1: groundY - max(0, sB * 0.5), r: 1.1, fill: "S", hi: "B")
        drawCapsule(&g, x0: cx + 5, y0: cy + 3, x1: cx + 5 + sA, y1: groundY - max(0, sA * 0.5), r: 1.1, fill: "S", hi: "B")

        // Arched sleek rodent torso
        drawShadedEllipse(&g, cx: cx, cy: cy, rx: 9.2, ry: 5.5, base: "B", hi: "L", shade: "S")
        drawShadedEllipse(&g, cx: cx + 1.0, cy: cy + 2.8, rx: 6.2, ry: 2.2, base: "W", hi: "W", shade: "M", outlined: false)

        // Near legs
        let tapY = (f.typing && f.typingRight) ? -2.2 : 0.0
        drawCapsule(&g, x0: cx - 4, y0: cy + 3.5, x1: cx - 4 + sA, y1: groundY - max(0, sA * 0.5), r: 1.2, fill: "P", hi: "W")
        drawCapsule(&g, x0: cx + 6, y0: cy + 3.5, x1: cx + 7.5 + sB, y1: groundY - max(0, sB * 0.5) + tapY, r: 1.2, fill: "P", hi: "W")

        // Head & big round pink-lined ears
        let hx = cx + 8.5
        let hy = cy - 1.5 + peekDy * 0.6
        let earBob = sin(phase * 2.2) * 0.5
        drawShadedCircle(&g, cx: hx - 2.8, cy: hy - 4.8 - earBob, r: 3.3, base: "S", hi: "B", shade: "S")
        drawCircleFill(&g, cx: hx - 2.4, cy: hy - 4.6 - earBob, r: 1.8, ch: "P")
        drawShadedEllipse(&g, cx: hx + 1.2, cy: hy, rx: 6.2, ry: 4.1, base: "B", hi: "L", shade: "S")
        drawShadedCircle(&g, cx: hx - 0.8, cy: hy - 5.0 + earBob, r: 3.8, base: "B", hi: "L", shade: "S")
        drawCircleFill(&g, cx: hx - 0.3, cy: hy - 4.8 + earBob, r: 2.3, ch: "P")

        // Pointed snout, pink nose, whiskers & bright eye
        set(&g, Int(round(hy + 0.5)), Int(round(hx + 7.5)), "P")
        set(&g, Int(round(hy + 0.5)), Int(round(hx + 6.8)), "P")
        drawWhiskers(&g, x: hx + 5.2, y: hy + 1.2, dir: 1, phase: phase)
        if f.happy {
            drawHappyEye(&g, cx: Int(round(hx + 2.5)), cy: Int(round(hy - 0.8)))
            drawCheese(&g, x: Int(round(hx + 9.0)), y: 39, scale: 0.9)
        } else {
            drawBrightEye(&g, cx: Int(round(hx + 2.5)), cy: Int(round(hy - 0.8)), blink: blink)
        }
    }

    // MARK: - 2. 丑牛 (Zodiac Ox) — 刨蹄蓄力 · 慢嚼青草 · 仰首哞鸣

    private static func renderOx(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.36) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.2 : (f.peekLook == .down ? 2.2 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.55) * 0.7
            drawGrassPatch(&g, x: 10, y: 42, width: 28)
            // Heavy contented resting bull
            drawShadedEllipse(&g, cx: 22, cy: 35.5 + b * 0.5, rx: 12.5, ry: 6.5, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 20, cy: 32.5 + b * 0.5, rx: 5.5, ry: 3.5, base: "S", hi: "B", shade: "S", outlined: false)
            // Curled tail
            drawTube(&g, points: [(10, 36), (7, 39), (10, 41)], r: 0.85, fill: "S", hi: "B", outline: "O")
            // Head resting
            drawOxHead(&g, hx: 34, hy: 33.5 + b * 0.4, tilt: 0.15, phase: phase, blink: true, happy: false, bellowing: false, chewing: false)
            return
        }

        let stride = f.walking ? phase * 2.1 : phase * 0.8
        let bob = f.walking ? abs(sin(stride)) * 1.1 : sin(phase * 0.9) * 0.5
        let isPawing = (posture == .signatureA)
        let isChewing = (posture == .signatureB)
        let isBellow = (posture == .signatureC || f.cleaning)

        let cx = 21.5 + peekDx
        let cy = 29.0 - bob + (isPawing ? 1.2 : 0)

        // Swishing tufted tail
        let tailSway = sin(phase * (isPawing ? 3.4 : 1.5)) * 2.8
        drawTube(&g, points: [(cx - 10.5, cy - 1.5), (cx - 13.5, cy + 2.5), (cx - 14.2 + tailSway, cy + 7.5)], r: 0.85, fill: "S", hi: "B", outline: "O")
        drawShadedCircle(&g, cx: cx - 14.4 + tailSway, cy: cy + 8.8, r: 1.7, base: "S", hi: "B", shade: "O")

        // Sturdy far legs
        let sA = f.walking ? sin(stride) * 2.8 : 0
        let sB = f.walking ? sin(stride + .pi) * 2.8 : 0
        drawLimb(&g, x0: cx - 7, y0: cy + 4, x1: cx - 7.5 + sB * 0.5, y1: cy + 8.5, x2: cx - 7.5 + sB, y2: groundY, rUpper: 2.1, rLower: 1.5, body: "S", hi: "B", foot: "O")
        drawLimb(&g, x0: cx + 6, y0: cy + 4, x1: cx + 6.5 + sA * 0.5, y1: cy + 8.5, x2: cx + 6.5 + sA, y2: groundY, rUpper: 2.2, rLower: 1.5, body: "S", hi: "B", foot: "O")

        // Massive broad-shouldered bull torso with muscular hump & dark saddle patch
        drawShadedEllipse(&g, cx: cx, cy: cy, rx: 11.2, ry: 7.0, base: "B", hi: "L", shade: "S")
        drawShadedEllipse(&g, cx: cx + 4.5, cy: cy - 3.2, rx: 6.2, ry: 5.0, base: "B", hi: "L", shade: "S", outlined: false) // shoulder hump
        drawShadedEllipse(&g, cx: cx - 1.5, cy: cy - 1.5, rx: 5.0, ry: 3.6, base: "S", hi: "B", shade: "S", outlined: false)
        drawShadedEllipse(&g, cx: cx + 1.0, cy: cy + 4.5, rx: 7.2, ry: 2.2, base: "W", hi: "W", shade: "M", outlined: false)

        // Sturdy near legs (with pawing animation in signatureA!)
        drawLimb(&g, x0: cx - 5.5, y0: cy + 4.5, x1: cx - 6 + sA * 0.5, y1: cy + 9, x2: cx - 6 + sA, y2: groundY, rUpper: 2.2, rLower: 1.6, body: "B", hi: "L", foot: "O")
        if isPawing {
            let scrape = sin(phase * 4.2)
            let pawX = cx + 8.0 + scrape * 3.2
            let pawY = groundY - max(0, scrape) * 3.0
            drawLimb(&g, x0: cx + 7.5, y0: cy + 4.0, x1: cx + 9.5, y1: cy + 8.0, x2: pawX, y2: pawY, rUpper: 2.2, rLower: 1.6, body: "B", hi: "L", foot: "O")
            // Dust puffs kicked back!
            if scrape < 0 {
                drawCloudPuff(&g, cx: Int(round(cx + 4.0)), cy: Int(groundY) - 1, ch: "M")
                set(&g, Int(groundY) - 3, Int(round(cx + 2.0)), "C")
            }
        } else {
            let tapY = (f.typing && f.typingRight) ? -2.0 : 0.0
            drawLimb(&g, x0: cx + 7.5, y0: cy + 4.5, x1: cx + 8.0 + sB * 0.5, y1: cy + 9.0 + tapY * 0.4, x2: cx + 8.2 + sB, y2: groundY + tapY, rUpper: 2.2, rLower: 1.6, body: "B", hi: "L", foot: "O")
        }

        // Sculpted horned bull head
        let headX = cx + 12.0
        let headY = cy - 2.5 + (isPawing ? 3.5 : (isBellow ? -2.5 : 0)) + peekDy * 0.7
        let headTilt = isPawing ? 0.35 : (isBellow ? -0.32 : 0.0)
        drawOxHead(&g, hx: headX, hy: headY, tilt: headTilt, phase: phase, blink: blink, happy: f.happy, bellowing: isBellow, chewing: isChewing)

        // Snort steam when pawing
        if isPawing && Int(phase * 3) % 2 == 0 {
            drawCloudPuff(&g, cx: Int(round(headX + 8.5)), cy: Int(round(headY + 4.0)), ch: "C")
        }
        // Sound wave arcs when bellowing
        if isBellow {
            drawSoundArcs(&g, x: Int(round(headX + 8.5)), y: Int(round(headY - 1.0)), phase: phase, ch: "A")
        }
    }

    private static func drawOxHead(
        _ g: inout [[Character]],
        hx: Double, hy: Double, tilt: Double, phase: Double,
        blink: Bool, happy: Bool, bellowing: Bool, chewing: Bool
    ) {
        // Sweeping curved ivory-gold horns (far & near)
        drawTube(&g, points: [(hx - 1.5, hy - 4.0), (hx - 2.8, hy - 7.8), (hx - 0.5, hy - 10.2)], r: 1.05, fill: "A", hi: "W", outline: "O")
        drawTube(&g, points: [(hx + 2.5, hy - 3.8), (hx + 4.5, hy - 7.5), (hx + 3.2, hy - 10.0)], r: 1.1, fill: "A", hi: "W", outline: "O")

        // Ears
        drawShadedEllipse(&g, cx: hx - 3.8, cy: hy - 1.8, rx: 2.4, ry: 1.4, base: "S", hi: "B", shade: "S")

        // Broad square bull cranium + soft pink muzzle
        drawShadedEllipse(&g, cx: hx, cy: hy, rx: 5.5, ry: 4.8, base: "B", hi: "L", shade: "S")
        let chewDy = chewing ? sin(phase * 3.5) * 0.7 : 0
        drawShadedEllipse(&g, cx: hx + 4.2, cy: hy + 2.2 + tilt * 3.0 + chewDy, rx: 3.4, ry: 2.8, base: "P", hi: "W", shade: "P")
        // Nostrils & golden nose ring!
        let nx = Int(round(hx + 5.5)), ny = Int(round(hy + 1.8 + tilt * 3.0 + chewDy))
        set(&g, ny, nx - 1, "O"); set(&g, ny, nx + 1, "O")
        plot(&g, [(ny + 2, nx - 1), (ny + 3, nx), (ny + 2, nx + 1)], "A") // gold nose ring

        if chewing {
            // Green grass sprig in mouth
            plot(&g, [(ny + 2, nx + 2), (ny + 1, nx + 3), (ny + 1, nx + 4), (ny, nx + 5)], "G")
        } else if bellowing {
            set(&g, ny + 2, nx, "R")
        }

        if happy {
            drawHappyEye(&g, cx: Int(round(hx + 1.5)), cy: Int(round(hy - 1.2)))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(hx + 1.5)), cy: Int(round(hy - 1.2)))
        } else {
            drawBrightEye(&g, cx: Int(round(hx + 1.5)), cy: Int(round(hy - 1.2)), blink: false)
        }
    }

    // MARK: - 3. 寅虎 (Zodiac Tiger) — 伏地蓄势 · 虎啸山林 · 舒展筋骨

    private static func renderTiger(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.39) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.2 : (f.peekLook == .down ? 2.2 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.6
            // Peaceful curled big cat
            drawTube(&g, points: [(11, 38), (7, 35), (8, 30), (12, 29)], r: 1.25, fill: "B", hi: "L", outline: "O", stripeEvery: 2, stripeCh: "S")
            drawShadedEllipse(&g, cx: 22, cy: 36.2 + b * 0.5, rx: 11.0, ry: 5.5, base: "B", hi: "L", shade: "B")
            drawTigerStripes(&g, cx: 22, cy: 34.5 + b * 0.5, spanX: 8, height: 4)
            drawShadedEllipse(&g, cx: 23, cy: 39.2 + b * 0.5, rx: 7.5, ry: 2.0, base: "W", hi: "W", shade: "M", outlined: false)
            drawTigerHead(&g, hx: 33.5, hy: 34.5 + b * 0.4, phase: phase, blink: true, happy: false, roaring: false)
            // Front paw tucked under chin
            drawCapsule(&g, x0: 32, y0: 40, x1: 37, y1: 41, r: 1.4, fill: "W", hi: "W")
            return
        }

        let isCrouch = (posture == .signatureA)
        let isRoar = (posture == .signatureB || f.cleaning)
        let isStretch = (posture == .signatureC)

        let stride = f.walking ? phase * 2.8 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.3 : sin(phase * 1.0) * 0.5
        let cx = 21.5 + peekDx
        let cy = (isCrouch ? 33.5 : (isStretch ? 32.5 : 30.5)) - bob

        // Expressive striped tiger tail
        var tailPts: [(Double, Double)] = []
        for i in 0...8 {
            let u = Double(i) / 8.0
            let wave = sin(phase * (isCrouch ? 3.5 : 1.5) - u * 3.0) * (1.2 + u * 2.4)
            let tx = (cx - 9.5) - u * 8.0
            let ty = (cy - 1.0) - sin(u * .pi * 0.9) * (isStretch ? 12.0 : 9.5) + wave
            tailPts.append((tx, ty))
        }
        drawTube(&g, points: tailPts, r: 1.25, fill: "B", hi: "L", outline: "O", stripeEvery: 2, stripeCh: "S")

        // Articulated far legs
        let sA = f.walking ? sin(stride) * 3.6 : 0
        let sB = f.walking ? sin(stride + .pi) * 3.6 : 0
        drawLimb(&g, x0: cx - 7, y0: cy + 3, x1: cx - 8.5 + sB * 0.5, y1: cy + 7.5, x2: cx - 7.5 + sB, y2: groundY, rUpper: 1.9, rLower: 1.4, body: "S", hi: "B", foot: "W")
        if isRoar {
            // Reared slightly
            drawLimb(&g, x0: cx + 6, y0: cy + 1, x1: cx + 10, y1: cy + 3, x2: cx + 12.5, y2: cy + 6.5, rUpper: 1.9, rLower: 1.4, body: "S", hi: "B", foot: "W")
        } else {
            let frontX = isStretch ? cx + 12.5 : (cx + 6.5 + sA)
            drawLimb(&g, x0: cx + 6, y0: cy + 3, x1: cx + 7.5 + sA * 0.4, y1: cy + 7.5, x2: frontX, y2: groundY, rUpper: 1.9, rLower: 1.4, body: "S", hi: "B", foot: "W")
        }

        // Sleek muscular striped feline torso
        if isStretch {
            // Arched high-rump stretch!
            drawTube(&g, points: [(cx - 8, cy - 3.5), (cx - 2, cy - 1.0), (cx + 5, cy + 3.5), (cx + 10, cy + 4.5)], r: 4.5, fill: "B", hi: "L", outline: "O")
            drawTigerStripes(&g, cx: cx - 1, cy: cy - 1.5, spanX: 7, height: 4)
        } else if isCrouch {
            // Haunches high, front shoulders dropped low!
            drawTube(&g, points: [(cx - 8, cy - 3.5), (cx - 1, cy - 1.0), (cx + 6, cy + 2.5)], r: 4.8, fill: "B", hi: "L", outline: "O")
            drawTigerStripes(&g, cx: cx - 1, cy: cy - 2.0, spanX: 7, height: 4)
        } else {
            drawShadedEllipse(&g, cx: cx, cy: cy, rx: 10.2, ry: 5.4, base: "B", hi: "L", shade: "B")
            drawTigerStripes(&g, cx: cx, cy: cy - 2.2, spanX: 8, height: 4)
            drawShadedEllipse(&g, cx: cx + 1.0, cy: cy + 3.4, rx: 7.0, ry: 2.0, base: "W", hi: "W", shade: "M", outlined: false)
        }

        // Articulated near legs
        drawLimb(&g, x0: cx - 5.5, y0: cy + 3.5, x1: cx - 7 + sA * 0.5, y1: cy + 8, x2: cx - 6 + sA, y2: groundY, rUpper: 2.0, rLower: 1.5, body: "B", hi: "L", foot: "W")
        if isRoar {
            let pawLift = sin(phase * 3.0) * 1.5
            drawLimb(&g, x0: cx + 7.5, y0: cy + 1.5, x1: cx + 11.5, y1: cy + 3.5 - pawLift, x2: cx + 14.5, y2: cy + 5.5 - pawLift, rUpper: 2.0, rLower: 1.5, body: "B", hi: "L", foot: "W")
        } else if isStretch {
            drawLimb(&g, x0: cx + 7.5, y0: cy + 4.5, x1: cx + 12.0, y1: groundY - 1.5, x2: cx + 16.5, y2: groundY, rUpper: 1.9, rLower: 1.4, body: "B", hi: "L", foot: "W")
        } else {
            let tapY = (f.typing && f.typingRight) ? -2.5 : 0.0
            drawLimb(&g, x0: cx + 7.5, y0: cy + 3.5, x1: cx + 8.5 + sB * 0.5, y1: cy + 8.0 + tapY * 0.4, x2: cx + 8.2 + sB, y2: groundY + tapY, rUpper: 2.0, rLower: 1.5, body: "B", hi: "L", foot: "W")
        }

        // Noble Tiger Head with "王" forehead stripes & cheek ruffs
        let hx = cx + 11.2
        let hy = (isCrouch ? cy + 1.0 : (isRoar ? cy - 5.5 : (isStretch ? cy + 2.5 : cy - 3.8))) + peekDy * 0.7
        drawTigerHead(&g, hx: hx, hy: hy, phase: phase, blink: blink, happy: f.happy, roaring: isRoar)

        if isRoar {
            drawSoundArcs(&g, x: Int(round(hx + 7.5)), y: Int(round(hy + 1.0)), phase: phase, ch: "A")
        }
    }

    private static func drawTigerStripes(_ g: inout [[Character]], cx: Double, cy: Double, spanX: Int, height: Int) {
        let baseX = Int(round(sx(cx)))
        let baseY = Int(round(sy(cy)))
        let spanR = si(spanX)
        let hR = max(3, si(height))
        for offset in stride(from: -spanR + 3, through: spanR - 3, by: 4) {
            for dy in 0..<hR {
                let r = baseY + dy
                let c = baseX + offset - (dy / 2)
                for dc in 0...1 {
                    let cc = c + dc
                    if g.indices.contains(r) && g[r].indices.contains(cc) && (g[r][cc] == "B" || g[r][cc] == "L") {
                        g[r][cc] = "S"
                    }
                }
            }
        }
    }

    private static func drawTigerHead(_ g: inout [[Character]], hx: Double, hy: Double, phase: Double, blink: Bool, happy: Bool, roaring: Bool) {
        // Rounded tiger ears
        drawShadedCircle(&g, cx: hx - 3.5, cy: hy - 4.5, r: 2.2, base: "S", hi: "B", shade: "S")
        drawShadedCircle(&g, cx: hx + 2.5, cy: hy - 4.5, r: 2.2, base: "B", hi: "L", shade: "S")
        set(&g, Int(round(hy - 4.5)), Int(round(hx + 2.5)), "P")

        // Broad feline head + white cheek ruffs
        drawShadedEllipse(&g, cx: hx, cy: hy, rx: 5.5, ry: 4.8, base: "B", hi: "L", shade: "B")
        drawShadedEllipse(&g, cx: hx - 1.5, cy: hy + 2.0, rx: 3.4, ry: 2.2, base: "W", hi: "W", shade: "M", outlined: false)
        drawShadedEllipse(&g, cx: hx + 3.8, cy: hy + 1.4, rx: 2.8, ry: 2.2, base: "W", hi: "W", shade: "M", outlined: false)

        // Iconic forehead "王" mark!
        let fx = Int(round(hx + 0.5)), fy = Int(round(hy - 3.0))
        plot(&g, [(fy - 1, fx - 1), (fy - 1, fx), (fy - 1, fx + 1), (fy, fx), (fy + 1, fx - 1), (fy + 1, fx), (fy + 1, fx + 1)], "S")

        // Nose & mouth / roar fangs
        set(&g, Int(round(hy + 0.8)), Int(round(hx + 5.8)), "P")
        if roaring {
            plot(&g, [(Int(round(hy + 2.5)), Int(round(hx + 4.5))), (Int(round(hy + 2.5)), Int(round(hx + 5.5))), (Int(round(hy + 3.5)), Int(round(hx + 4.5)))], "R")
            set(&g, Int(round(hy + 2.0)), Int(round(hx + 5.5)), "W") // fang
        }
        drawWhiskers(&g, x: hx + 4.0, y: hy + 2.0, dir: 1, phase: phase)

        if happy {
            drawHappyEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else {
            drawBrightEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)), blink: false)
        }
    }

    // MARK: - 4. 卯兔 (Zodiac Rabbit) — 嘎嘣啃萝卜 · 竖耳望月 · 洗长耳朵

    private static func renderRabbit(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.44) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.2 : (f.peekLook == .down ? 2.2 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.65) * 0.5
            // Cozy bunny loaf with long ears folded back + little carrot
            drawCarrot(&g, x: 37, y: 38)
            drawShadedCircle(&g, cx: 11.5, cy: 36.5 + b * 0.4, r: 3.0, base: "W", hi: "W", shade: "M") // cotton tail
            drawShadedEllipse(&g, cx: 22.5, cy: 36.2 + b * 0.5, rx: 9.8, ry: 5.8, base: "B", hi: "W", shade: "M")
            // Folded long ear lying neatly on back
            drawTube(&g, points: [(27, 32 + b * 0.4), (21, 31 + b * 0.4), (15, 32 + b * 0.4)], r: 1.7, fill: "B", hi: "W", outline: "O")
            drawTube(&g, points: [(25, 32 + b * 0.4), (18, 32 + b * 0.4)], r: 0.7, fill: "P", hi: "P", outline: "P")
            drawShadedEllipse(&g, cx: 31, cy: 35.0 + b * 0.4, rx: 4.8, ry: 4.0, base: "B", hi: "W", shade: "M")
            set(&g, Int(round(35.0 + b * 0.4)), 35, "P")
            drawClosedEye(&g, cx: 31, cy: 34 + Int(round(b * 0.4)))
            return
        }

        let isUpright = (posture == .signatureA || posture == .signatureB || posture == .signatureC)
        if isUpright {
            let nibble = sin(phase * 4.2)
            let bodyY = (posture == .signatureB) ? 31.5 : 33.0
            // Cotton puff tail
            drawShadedCircle(&g, cx: 15.5, cy: 37.5, r: 3.1, base: "W", hi: "W", shade: "M")
            // Big hind feet planted
            drawCapsule(&g, x0: 19, y0: 41, x1: 27, y1: 41.2, r: 1.6, fill: "B", hi: "W")
            // Upright pear torso
            drawShadedEllipse(&g, cx: 22.5, cy: bodyY + 2.0, rx: 6.5, ry: 7.8, base: "B", hi: "W", shade: "M")
            drawShadedEllipse(&g, cx: 25.2, cy: bodyY + 2.5, rx: 3.5, ry: 5.5, base: "W", hi: "W", shade: "W", outlined: false)

            let hx = 24.5
            let hy = bodyY - 7.5 + (posture == .signatureA ? nibble * 0.6 : 0)

            // Long expressive ears!
            let earWave = sin(phase * 1.8) * 1.0
            if posture == .signatureC {
                // Pulling near ear down to groom it!
                drawRabbitEar(&g, x0: hx - 2.2, y0: hy - 3.5, x1: hx - 4.5, y1: hy - 12.5 + earWave)
                drawRabbitEar(&g, x0: hx + 1.0, y0: hy - 2.5, x1: hx + 6.5, y1: hy + 2.5 + sin(phase * 4.0) * 1.2)
            } else if posture == .signatureB {
                // One tall straight ear, one playfully tilted ear + crescent sparkle
                drawRabbitEar(&g, x0: hx - 2.0, y0: hy - 3.8, x1: hx - 2.5, y1: hy - 14.5)
                drawRabbitEar(&g, x0: hx + 1.2, y0: hy - 3.5, x1: hx + 5.5, y1: hy - 11.5 + earWave)
                // Crescent moon sparkle!
                let glow = Int(phase * 2) % 2 == 0
                plot(&g, [(10, 36), (11, 35), (12, 35), (13, 36), (11, 36)], "A")
                if glow { set(&g, 11, 38, "W") }
            } else {
                // Happy ears bobbing while eating carrot
                drawRabbitEar(&g, x0: hx - 2.2, y0: hy - 3.5, x1: hx - 5.5, y1: hy - 12.0 + nibble * 0.8)
                drawRabbitEar(&g, x0: hx + 0.8, y0: hy - 3.5, x1: hx - 0.5, y1: hy - 13.0 - nibble * 0.6)
            }

            // Soft round bunny head
            drawShadedEllipse(&g, cx: hx + 0.5, cy: hy, rx: 5.5, ry: 4.5, base: "B", hi: "W", shade: "M")
            set(&g, Int(round(hy + 0.5)), Int(round(hx + 5.8)), "P") // pink nose
            set(&g, Int(round(hy + 1.2)), Int(round(hx + 3.2)), "P") // blush

            if posture == .signatureA {
                drawHappyEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
                drawCarrot(&g, x: Int(round(hx + 6.8)), y: Int(round(hy + 4.5 + nibble * 0.7)))
                drawCapsule(&g, x0: 25, y0: bodyY - 1, x1: hx + 5.5, y1: hy + 4.5 + nibble * 0.7, r: 1.3, fill: "B", hi: "W")
            } else if posture == .signatureC {
                drawClosedEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
                let rub = sin(phase * 4.5) * 1.2
                drawCapsule(&g, x0: 25, y0: bodyY - 1, x1: hx + 5.5, y1: hy + 2.0 + rub, r: 1.3, fill: "B", hi: "W")
            } else {
                drawRubyEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)), blink: blink)
                drawCapsule(&g, x0: 25, y0: bodyY - 1, x1: 29.5, y1: bodyY + 1.5, r: 1.3, fill: "B", hi: "W")
            }
            return
        }

        // Standard bunny: true parabolic airborne hop when walking!
        let hopPhase = f.walking ? phase * 3.2 : phase * 1.1
        let hopSin = sin(hopPhase)
        let airLift = f.walking ? max(0.0, hopSin) * 7.5 : 0.0
        let crouchSquash = (f.walking && hopSin < 0) ? 1.2 : 0.0
        let cx = 22.0 + peekDx
        let cy = 34.0 - airLift + crouchSquash + peekDy * 0.4

        // Fluffy cotton tail
        drawShadedCircle(&g, cx: cx - 9.2, cy: cy + 1.5, r: 3.1, base: "W", hi: "W", shade: "M")

        // Strong hind haunch & foot (extends backward mid-hop!)
        let kickBack = f.walking ? max(0.0, hopSin) * 5.0 : 0.0
        drawShadedEllipse(&g, cx: cx - 3.5, cy: cy + 2.2, rx: 5.5, ry: 4.5, base: "B", hi: "W", shade: "M")
        drawCapsule(&g, x0: cx - 4.0, y0: cy + 5.5, x1: cx - 1.0 - kickBack, y1: min(groundY, cy + 7.5), r: 1.6, fill: "B", hi: "W")

        // Soft rounded torso
        drawShadedEllipse(&g, cx: cx + 1.0, cy: cy, rx: 8.5, ry: 5.8 - crouchSquash * 0.4, base: "B", hi: "W", shade: "M")

        // Front paws (reach forward mid-hop, or tap when typing)
        let frontReach = f.walking ? max(0.0, hopSin) * 4.5 : 0.0
        let tapY = (f.typing && f.typingRight) ? -2.2 : 0.0
        drawCapsule(&g, x0: cx + 6.5, y0: cy + 3.0, x1: cx + 8.0 + frontReach, y1: min(groundY, cy + 7.5) + tapY, r: 1.4, fill: "B", hi: "W")

        // Head & long hinged ears (sweep back gracefully mid-hop!)
        let hx = cx + 7.5
        let hy = cy - 4.5 + peekDy * 0.6
        let earSweep = f.walking ? max(0.0, hopSin) * 5.5 : sin(phase * 1.4) * 1.2
        drawRabbitEar(&g, x0: hx - 2.2, y0: hy - 3.2, x1: hx - 6.0 - earSweep, y1: hy - 12.5 + earSweep * 0.5)
        drawRabbitEar(&g, x0: hx + 0.6, y0: hy - 3.4, x1: hx - 2.5 - earSweep, y1: hy - 13.5 + earSweep * 0.5)

        drawShadedEllipse(&g, cx: hx + 0.8, cy: hy, rx: 5.5, ry: 4.4, base: "B", hi: "W", shade: "M")
        set(&g, Int(round(hy + 0.5)), Int(round(hx + 6.0)), "P")
        set(&g, Int(round(hy + 1.2)), Int(round(hx + 3.4)), "P")
        if f.happy {
            drawHappyEye(&g, cx: Int(round(hx + 2.5)), cy: Int(round(hy - 0.8)))
            drawCarrot(&g, x: Int(round(hx + 8.0)), y: 38)
        } else {
            drawRubyEye(&g, cx: Int(round(hx + 2.5)), cy: Int(round(hy - 0.8)), blink: blink)
        }
    }

    private static func drawRabbitEar(_ g: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double) {
        drawTube(&g, points: [(x0, y0), ((x0 + x1) * 0.5, (y0 + y1) * 0.5), (x1, y1)], r: 1.7, fill: "B", hi: "W", outline: "O")
        drawTube(&g, points: [(x0 + (x1 - x0) * 0.25, y0 + (y1 - y0) * 0.25), (x0 + (x1 - x0) * 0.78, y0 + (y1 - y0) * 0.78)], r: 0.65, fill: "P", hi: "P", outline: "P")
    }

    private static func drawRubyEye(_ g: inout [[Character]], cx: Int, cy: Int, blink: Bool) {
        if blink {
            drawClosedEye(&g, cx: cx, cy: cy)
            return
        }
        let rx = si(cx), ry = si(cy)
        for dy in 0...2 {
            for dx in 0...2 {
                setRaw(&g, ry + dy, rx + dx, "E")
            }
        }
        setRaw(&g, ry, rx + 2, "W")
    }

    // MARK: - 5. 巳蛇 (Zodiac Snake) — 真多节点灵蛇 · 盘身昂首 · 吐信探路 · 翠鳞游韵

    private static func renderSnake(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.38) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.8 : (f.peekLook == .down ? 2.8 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.0 : 0

        if f.sleeping {
            // Serene tight multi-ring spiral coil
            let b = sin(phase * 0.6) * 0.4
            var pts: [(Double, Double, Double)] = []
            for i in 0..<36 {
                let t = Double(i) / 35.0
                let ang = t * .pi * 3.4 + 0.4
                let rx = 13.5 - t * 8.5
                let ry = 5.5 - t * 3.0
                let x = 24.0 + cos(ang) * rx
                let y = 37.5 + sin(ang) * ry - t * 3.5 + b
                let r = 1.1 + sin(min(1.0, t * 1.3) * .pi * 0.7) * 1.9
                pts.append((x, y, r))
            }
            drawSerpentSpine(&g, nodes: pts, phase: phase)
            let head = pts.last!
            drawSnakeHead(&g, hx: head.0 + 1.5, hy: head.1, phase: phase, blink: true, happy: false, tongueOut: false, flaredHood: false)
            return
        }

        let isCoiledHood = (posture == .signatureA || f.cleaning)
        let isTasteAir = (posture == .signatureB)
        let isSway = (posture == .signatureC)

        var nodes: [(Double, Double, Double)] = []
        let count = 34
        if isCoiledHood {
            // Classic coiled cobra/jade serpent rising high with flared neck hood!
            let sway = sin(phase * 1.4) * 1.8
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let x: Double
                let y: Double
                if t < 0.58 {
                    let u = t / 0.58
                    let ang = u * .pi * 2.15 + 0.3
                    x = 23.0 + cos(ang) * (12.5 - u * 4.5)
                    y = 39.5 + sin(ang) * (3.5 - u * 1.0) - u * 4.0
                } else {
                    let u = (t - 0.58) / 0.42
                    x = 27.0 + sin(u * .pi * 0.9) * 3.2 + sway * u
                    y = 35.0 - u * 18.5
                }
                let r = 1.0 + sin(min(1.0, t * 1.25) * .pi * 0.75) * 1.9
                nodes.append((x, y, r))
            }
        } else {
            // Sinuous horizontal slithering S-wave!
            let waveSpeed = f.walking ? phase * 3.4 : (isSway ? phase * 2.2 : phase * 1.3)
            let amp = f.walking ? 3.2 : (isSway ? 3.8 : 2.1)
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let x = 7.5 + peekDx + t * 27.5
                let baseWave = sin(t * .pi * 2.6 - waveSpeed) * amp * (1.0 - t * 0.35)
                let neckLift: Double
                if t > 0.72 {
                    let u = (t - 0.72) / 0.28
                    neckLift = pow(u, 1.3) * (isTasteAir ? 15.0 : 11.5)
                } else {
                    neckLift = 0
                }
                let y = 38.5 + baseWave - neckLift + (t > 0.72 ? peekDy : 0)
                let r = 0.95 + sin(min(1.0, t * 1.25) * .pi * 0.75) * 1.95
                nodes.append((x, y, r))
            }
        }

        drawSerpentSpine(&g, nodes: nodes, phase: phase)
        let head = nodes.last!
        let tongueOut = isTasteAir || f.typing || (sin(phase * 2.2) > 0.35)
        drawSnakeHead(
            &g,
            hx: head.0 + 1.5,
            hy: head.1,
            phase: phase,
            blink: blink,
            happy: f.happy,
            tongueOut: tongueOut,
            flaredHood: isCoiledHood
        )

        if isTasteAir && tongueOut {
            let sp = Int(phase * 4) % 2
            set(&g, Int(round(head.1)) - 2, Int(round(head.0 + 9.0 + Double(sp))), "K")
            set(&g, Int(round(head.1)) + 2, Int(round(head.0 + 10.0 - Double(sp))), "A")
        }
    }

    private static func drawSerpentSpine(_ g: inout [[Character]], nodes: [(Double, Double, Double)], phase: Double) {
        // Crisp 1px 64x64 outline pass
        for (x, y, r) in nodes {
            let rS = r * scale
            let ro = Int(ceil(rS + 1.0))
            let cx = Int(round(sx(x))), cy = Int(round(sy(y)))
            for dy in -ro...ro {
                for dx in -ro...ro where hypot(Double(dx), Double(dy)) <= rS + 0.95 {
                    setRaw(&g, cy + dy, cx + dx, "O")
                }
            }
        }
        // Refined 64x64 jade diamond scales + ribbed golden ventral belly pass
        for (idx, (x, y, r)) in nodes.enumerated() {
            let rS = r * scale
            let ri = Int(ceil(rS))
            let cx = Int(round(sx(x))), cy = Int(round(sy(y)))
            for dy in -ri...ri {
                for dx in -ri...ri where hypot(Double(dx), Double(dy)) <= rS - 0.05 {
                    let ch: Character
                    if Double(dy) >= rS * 0.35 {
                        ch = (idx % 3 == 0) ? "A" : "W" // ribbed yellow belly
                    } else if Double(dy) <= -rS * 0.42 && (idx + dx) % 2 == 0 {
                        ch = "L" // jade dorsal highlight
                    } else if (idx + dx + dy) % 4 == 0 && (dy % 2 == 0) {
                        ch = "S" // crisp diamond scale pattern
                    } else {
                        ch = "B"
                    }
                    setRaw(&g, cy + dy, cx + dx, ch)
                }
            }
        }
    }

    private static func drawSnakeHead(
        _ g: inout [[Character]],
        hx: Double, hy: Double, phase: Double,
        blink: Bool, happy: Bool, tongueOut: Bool, flaredHood: Bool
    ) {
        if flaredHood {
            // Elegant jade cobra hood flare behind neck
            drawShadedEllipse(&g, cx: hx - 2.5, cy: hy + 3.2, rx: 4.5, ry: 4.0, base: "S", hi: "B", shade: "S")
            drawShadedEllipse(&g, cx: hx - 1.5, cy: hy + 3.2, rx: 2.2, ry: 2.8, base: "W", hi: "A", shade: "W", outlined: false)
        }
        // Sleek sculpted diamond serpent head
        drawShadedEllipse(&g, cx: hx + 1.0, cy: hy, rx: 4.8, ry: 3.1, base: "B", hi: "L", shade: "S")
        drawShadedEllipse(&g, cx: hx + 1.8, cy: hy + 1.6, rx: 3.2, ry: 1.2, base: "W", hi: "W", shade: "W", outlined: false)
        // Golden brow crest
        set(&g, Int(round(hy - 2.2)), Int(round(hx + 1.0)), "A")
        set(&g, Int(round(hy - 2.2)), Int(round(hx + 2.0)), "A")

        if happy {
            drawHappyEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else {
            plot(&g, [(Int(round(hy - 1.0)), Int(round(hx + 2.0))), (Int(round(hy - 1.0)), Int(round(hx + 3.0)))], "A")
            set(&g, Int(round(hy - 1.0)), Int(round(hx + 3.0)), "E")
        }

        // Flicking red forked tongue!
        if tongueOut {
            let flick = Int(round(sin(phase * 8.0) * 0.8))
            let tx = Int(round(hx + 6.0)), ty = Int(round(hy + 0.5))
            plot(&g, [(ty, tx), (ty, tx + 1), (ty - 1 + flick, tx + 2), (ty + 1 + flick, tx + 2)], "R")
        }
    }

    // MARK: - 6. 午马 (Zodiac Horse) — 扬蹄长嘶 · 悠然啃草 · 哒哒踏风

    private static func renderHorse(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.37) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.5 : (f.peekLook == .down ? 2.5 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.55) * 0.5
            drawGrassPatch(&g, x: 10, y: 42, width: 28)
            drawTube(&g, points: [(12, 36), (8, 39), (6, 41)], r: 1.5, fill: "S", hi: "S", outline: "O")
            drawShadedEllipse(&g, cx: 22, cy: 36.0 + b * 0.4, rx: 10.5, ry: 5.5, base: "B", hi: "L", shade: "S")
            // Folded neck & resting head
            drawTube(&g, points: [(30, 34 + b * 0.4), (33, 30 + b * 0.4)], r: 2.8, fill: "B", hi: "L", outline: "O")
            drawHorseHead(&g, hx: 35.5, hy: 30.5 + b * 0.4, tilt: 0.4, phase: phase, blink: true, happy: false, neighing: false)
            return
        }

        let isRear = (posture == .signatureA || f.cleaning)
        let isGraze = (posture == .signatureB)
        let isPrance = (posture == .signatureC)

        let stride = f.walking ? phase * 3.4 : (isPrance ? phase * 2.6 : phase * 1.0)
        let bob = f.walking ? abs(sin(stride)) * 1.8 : (isPrance ? abs(sin(stride)) * 1.4 : sin(phase * 0.9) * 0.4)
        let cx = 21.5 + peekDx
        let cy = (isRear ? 29.0 : 28.0) - bob

        // Flowing dark horse tail
        let tailWave = sin(phase * (f.walking ? 3.5 : 1.6)) * 2.2
        drawTube(&g, points: [
            (cx - 9.5, cy - 1.0),
            (cx - 13.5, cy + 1.5 + tailWave * 0.4),
            (cx - 15.5, cy + 6.5 + tailWave),
            (cx - 14.5 + tailWave * 0.5, cy + 11.0)
        ], r: 1.7, fill: "S", hi: "S", outline: "O")

        if isRear {
            // Dramatic Noble Rear-Up on hind legs!
            let pawWave = sin(phase * 3.6) * 2.2
            // Planted hind legs
            drawLimb(&g, x0: cx - 5.5, y0: cy + 4.5, x1: cx - 7.5, y1: cy + 9.5, x2: cx - 5.0, y2: groundY, rUpper: 1.9, rLower: 1.2, body: "S", hi: "B", foot: "O")
            drawLimb(&g, x0: cx - 3.5, y0: cy + 5.0, x1: cx - 5.0, y1: cy + 9.8, x2: cx - 2.5, y2: groundY, rUpper: 2.0, rLower: 1.3, body: "B", hi: "L", foot: "O")
            // Steeply angled muscular torso
            drawTube(&g, points: [(cx - 4.5, cy + 4.0), (cx + 1.5, cy - 1.5), (cx + 6.5, cy - 7.5)], r: 4.9, fill: "B", hi: "L", outline: "O")
            // Forelegs pawing the air!
            drawLimb(&g, x0: cx + 5.5, y0: cy - 5.0, x1: cx + 11.5, y1: cy - 4.0 + pawWave, x2: cx + 10.5, y2: cy + 1.0 + pawWave, rUpper: 1.7, rLower: 1.1, body: "S", hi: "B", foot: "O")
            drawLimb(&g, x0: cx + 6.5, y0: cy - 4.0, x1: cx + 12.5, y1: cy - 2.0 - pawWave, x2: cx + 13.5, y2: cy + 3.0 - pawWave, rUpper: 1.8, rLower: 1.2, body: "B", hi: "L", foot: "O")
            // Arched neck & flowing mane
            drawTube(&g, points: [(cx + 6.0, cy - 8.5), (cx + 8.0, cy - 15.0)], r: 2.8, fill: "B", hi: "L", outline: "O")
            drawHorseMane(&g, pts: [(cx + 3.5, cy - 14.5), (cx + 2.5, cy - 10.5), (cx + 2.0, cy - 7.0)], phase: phase)
            drawHorseHead(&g, hx: cx + 9.5, hy: cy - 16.5, tilt: -0.25, phase: phase, blink: blink, happy: f.happy, neighing: true)
            drawSoundArcs(&g, x: Int(round(cx + 16.5)), y: Int(round(cy - 17.5)), phase: phase, ch: "A")
            return
        }

        // Articulated 4 long equine legs
        let sA = (f.walking || isPrance) ? sin(stride) * 4.0 : 0
        let sB = (f.walking || isPrance) ? sin(stride + .pi) * 4.0 : 0
        let liftA = (f.walking || isPrance) ? max(0, sin(stride)) * (isPrance ? 4.5 : 3.0) : 0
        let liftB = (f.walking || isPrance) ? max(0, sin(stride + .pi)) * (isPrance ? 4.5 : 3.0) : 0

        drawLimb(&g, x0: cx - 7, y0: cy + 3, x1: cx - 8.5 + sB * 0.5, y1: cy + 8.5, x2: cx - 7.5 + sB, y2: groundY - liftB, rUpper: 1.7, rLower: 1.1, body: "S", hi: "B", foot: "O")
        drawLimb(&g, x0: cx + 6, y0: cy + 3, x1: cx + 7.0 + sA * 0.5, y1: cy + 8.5 - liftA * 0.5, x2: cx + 7.5 + sA, y2: groundY - liftA, rUpper: 1.7, rLower: 1.1, body: "S", hi: "B", foot: "O")

        // Sleek athletic equine barrel torso
        drawShadedEllipse(&g, cx: cx, cy: cy, rx: 9.8, ry: 5.2, base: "B", hi: "L", shade: "S")

        // Near legs
        let tapY = (f.typing && f.typingRight) ? -3.0 : 0.0
        drawLimb(&g, x0: cx - 5.5, y0: cy + 3.5, x1: cx - 7.0 + sA * 0.5, y1: cy + 9.0, x2: cx - 6.0 + sA, y2: groundY - liftA, rUpper: 1.8, rLower: 1.2, body: "B", hi: "L", foot: "O")
        drawLimb(&g, x0: cx + 7.5, y0: cy + 3.5, x1: cx + 9.0 + sB * 0.5, y1: cy + 8.5 - liftB * 0.5 + tapY * 0.4, x2: cx + 8.5 + sB, y2: groundY - liftB + tapY, rUpper: 1.8, rLower: 1.2, body: "B", hi: "L", foot: "O")

        if isGraze {
            // Lowered graceful neck eating meadow grass!
            drawGrassPatch(&g, x: Int(round(cx + 12)), y: Int(groundY), width: 10)
            let munch = sin(phase * 3.5) * 0.9
            drawTube(&g, points: [(cx + 8.0, cy - 0.5), (cx + 12.5, cy + 5.5), (cx + 15.0, cy + 10.5 + munch)], r: 2.7, fill: "B", hi: "L", outline: "O")
            drawHorseMane(&g, pts: [(cx + 8.5, cy - 2.5), (cx + 12.5, cy + 2.5), (cx + 15.5, cy + 7.0)], phase: phase)
            drawHorseHead(&g, hx: cx + 15.5, hy: cy + 12.0 + munch, tilt: 0.75, phase: phase, blink: blink, happy: true, neighing: false)
        } else {
            // Proud arched neck + billowing mane
            let neckNod = isPrance ? sin(stride) * 1.2 : 0
            drawTube(&g, points: [(cx + 7.5, cy - 1.0), (cx + 10.0, cy - 7.5), (cx + 11.5, cy - 12.5 + neckNod + peekDy * 0.5)], r: 2.9, fill: "B", hi: "L", outline: "O")
            drawHorseMane(&g, pts: [(cx + 8.5, cy - 12.0 + neckNod), (cx + 6.5, cy - 7.5), (cx + 5.0, cy - 3.5)], phase: phase)
            drawHorseHead(&g, hx: cx + 13.0, hy: cy - 13.2 + neckNod + peekDy * 0.7, tilt: 0.12, phase: phase, blink: blink, happy: f.happy, neighing: false)
            if isPrance || f.walking {
                // Subtle breeze streaks
                let sw = Int(phase * 5) % 4
                set(&g, Int(round(cy - 10)), Int(round(cx - 10 - Double(sw))), "M")
                set(&g, Int(round(cy - 6)), Int(round(cx - 13 - Double(sw))), "C")
            }
        }
    }

    private static func drawHorseMane(_ g: inout [[Character]], pts: [(Double, Double)], phase: Double) {
        for (idx, p) in pts.enumerated() {
            let w = sin(phase * 2.4 + Double(idx)) * 1.2
            drawTube(&g, points: [p, (p.0 - 2.8 + w, p.1 + 1.2)], r: 1.25, fill: "S", hi: "S", outline: "O")
        }
    }

    private static func drawHorseHead(_ g: inout [[Character]], hx: Double, hy: Double, tilt: Double, phase: Double, blink: Bool, happy: Bool, neighing: Bool) {
        // Pointed equine ears
        drawTube(&g, points: [(hx - 1.5, hy - 2.5), (hx - 2.2, hy - 6.0)], r: 0.9, fill: "S", hi: "B", outline: "O")
        drawTube(&g, points: [(hx + 0.5, hy - 2.5), (hx + 0.8, hy - 6.2)], r: 0.95, fill: "B", hi: "L", outline: "O")
        // Forelock tuft
        set(&g, Int(round(hy - 3.2)), Int(round(hx + 2.0)), "S")
        // Sculpted long muzzle
        let mx = hx + cos(tilt) * 4.8
        let my = hy + sin(tilt) * 4.8 + 1.0
        drawTube(&g, points: [(hx, hy), (mx, my)], r: 2.9, fill: "B", hi: "L", outline: "O")
        // Crisp white blaze stripe on snout!
        set(&g, Int(round((hy + my) * 0.5 - 1.2)), Int(round((hx + mx) * 0.5 + 1.0)), "W")
        set(&g, Int(round(my - 0.5)), Int(round(mx + 1.5)), "W")
        if neighing {
            set(&g, Int(round(my + 1.8)), Int(round(mx + 0.5)), "R")
        }
        if happy {
            drawHappyEye(&g, cx: Int(round(hx + 1.0)), cy: Int(round(hy - 0.6)))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(hx + 1.0)), cy: Int(round(hy - 0.6)))
        } else {
            drawBrightEye(&g, cx: Int(round(hx + 1.0)), cy: Int(round(hy - 0.6)), blink: false)
        }
    }

    // MARK: - 7. 未羊 (Zodiac Goat) — 嚼三叶草 · 云端欢跃 · 蓬松抖毛

    private static func renderGoat(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.41) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.2 : (f.peekLook == .down ? 2.2 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.5
            drawWoolCloudBody(&g, cx: 21, cy: 35.5 + b * 0.5, rx: 10.5, ry: 6.2)
            drawGoatHead(&g, hx: 33, hy: 34.0 + b * 0.4, phase: phase, blink: true, happy: false, chewing: false)
            return
        }

        let isClover = (posture == .signatureA)
        let isWoolHop = (posture == .signatureB)
        let isShake = (posture == .signatureC)

        let hopLift = isWoolHop ? max(0, sin(phase * 3.8)) * 7.5 : 0
        let shakeDx = isShake ? sin(phase * 11.0) * 1.4 : 0
        let stride = f.walking ? phase * 2.5 : phase * 1.0
        let bob = f.walking ? abs(sin(stride)) * 1.2 : sin(phase * 1.0) * 0.4

        let cx = 21.0 + peekDx + shakeDx
        let cy = 31.0 - bob - hopLift

        // Far slender hooves
        let sA = f.walking ? sin(stride) * 2.6 : (isWoolHop ? sin(phase * 3.8) * 2.0 : 0)
        let sB = f.walking ? sin(stride + .pi) * 2.6 : (isWoolHop ? -sin(phase * 3.8) * 2.0 : 0)
        drawLimb(&g, x0: cx - 6, y0: cy + 4, x1: cx - 6 + sB * 0.5, y1: cy + 7.5, x2: cx - 6 + sB, y2: min(groundY, cy + 11.0), rUpper: 1.5, rLower: 1.1, body: "S", hi: "S", foot: "O")
        drawLimb(&g, x0: cx + 5, y0: cy + 4, x1: cx + 5 + sA * 0.5, y1: cy + 7.5, x2: cx + 5 + sA, y2: min(groundY, cy + 11.0), rUpper: 1.5, rLower: 1.1, body: "S", hi: "S", foot: "O")

        // Fluffy cotton tail + multi-puff scalloped cloud-wool body!
        drawShadedCircle(&g, cx: cx - 10.5, cy: cy - 0.5 + sin(phase * 2.5) * 0.6, r: 2.5, base: "W", hi: "W", shade: "S")
        drawWoolCloudBody(&g, cx: cx, cy: cy, rx: 10.0, ry: 6.2)

        // Near slender hooves
        let tapY = (f.typing && f.typingRight) ? -2.0 : 0.0
        drawLimb(&g, x0: cx - 4.5, y0: cy + 4.5, x1: cx - 4.5 + sA * 0.5, y1: cy + 8.0, x2: cx - 4.5 + sA, y2: min(groundY, cy + 11.0), rUpper: 1.5, rLower: 1.1, body: "B", hi: "W", foot: "O")
        drawLimb(&g, x0: cx + 6.5, y0: cy + 4.5, x1: cx + 6.5 + sB * 0.5, y1: cy + 8.0 + tapY * 0.4, x2: cx + 6.5 + sB, y2: min(groundY, cy + 11.0) + tapY, rUpper: 1.5, rLower: 1.1, body: "B", hi: "W", foot: "O")

        // Goat head with curved ribbed horns, floppy ear & cute goatee
        let hx = cx + 10.5
        let hy = cy - 3.0 + peekDy * 0.7
        drawGoatHead(&g, hx: hx, hy: hy, phase: phase, blink: blink, happy: f.happy || isWoolHop, chewing: isClover)

        if isClover {
            // Fresh green 3-leaf clover in mouth!
            let chX = Int(round(hx + 6.5)), chY = Int(round(hy + 2.5 + sin(phase * 3.8) * 0.6))
            plot(&g, [(chY, chX), (chY - 1, chX + 1), (chY, chX + 2), (chY + 1, chX + 1)], "G")
        }
        if isShake {
            // Flying soft wool cloud puffs!
            let p = Int(phase * 5) % 3
            drawCloudPuff(&g, cx: Int(round(cx - 10 - Double(p))), cy: Int(round(cy - 6 - Double(p))), ch: "W")
            drawCloudPuff(&g, cx: Int(round(cx + 2 + Double(p))), cy: Int(round(cy - 9 - Double(p))), ch: "C")
        }
        if isWoolHop && hopLift > 2.5 {
            drawCloudPuff(&g, cx: Int(round(cx - 4)), cy: Int(groundY) - 1, ch: "C")
            drawCloudPuff(&g, cx: Int(round(cx + 6)), cy: Int(groundY) - 1, ch: "C")
        }
    }

    private static func drawWoolCloudBody(_ g: inout [[Character]], cx: Double, cy: Double, rx: Double, ry: Double) {
        let puffs: [(Double, Double, Double)] = [
            (-rx * 0.65, -ry * 0.2, 4.4),
            (-rx * 0.25, -ry * 0.55, 4.8),
            (rx * 0.28, -ry * 0.55, 4.8),
            (rx * 0.68, -ry * 0.15, 4.4),
            (-rx * 0.55, ry * 0.35, 4.2),
            (0.0, ry * 0.45, 4.6),
            (rx * 0.55, ry * 0.35, 4.2),
            (0.0, 0.0, 5.6)
        ]
        // Outer crisp 1px 64x64 outline
        for (dx, dy, r) in puffs {
            drawCircleFillRaw(&g, cx: sx(cx + dx), cy: sy(cy + dy), r: r * scale + 0.95, ch: "O")
        }
        // Soft layered 64x64 wool fill with top sheen & under-shadow
        let ryS = ry * scale
        for (dx, dy, r) in puffs {
            let x = sx(cx + dx), y = sy(cy + dy), rS = r * scale, dyS = dy * scale
            let ri = Int(ceil(rS))
            let ix = Int(round(x)), iy = Int(round(y))
            for py in -ri...ri {
                for px in -ri...ri where hypot(Double(px), Double(py)) <= rS {
                    let ch: Character
                    if dyS + Double(py) > ryS * 0.44 {
                        ch = "S"
                    } else if Double(py) < -rS * 0.38 && Double(px) < rS * 0.3 {
                        ch = "L"
                    } else {
                        ch = "W"
                    }
                    setRaw(&g, iy + py, ix + px, ch)
                }
            }
        }
    }

    private static func drawGoatHead(_ g: inout [[Character]], hx: Double, hy: Double, phase: Double, blink: Bool, happy: Bool, chewing: Bool) {
        // Curved ribbed amber horns
        drawTube(&g, points: [(hx - 1.5, hy - 3.5), (hx - 4.0, hy - 7.5), (hx - 6.8, hy - 5.5)], r: 1.15, fill: "A", hi: "W", outline: "O")
        drawTube(&g, points: [(hx + 1.5, hy - 3.5), (hx - 0.5, hy - 8.2), (hx - 3.5, hy - 7.0)], r: 1.2, fill: "A", hi: "W", outline: "O")
        // Wool forelock puff
        drawShadedCircle(&g, cx: hx - 0.5, cy: hy - 3.5, r: 2.6, base: "W", hi: "W", shade: "S")
        // Warm beige goat face
        drawShadedEllipse(&g, cx: hx + 1.0, cy: hy, rx: 4.8, ry: 4.0, base: "B", hi: "L", shade: "S")
        // Floppy ear
        drawTube(&g, points: [(hx - 3.2, hy - 1.0), (hx - 5.2, hy + 1.5)], r: 1.1, fill: "B", hi: "L", outline: "O")
        // Cute chin goatee!
        let chew = chewing ? sin(phase * 3.8) * 0.6 : 0
        drawTube(&g, points: [(hx + 2.2, hy + 3.5 + chew), (hx + 2.8, hy + 6.2 + chew)], r: 0.9, fill: "W", hi: "W", outline: "O")
        // Pink cheek & nose
        set(&g, Int(round(hy + 1.0)), Int(round(hx + 3.2)), "P")
        set(&g, Int(round(hy + 0.5)), Int(round(hx + 5.5)), "O")
        if happy {
            drawHappyEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else {
            drawBrightEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)), blink: false)
        }
    }

    // MARK: - 8. 申猴 (Zodiac Monkey) — 吃大香蕉 · 搭凉棚远眺 · 翻跟头倒立

    private static func renderMonkey(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.45) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.5 : (f.peekLook == .down ? 2.5 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.65) * 0.5
            // Curled sleeping monkey wrapped in its long tail
            drawTube(&g, points: [(16, 40), (10, 39), (9, 32), (14, 28), (20, 29)], r: 1.1, fill: "B", hi: "L", outline: "O")
            drawShadedEllipse(&g, cx: 23.5, cy: 36.0 + b * 0.5, rx: 8.5, ry: 5.5, base: "B", hi: "L", shade: "S")
            drawMonkeyHead(&g, hx: 30.5, hy: 33.5 + b * 0.4, blink: true, happy: false, headband: false)
            return
        }

        if posture == .signatureC {
            // Playful acrobatic handstand!
            let sway = sin(phase * 2.8) * 1.8
            // Hands planted on ground
            drawLimb(&g, x0: 21 + sway * 0.4, y0: 32, x1: 19, y1: 37, x2: 19.5, y2: groundY, rUpper: 1.5, rLower: 1.3, body: "B", hi: "L", foot: "W")
            drawLimb(&g, x0: 26 + sway * 0.4, y0: 32, x1: 28, y1: 37, x2: 27.5, y2: groundY, rUpper: 1.5, rLower: 1.3, body: "B", hi: "L", foot: "W")
            // Inverted torso & kicking legs up in the air!
            drawShadedEllipse(&g, cx: 23.5 + sway * 0.6, cy: 27.5, rx: 5.0, ry: 6.2, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 24.0 + sway * 0.6, cy: 27.5, rx: 3.0, ry: 4.0, base: "W", hi: "W", shade: "W", outlined: false)
            let kick = sin(phase * 4.5) * 3.0
            drawLimb(&g, x0: 21 + sway, y0: 22, x1: 18 + sway, y1: 16 + kick * 0.5, x2: 15 + sway, y2: 12 + kick, rUpper: 1.5, rLower: 1.2, body: "B", hi: "L", foot: "W")
            drawLimb(&g, x0: 26 + sway, y0: 22, x1: 29 + sway, y1: 16 - kick * 0.5, x2: 32 + sway, y2: 12 - kick, rUpper: 1.5, rLower: 1.2, body: "B", hi: "L", foot: "W")
            // Curling tail waving high!
            drawTube(&g, points: [(23 + sway, 21), (18 + sway, 17), (14 + sway, 19), (12 + sway, 15)], r: 1.0, fill: "B", hi: "L", outline: "O")
            // Upside-down grinning head
            drawMonkeyHead(&g, hx: 23.5 + sway * 0.3, hy: 34.0, blink: false, happy: true, headband: false)
            return
        }

        let isBanana = (posture == .signatureA)
        let isLookout = (posture == .signatureB)
        let stride = f.walking ? phase * 3.4 : phase * 1.2
        let hopLift = f.walking ? max(0, sin(stride)) * 3.8 : 0
        let cx = 23.0 + peekDx
        let cy = (isLookout ? 31.0 : 32.5) - hopLift

        // Towering expressive S-curled prehensile tail!
        var tailPts: [(Double, Double)] = []
        for i in 0...9 {
            let u = Double(i) / 9.0
            let wave = sin(phase * 1.8 - u * 2.5) * 1.8
            let tx = (cx - 5.5) - sin(u * .pi * 1.3) * 8.5 - u * 3.0 + wave * u
            let ty = (cy + 3.0) - u * 19.0 + cos(u * .pi * 2.0) * 2.2
            tailPts.append((tx, ty))
        }
        drawTube(&g, points: tailPts, r: 1.1, fill: "B", hi: "L", outline: "O")

        // Legs
        let sA = f.walking ? sin(stride) * 3.5 : 0
        let sB = f.walking ? sin(stride + .pi) * 3.5 : 0
        if isBanana {
            // Seated comfortably
            drawCapsule(&g, x0: cx - 3, y0: cy + 6, x1: cx + 4, y1: groundY, r: 1.6, fill: "B", hi: "L")
        } else {
            drawLimb(&g, x0: cx - 3, y0: cy + 4, x1: cx - 4 + sB * 0.5, y1: cy + 7.5, x2: cx - 3 + sB, y2: min(groundY, cy + 10.5), rUpper: 1.6, rLower: 1.3, body: "S", hi: "B", foot: "W")
            drawLimb(&g, x0: cx + 2, y0: cy + 4, x1: cx + 3 + sA * 0.5, y1: cy + 7.5, x2: cx + 3 + sA, y2: min(groundY, cy + 10.5), rUpper: 1.6, rLower: 1.3, body: "B", hi: "L", foot: "W")
        }

        // Agile upright-leaning primate torso
        drawShadedEllipse(&g, cx: cx, cy: cy + 0.5, rx: 5.8, ry: 6.8, base: "B", hi: "L", shade: "S")
        drawShadedEllipse(&g, cx: cx + 1.8, cy: cy + 1.2, rx: 3.4, ry: 4.6, base: "W", hi: "W", shade: "W", outlined: false)

        let hx = cx + 2.0
        let hy = cy - 8.5 + peekDy * 0.7

        // Arms & signature props!
        if isBanana {
            let munch = sin(phase * 4.0) * 0.8
            drawMonkeyHead(&g, hx: hx, hy: hy + munch * 0.5, blink: false, happy: true, headband: false)
            drawBanana(&g, x: Int(round(hx + 7.5)), y: Int(round(hy + 4.0 + munch)))
            drawCapsule(&g, x0: cx + 3, y0: cy - 1, x1: hx + 6.5, y1: hy + 4.5 + munch, r: 1.4, fill: "B", hi: "L")
        } else if isLookout {
            // Iconic Sun Wukong "搭凉棚远眺" pose (one hand visor over forehead, one hand on hip!)
            drawMonkeyHead(&g, hx: hx, hy: hy, blink: blink, happy: false, headband: true)
            drawLimb(&g, x0: cx + 3.5, y0: cy - 2.0, x1: cx + 9.5, y1: cy - 4.0, x2: hx + 4.5, y2: hy - 3.5, rUpper: 1.4, rLower: 1.2, body: "B", hi: "L", foot: "W")
            drawLimb(&g, x0: cx - 3.5, y0: cy - 1.0, x1: cx - 7.5, y1: cy + 1.5, x2: cx - 3.5, y2: cy + 3.5, rUpper: 1.4, rLower: 1.2, body: "B", hi: "L", foot: "W")
            // Golden glint in the distance
            if Int(phase * 3) % 2 == 0 {
                plot(&g, [(Int(round(hy - 2)), Int(round(hx + 11))), (Int(round(hy - 1)), Int(round(hx + 12))), (Int(round(hy)), Int(round(hx + 11)))], "A")
            }
        } else {
            let tapY = (f.typing && f.typingRight) ? -2.5 : 0.0
            drawMonkeyHead(&g, hx: hx, hy: hy, blink: blink, happy: f.happy, headband: f.cleaning || f.scanning)
            drawLimb(&g, x0: cx + 3.5, y0: cy - 1.0, x1: cx + 7.0, y1: cy + 2.0 + tapY * 0.5, x2: cx + 8.5, y2: cy + 4.5 + tapY, rUpper: 1.4, rLower: 1.2, body: "B", hi: "L", foot: "W")
            if f.happy {
                drawBanana(&g, x: Int(round(cx + 11.5)), y: Int(round(cy + 2.0)))
            }
        }
    }

    private static func drawMonkeyHead(_ g: inout [[Character]], hx: Double, hy: Double, blink: Bool, happy: Bool, headband: Bool) {
        // Round peach-lined monkey ears
        drawShadedCircle(&g, cx: hx - 5.2, cy: hy - 0.5, r: 2.3, base: "B", hi: "L", shade: "S")
        drawCircleFill(&g, cx: hx - 5.0, cy: hy - 0.5, r: 1.2, ch: "W")
        drawShadedCircle(&g, cx: hx + 4.5, cy: hy - 0.5, r: 2.1, base: "B", hi: "L", shade: "S")
        drawCircleFill(&g, cx: hx + 4.3, cy: hy - 0.5, r: 1.0, ch: "W")

        // Round fur head + heart-shaped peach face mask
        drawShadedCircle(&g, cx: hx, cy: hy, r: 5.2, base: "B", hi: "L", shade: "S")
        drawShadedEllipse(&g, cx: hx + 1.2, cy: hy + 0.8, rx: 3.8, ry: 3.4, base: "W", hi: "W", shade: "W", outlined: false)
        drawCircleFill(&g, cx: hx + 0.2, cy: hy - 1.2, r: 1.8, ch: "W")
        drawCircleFill(&g, cx: hx + 2.4, cy: hy - 1.2, r: 1.8, ch: "W")

        if headband {
            // Golden Sun Wukong circlet!
            for dx in -3...3 {
                set(&g, Int(round(hy - 3.6)), Int(round(hx)) + dx, "A")
            }
            set(&g, Int(round(hy - 4.2)), Int(round(hx + 1)), "R")
        }

        set(&g, Int(round(hy + 1.8)), Int(round(hx + 3.2)), "P") // cute blush
        if happy {
            drawHappyEye(&g, cx: Int(round(hx + 1.8)), cy: Int(round(hy - 0.8)))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(hx + 1.8)), cy: Int(round(hy - 0.8)))
        } else {
            drawBrightEye(&g, cx: Int(round(hx + 1.8)), cy: Int(round(hy - 0.8)), blink: false)
        }
    }

    // MARK: - 9. 酉鸡 (Zodiac Rooster) — 昂首晨鸣 · 笃笃啄米 · 振翅炫羽

    private static func renderRooster(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.42) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.2 : (f.peekLook == .down ? 2.2 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.0 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.5
            // Cozy roosting loaf
            drawRoosterTail(&g, x: 14, y: 34 + b * 0.4, phase: phase * 0.3)
            drawShadedEllipse(&g, cx: 23, cy: 36.2 + b * 0.5, rx: 9.5, ry: 5.8, base: "B", hi: "W", shade: "S")
            drawShadedEllipse(&g, cx: 22, cy: 36.8 + b * 0.5, rx: 5.5, ry: 3.0, base: "S", hi: "A", shade: "S")
            drawRoosterHead(&g, hx: 31.5, hy: 32.5 + b * 0.4, phase: phase, blink: true, happy: false, crowing: false)
            return
        }

        let isCrow = (posture == .signatureA || f.cleaning)
        let isPeck = (posture == .signatureB)
        let isFlap = (posture == .signatureC || f.happy)

        let stride = f.walking ? phase * 3.0 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.4 : (isFlap ? abs(sin(phase * 4.5)) * 2.2 : 0)
        let cx = 23.0 + peekDx
        let cy = 31.5 - bob

        // Yellow bird legs with claws
        let sA = f.walking ? sin(stride) * 3.2 : 0
        let sB = f.walking ? sin(stride + .pi) * 3.2 : 0
        drawBirdLeg(&g, x0: cx - 1.5, y0: cy + 4.5, x1: cx - 1.5 + sB, y1: groundY)
        drawBirdLeg(&g, x0: cx + 2.0, y0: cy + 4.5, x1: cx + 2.0 + sA, y1: groundY)

        // Lush arching emerald / teal / crimson tail plumes!
        drawRoosterTail(&g, x: cx - 7.5, y: cy - 1.0, phase: phase)

        // Proud rounded feathered body
        drawShadedEllipse(&g, cx: cx, cy: cy, rx: 8.8, ry: 6.2, base: "B", hi: "W", shade: "M")
        // Layered wing (flapping proudly in signatureC/happy/crow!)
        let flapLift = (isFlap || isCrow) ? abs(sin(phase * 5.2)) * 5.5 : 0
        drawShadedEllipse(&g, cx: cx - 1.0, cy: cy + 0.5 - flapLift, rx: 5.8, ry: 3.2, base: "S", hi: "A", shade: "S")

        // Neck & head
        if isPeck {
            // Rhythmic quick peck down at golden grain kernels!
            let peckPulse = max(0, sin(phase * 5.5))
            let hx = cx + 9.5 + peckPulse * 2.0
            let hy = cy - 4.0 + peckPulse * 11.5
            drawTube(&g, points: [(cx + 5.5, cy - 1.5), (hx - 1.5, hy + 1.0)], r: 2.8, fill: "S", hi: "A", outline: "O")
            drawRoosterHead(&g, hx: hx, hy: hy, phase: phase, blink: blink, happy: false, crowing: false)
            // Golden grain kernels on ground
            plot(&g, [(Int(groundY), Int(round(cx + 13))), (Int(groundY), Int(round(cx + 15))), (Int(groundY) - 1, Int(round(cx + 14)))], "A")
        } else {
            let headLift = isCrow ? 4.5 : 0.0
            let strutDx = f.walking ? sin(stride) * 1.4 : 0
            let hx = cx + 6.5 + strutDx
            let hy = cy - 9.5 - headLift + peekDy * 0.7
            drawTube(&g, points: [(cx + 5.5, cy - 2.0), (hx - 0.5, hy + 2.5)], r: 3.0, fill: "S", hi: "A", outline: "O")
            drawRoosterHead(&g, hx: hx, hy: hy, phase: phase, blink: blink, happy: f.happy, crowing: isCrow)
            if isCrow {
                // Radiant dawn sunrise rays + sound waves!
                drawSoundArcs(&g, x: Int(round(hx + 7.0)), y: Int(round(hy - 2.0)), phase: phase, ch: "A")
                let sunR = Int(round(hy - 7.0)), sunC = Int(round(hx + 10.0))
                plot(&g, [(sunR, sunC), (sunR - 2, sunC), (sunR, sunC + 2), (sunR - 1, sunC + 1)], "A")
            }
        }
    }

    private static func drawRoosterTail(_ g: inout [[Character]], x: Double, y: Double, phase: Double) {
        let sway = sin(phase * 1.8) * 1.6
        drawTube(&g, points: [(x, y), (x - 5.0, y - 6.5), (x - 10.5, y - 4.0 + sway)], r: 1.5, fill: "R", hi: "A", outline: "O")
        drawTube(&g, points: [(x, y + 1.0), (x - 6.5, y - 3.5), (x - 11.5, y + 0.5 + sway)], r: 1.4, fill: "T", hi: "G", outline: "O")
        drawTube(&g, points: [(x + 0.5, y + 2.0), (x - 5.5, y - 0.5), (x - 9.5, y + 4.0 + sway)], r: 1.3, fill: "G", hi: "A", outline: "O")
    }

    private static func drawRoosterHead(_ g: inout [[Character]], hx: Double, hy: Double, phase: Double, blink: Bool, happy: Bool, crowing: Bool) {
        // Jagged bright red crown comb!
        let cx = Int(round(hx)), cy = Int(round(hy))
        plot(&g, [
            (cy - 6, cx - 2), (cy - 5, cx - 2),
            (cy - 7, cx), (cy - 6, cx), (cy - 5, cx),
            (cy - 6, cx + 2), (cy - 5, cx + 2),
            (cy - 4, cx - 2), (cy - 4, cx - 1), (cy - 4, cx), (cy - 4, cx + 1), (cy - 4, cx + 2)
        ], "R")
        drawShadedCircle(&g, cx: hx, cy: hy, r: 4.0, base: "B", hi: "W", shade: "M")
        // Red wattle under chin
        drawCircleFill(&g, cx: hx + 2.2, cy: hy + 3.8, r: 1.4, ch: "R")
        // Sharp golden beak (opens wide when crowing!)
        if crowing {
            plot(&g, [(cy - 2, cx + 4), (cy - 2, cx + 5), (cy - 3, cx + 6), (cy + 1, cx + 4), (cy + 1, cx + 5), (cy + 2, cx + 6)], "A")
            set(&g, cy, cx + 4, "R")
        } else {
            plot(&g, [(cy, cx + 4), (cy, cx + 5), (cy, cx + 6), (cy + 1, cx + 4), (cy + 1, cx + 5)], "A")
        }
        if happy {
            drawHappyEye(&g, cx: cx + 1, cy: cy - 1)
        } else if blink {
            drawClosedEye(&g, cx: cx + 1, cy: cy - 1)
        } else {
            drawBrightEye(&g, cx: cx + 1, cy: cy - 1, blink: false)
        }
    }

    private static func drawBirdLeg(_ g: inout [[Character]], x0: Double, y0: Double, x1: Double, y1: Double) {
        drawTube(&g, points: [(x0, y0), ((x0 + x1) * 0.5 - 1.0, (y0 + y1) * 0.5), (x1, y1)], r: 0.75, fill: "A", hi: "A", outline: "O")
        let fx = Int(round(x1)), fy = Int(round(y1))
        plot(&g, [(fy, fx - 1), (fy, fx), (fy, fx + 1), (fy, fx + 2)], "A")
    }

    // MARK: - 10. 戌狗 (Zodiac Dog / Shiba Inu) — 乖巧坐好 · 前趴邀玩 · 叼小骨头

    private static func renderDog(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.43) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.2 : (f.peekLook == .down ? 2.2 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.6) * 0.5
            // Classic doggy doughnut curl
            drawShadedEllipse(&g, cx: 23, cy: 36.2 + b * 0.5, rx: 10.5, ry: 5.8, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 23, cy: 38.8 + b * 0.5, rx: 7.0, ry: 2.2, base: "W", hi: "W", shade: "W", outlined: false)
            drawShibaTail(&g, x: 13.5, y: 34.5 + b * 0.4, wag: 0)
            drawDogHead(&g, hx: 31.5, hy: 33.8 + b * 0.4, phase: phase, blink: true, happy: false, panting: false, bone: false)
            return
        }

        let isSit = (posture == .signatureA)
        let isPlayBow = (posture == .signatureB)
        let isBone = (posture == .signatureC)
        let wag = sin(phase * (isPlayBow || f.happy || isSit ? 6.0 : 3.2)) * 2.2

        if isSit {
            // Neat "Good Boy Sit" with rapid tail wag & red collar bell!
            let breathe = sin(phase * 1.8) * 0.5
            drawShibaTail(&g, x: 16.0, y: 34.0, wag: wag)
            drawShadedEllipse(&g, cx: 21.5, cy: 36.0, rx: 5.5, ry: 5.5, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 24.0, cy: 32.5 + breathe, rx: 6.2, ry: 7.2, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 27.0, cy: 33.0 + breathe, rx: 3.4, ry: 5.2, base: "W", hi: "W", shade: "W", outlined: false)
            // Red collar + golden bell!
            drawTube(&g, points: [(21.5, 27.5 + breathe), (28.5, 28.5 + breathe)], r: 1.0, fill: "R", hi: "R", outline: "O")
            set(&g, Int(round(29.8 + breathe)), 29, "A")
            // Front paws planted neatly
            drawLimb(&g, x0: 26.5, y0: 34.0, x1: 27.5, y1: 38.0, x2: 28.5, y2: groundY, rUpper: 1.6, rLower: 1.3, body: "B", hi: "L", foot: "W")
            drawDogHead(&g, hx: 26.5, hy: 22.0 + breathe, phase: phase, blink: blink, happy: true, panting: true, bone: false)
            return
        }

        let stride = f.walking ? phase * 3.2 : phase * 1.2
        let bob = f.walking ? abs(sin(stride)) * 1.4 : sin(phase * 1.1) * 0.4
        let cx = 21.5 + peekDx
        let cy = (isPlayBow ? 32.5 : 31.0) - bob

        // Fluffy cinnamon-roll Shiba tail!
        drawShibaTail(&g, x: cx - 8.5, y: cy - 3.5 + (isPlayBow ? -2.5 : 0), wag: wag)

        let sA = f.walking ? sin(stride) * 3.2 : 0
        let sB = f.walking ? sin(stride + .pi) * 3.2 : 0
        // Far legs
        drawLimb(&g, x0: cx - 6.5, y0: cy + 3, x1: cx - 7.5 + sB * 0.5, y1: cy + 7.5, x2: cx - 6.5 + sB, y2: groundY, rUpper: 1.7, rLower: 1.3, body: "S", hi: "B", foot: "W")
        if isPlayBow {
            drawLimb(&g, x0: cx + 6.0, y0: cy + 4.5, x1: cx + 11.0, y1: groundY - 1.5, x2: cx + 15.0, y2: groundY, rUpper: 1.6, rLower: 1.2, body: "S", hi: "B", foot: "W")
        } else {
            drawLimb(&g, x0: cx + 5.5, y0: cy + 3, x1: cx + 6.5 + sA * 0.5, y1: cy + 7.5, x2: cx + 6.5 + sA, y2: groundY, rUpper: 1.7, rLower: 1.3, body: "S", hi: "B", foot: "W")
        }

        // Torso
        if isPlayBow {
            // Rump high, chest dropped low to ground!
            drawTube(&g, points: [(cx - 7.0, cy - 3.5), (cx, cy), (cx + 7.0, cy + 4.0)], r: 4.8, fill: "B", hi: "L", outline: "O")
        } else {
            drawShadedEllipse(&g, cx: cx, cy: cy, rx: 9.2, ry: 5.4, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: cx + 1.5, cy: cy + 3.2, rx: 6.5, ry: 2.0, base: "W", hi: "W", shade: "W", outlined: false)
        }

        // Red collar + gold bell
        let collarY = isPlayBow ? cy + 2.5 : cy - 1.5
        drawTube(&g, points: [(cx + 6.0, collarY - 1.5), (cx + 9.5, collarY + 2.0)], r: 0.95, fill: "R", hi: "R", outline: "O")
        set(&g, Int(round(collarY + 3.0)), Int(round(cx + 10.0)), "A")

        // Near legs
        drawLimb(&g, x0: cx - 5.0, y0: cy + 3.5, x1: cx - 6.0 + sA * 0.5, y1: cy + 8.0, x2: cx - 5.0 + sA, y2: groundY, rUpper: 1.8, rLower: 1.3, body: "B", hi: "L", foot: "W")
        if isPlayBow {
            drawLimb(&g, x0: cx + 7.5, y0: cy + 5.0, x1: cx + 12.5, y1: groundY - 1.2, x2: cx + 16.5, y2: groundY, rUpper: 1.7, rLower: 1.3, body: "B", hi: "L", foot: "W")
        } else {
            let tapY = (f.typing && f.typingRight) ? -2.5 : 0.0
            drawLimb(&g, x0: cx + 7.0, y0: cy + 3.5, x1: cx + 8.0 + sB * 0.5, y1: cy + 8.0 + tapY * 0.4, x2: cx + 7.8 + sB, y2: groundY + tapY, rUpper: 1.8, rLower: 1.3, body: "B", hi: "L", foot: "W")
        }

        let hx = cx + 10.0
        let hy = (isPlayBow ? cy + 1.0 : cy - 5.2) + peekDy * 0.7
        drawDogHead(&g, hx: hx, hy: hy, phase: phase, blink: blink, happy: f.happy || isPlayBow, panting: !isBone && (f.walking || f.happy || isPlayBow || f.typing), bone: isBone)
    }

    private static func drawShibaTail(_ g: inout [[Character]], x: Double, y: Double, wag: Double) {
        drawShadedCircle(&g, cx: x + wag * 0.5, cy: y, r: 3.4, base: "B", hi: "L", shade: "S")
        drawCircleFill(&g, cx: x + wag * 0.5, cy: y + 0.5, r: 1.5, ch: "W")
    }

    private static func drawDogHead(_ g: inout [[Character]], hx: Double, hy: Double, phase: Double, blink: Bool, happy: Bool, panting: Bool, bone: Bool) {
        // Perked triangular Shiba ears
        drawTube(&g, points: [(hx - 2.5, hy - 3.5), (hx - 3.5, hy - 7.8)], r: 1.35, fill: "S", hi: "B", outline: "O")
        drawTube(&g, points: [(hx + 1.5, hy - 3.5), (hx + 2.2, hy - 8.0)], r: 1.4, fill: "B", hi: "L", outline: "O")
        set(&g, Int(round(hy - 5.8)), Int(round(hx + 2.0)), "P")

        // Shiba head + cream-white cheeks & muzzle + maro-eyebrow dot!
        drawShadedEllipse(&g, cx: hx, cy: hy, rx: 5.5, ry: 4.6, base: "B", hi: "L", shade: "S")
        drawShadedEllipse(&g, cx: hx + 2.2, cy: hy + 1.6, rx: 4.5, ry: 2.6, base: "W", hi: "W", shade: "W", outlined: false)
        set(&g, Int(round(hy - 2.2)), Int(round(hx + 2.2)), "W") // cute Shiba maro-brow!
        set(&g, Int(round(hy + 0.6)), Int(round(hx + 6.5)), "O") // black nose

        if bone {
            // Crisp white dog bone held proudly in mouth!
            let bx = Int(round(hx + 6.0)), by = Int(round(hy + 2.5))
            plot(&g, [(by, bx), (by, bx + 1), (by, bx + 2), (by, bx + 3), (by - 1, bx - 1), (by + 1, bx - 1), (by - 1, bx + 4), (by + 1, bx + 4)], "W")
            set(&g, by, bx - 2, "O"); set(&g, by, bx + 5, "O")
        } else if panting {
            let pant = Int(round(sin(phase * 6.0) * 0.6))
            plot(&g, [(Int(round(hy + 2.8)), Int(round(hx + 4.8))), (Int(round(hy + 3.8)) + pant, Int(round(hx + 5.0)))], "P")
        }

        if happy {
            drawHappyEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)))
        } else {
            drawBrightEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 0.8)), blink: false)
        }
    }

    // MARK: - 11. 亥猪 (Zodiac Pig) — 拱鼻寻宝 · 咔哧红苹果 · 福气打滚

    private static func renderPig(_ g: inout [[Character]], flags f: Flags, posture: PetActionPosture, phase: Double) {
        let blink = !f.happy && !f.sleeping && !f.cleaning && (sin(phase * 0.40) > 0.95)
        let peekDy: Double = (f.peekingEdge == .left || f.peekingEdge == .right)
            ? (f.peekLook == .up ? -2.0 : (f.peekLook == .down ? 2.0 : 0)) : 0
        let peekDx: Double = (f.peekingEdge == .left || f.peekingEdge == .right) ? 3.5 : 0

        if f.sleeping {
            let b = sin(phase * 0.65) * 0.6
            // Chubby napping piglet with snot-bubble expanding & shrinking!
            drawShadedEllipse(&g, cx: 23, cy: 35.8 + b * 0.5, rx: 11.5, ry: 6.5, base: "B", hi: "W", shade: "S")
            drawCurlyPigTail(&g, x: 11.5, y: 35.0 + b * 0.4, phase: phase * 0.4)
            drawPigSnout(&g, x: 35.0, y: 36.2 + b * 0.4)
            drawClosedEye(&g, cx: 30, cy: 34 + Int(round(b * 0.4)))
            // Dreamy sleep bubble on snout!
            let br = 1.6 + abs(sin(phase * 0.8)) * 1.4
            drawShadedCircle(&g, cx: 38.5, cy: 34.0, r: br, base: "K", hi: "C", shade: "K")
            return
        }

        let isSniff = (posture == .signatureA)
        let isApple = (posture == .signatureB)
        let isRoll = (posture == .signatureC)

        if isRoll {
            // Happy bouncy belly wiggle with waving little trotters & lucky gold coins!
            let wiggle = sin(phase * 5.0) * 1.6
            let cy = 34.5 - abs(sin(phase * 3.0)) * 2.5
            drawShadedEllipse(&g, cx: 24 + wiggle * 0.4, cy: cy, rx: 10.5, ry: 7.2, base: "B", hi: "W", shade: "S")
            drawShadedEllipse(&g, cx: 24 + wiggle * 0.4, cy: cy - 1.5, rx: 6.5, ry: 4.0, base: "W", hi: "W", shade: "B", outlined: false)
            // Four waving little trotters up in the air!
            drawCapsule(&g, x0: 17, y0: cy - 4, x1: 15 + wiggle, y1: cy - 9, r: 1.4, fill: "S", hi: "B")
            drawCapsule(&g, x0: 21, y0: cy - 5, x1: 20 - wiggle, y1: cy - 10, r: 1.4, fill: "S", hi: "B")
            drawCapsule(&g, x0: 27, y0: cy - 5, x1: 28 + wiggle, y1: cy - 10, r: 1.4, fill: "S", hi: "B")
            drawCapsule(&g, x0: 31, y0: cy - 4, x1: 33 - wiggle, y1: cy - 9, r: 1.4, fill: "S", hi: "B")
            drawHappyEye(&g, cx: 29, cy: Int(round(cy + 1.0)))
            drawPigSnout(&g, x: 35.0, y: cy + 1.5)
            // Floating lucky golden sparkles!
            plot(&g, [(16, 14), (15, 24), (16, 35)], "A")
            return
        }

        let stride = f.walking ? phase * 2.8 : phase * 1.1
        let bob = f.walking ? abs(sin(stride)) * 1.3 : sin(phase * 1.0) * 0.4
        let cx = 22.0 + peekDx
        let cy = 32.5 - bob + (isSniff ? 1.5 : 0)

        // Curly spring pig tail!
        drawCurlyPigTail(&g, x: cx - 10.5, y: cy - 0.5, phase: phase)

        // Sturdy little far trotters
        let sA = f.walking ? sin(stride) * 2.4 : 0
        let sB = f.walking ? sin(stride + .pi) * 2.4 : 0
        drawCapsule(&g, x0: cx - 6.0, y0: cy + 5.5, x1: cx - 6.0 + sB, y1: groundY, r: 1.5, fill: "S", hi: "B")
        drawCapsule(&g, x0: cx + 5.5, y0: cy + 5.5, x1: cx + 5.5 + sA, y1: groundY, r: 1.5, fill: "S", hi: "B")

        // Plump rosy barrel body
        drawShadedEllipse(&g, cx: cx, cy: cy, rx: 10.8, ry: 7.4, base: "B", hi: "W", shade: "S")
        drawShadedEllipse(&g, cx: cx + 0.5, cy: cy + 3.5, rx: 7.2, ry: 2.8, base: "W", hi: "W", shade: "B", outlined: false)

        // Sturdy little near trotters
        let tapY = (f.typing && f.typingRight) ? -1.8 : 0.0
        drawCapsule(&g, x0: cx - 4.5, y0: cy + 6.0, x1: cx - 4.5 + sA, y1: groundY, r: 1.6, fill: "B", hi: "W")
        drawCapsule(&g, x0: cx + 7.0, y0: cy + 6.0, x1: cx + 7.0 + sB, y1: groundY + tapY, r: 1.6, fill: "B", hi: "W")
        set(&g, Int(groundY), Int(round(cx - 4.5 + sA)), "O")
        set(&g, Int(groundY + tapY), Int(round(cx + 7.0 + sB)), "O")

        // Floppy folded pig ears
        let earBob = sin(phase * 2.6) * 0.7
        drawShadedEllipse(&g, cx: cx + 6.0, cy: cy - 6.5 + earBob, rx: 2.6, ry: 2.2, base: "S", hi: "B", shade: "S")
        drawShadedEllipse(&g, cx: cx + 9.0, cy: cy - 6.0 - earBob, rx: 2.5, ry: 2.0, base: "B", hi: "W", shade: "S")

        // Flat oval upturned pig snout!
        let snuffle = isSniff ? sin(phase * 6.0) * 1.1 : (f.typing ? sin(phase * 5.0) * 0.6 : 0)
        let snoutX = cx + 11.5
        let snoutY = cy + (isSniff ? 4.2 : 0.5) + snuffle + peekDy * 0.7
        drawPigSnout(&g, x: snoutX, y: snoutY)

        // Rosy blush cheek & eye
        set(&g, Int(round(cy + 1.5)), Int(round(cx + 8.5)), "P")
        if f.happy || isApple {
            drawHappyEye(&g, cx: Int(round(cx + 7.5)), cy: Int(round(cy - 1.8 + (isSniff ? 2.0 : 0))))
        } else if blink {
            drawClosedEye(&g, cx: Int(round(cx + 7.5)), cy: Int(round(cy - 1.8 + (isSniff ? 2.0 : 0))))
        } else {
            drawBrightEye(&g, cx: Int(round(cx + 7.5)), cy: Int(round(cy - 1.8 + (isSniff ? 2.0 : 0))), blink: false)
        }

        if isSniff {
            // Lucky gold sparkles popping up from ground!
            let sp = Int(phase * 4) % 3
            set(&g, Int(groundY) - 2 - sp, Int(round(snoutX + 3.5)), "A")
            set(&g, Int(groundY) - 1, Int(round(snoutX + 5.5 - Double(sp))), "G")
        } else if isApple {
            // Crisp bright red apple!
            let ax = Int(round(snoutX + 3.5)), ay = Int(round(groundY - 2.5 + sin(phase * 4.0) * 0.6))
            drawShadedCircle(&g, cx: Double(ax), cy: Double(ay), r: 2.4, base: "R", hi: "P", shade: "R")
            set(&g, ay - 3, ax, "G"); set(&g, ay - 3, ax + 1, "G")
        }
    }

    private static func drawCurlyPigTail(_ g: inout [[Character]], x: Double, y: Double, phase: Double) {
        let bounce = sin(phase * 3.0) * 0.8
        drawTube(&g, points: [(x, y), (x - 2.5, y - 1.5 + bounce), (x - 3.5, y + 0.5 + bounce), (x - 2.0, y + 1.2 + bounce), (x - 4.0, y - 0.5 + bounce)], r: 0.75, fill: "P", hi: "W", outline: "O")
    }

    private static func drawPigSnout(_ g: inout [[Character]], x: Double, y: Double) {
        drawShadedEllipse(&g, cx: x, cy: y, rx: 2.4, ry: 2.9, base: "P", hi: "W", shade: "S")
        let ix = Int(round(x)), iy = Int(round(y))
        set(&g, iy, ix, "O"); set(&g, iy, ix + 1, "O")
    }

    // MARK: - 12. 踏星腾跃 / 御云飞姿 (Signature D — Graceful Celestial Motion for All 11 Zodiacs)

    private static func renderCelestialLeap(_ g: inout [[Character]], theme: PixelPetTheme, phase: Double) {
        let bob = sin(phase * 2.2) * 2.4
        let sway = sin(phase * 1.6) * 1.4

        // Soft drifting celestial starlight mist under the soaring zodiac spirit
        drawStarCloud(&g, cx: 14.0 - sway, cy: 40.5, scale: 0.85, goldRim: theme == .zodiacMonkey || theme == .zodiacPig)
        drawStarCloud(&g, cx: 34.0 + sway, cy: 39.5, scale: 0.92, goldRim: theme == .zodiacMonkey || theme == .zodiacPig)

        switch theme {
        case .zodiacRat:
            // 踏星轻跃：凌空舒展轻跃向悬空金星
            let cy = 26.0 - bob
            var tailPts: [(Double, Double)] = []
            for i in 0...9 {
                let u = Double(i) / 9.0
                tailPts.append((13.0 - u * 9.5, cy + 2.5 + sin(phase * 3.0 - u * 3.2) * 2.2 + u * 4.0))
            }
            drawTube(&g, points: tailPts, r: 0.75, fill: "P", hi: "W", outline: "O")
            drawCapsule(&g, x0: 15, y0: cy + 3, x1: 9.5, y1: cy + 8.5, r: 1.2, fill: "P", hi: "W")
            drawShadedEllipse(&g, cx: 21.5, cy: cy, rx: 9.2, ry: 4.8, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 22.5, cy: cy + 2.2, rx: 6.0, ry: 1.8, base: "W", hi: "W", shade: "M", outlined: false)
            drawCapsule(&g, x0: 27, y0: cy + 1.5, x1: 34.5, y1: cy - 1.5, r: 1.2, fill: "P", hi: "W")
            drawShadedCircle(&g, cx: 27.5, cy: cy - 6.0, r: 3.4, base: "S", hi: "B", shade: "S")
            drawCircleFill(&g, cx: 27.8, cy: cy - 5.8, r: 1.8, ch: "P")
            drawShadedEllipse(&g, cx: 30.5, cy: cy - 2.0, rx: 5.8, ry: 3.8, base: "B", hi: "L", shade: "S")
            drawShadedCircle(&g, cx: 29.2, cy: cy - 6.2, r: 3.6, base: "B", hi: "L", shade: "S")
            drawCircleFill(&g, cx: 29.6, cy: cy - 6.0, r: 2.1, ch: "P")
            set(&g, Int(round(cy - 1.5)), 36, "P")
            drawHappyEye(&g, cx: 32, cy: Int(round(cy - 2.8)))
            drawGlowingStar(&g, cx: 41, cy: Int(round(cy - 5.0 + sin(phase * 3.2) * 1.5)), phase: phase)

        case .zodiacOx:
            // 瑞牛踏云奔腾：四蹄踏星云腾空飞跃，双角生辉
            let cy = 24.5 - bob * 0.85
            let tailSway = sin(phase * 2.8) * 2.6
            drawTube(&g, points: [(11, cy - 1), (7, cy + 2), (5 + tailSway, cy + 6)], r: 0.85, fill: "S", hi: "B", outline: "O")
            drawLimb(&g, x0: 14, y0: cy + 4, x1: 10, y1: cy + 8, x2: 7, y2: cy + 11, rUpper: 2.0, rLower: 1.5, body: "S", hi: "B", foot: "O")
            drawLimb(&g, x0: 27, y0: cy + 3, x1: 32, y1: cy + 5, x2: 36, y2: cy + 2.5, rUpper: 2.0, rLower: 1.5, body: "S", hi: "B", foot: "O")
            drawShadedEllipse(&g, cx: 21.5, cy: cy, rx: 10.8, ry: 6.4, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 25.5, cy: cy - 2.8, rx: 5.8, ry: 4.4, base: "B", hi: "L", shade: "S", outlined: false)
            drawLimb(&g, x0: 15.5, y0: cy + 4.5, x1: 12, y1: cy + 8.5, x2: 9.5, y2: cy + 12, rUpper: 2.1, rLower: 1.5, body: "B", hi: "L", foot: "O")
            drawLimb(&g, x0: 28.5, y0: cy + 3.5, x1: 33.5, y1: cy + 6.0, x2: 38.0, y2: cy + 4.0, rUpper: 2.1, rLower: 1.5, body: "B", hi: "L", foot: "O")
            drawOxHead(&g, hx: 32.5, hy: cy - 3.5, tilt: -0.22, phase: phase, blink: false, happy: false, bellowing: false, chewing: false)
            if Int(phase * 4) % 2 == 0 {
                set(&g, Int(round(cy - 14.0)), 32, "W")
                set(&g, Int(round(cy - 13.5)), 36, "K")
            }

        case .zodiacTiger:
            // 飞虎越星涧：修长虎身凌空飞扑，长尾划出璀璨星弧
            let cy = 24.0 - bob
            var tailPts: [(Double, Double)] = []
            for i in 0...9 {
                let u = Double(i) / 9.0
                tailPts.append((12.0 - u * 8.5, cy - 1.0 + sin(phase * 3.0 - u * 3.2) * 2.5 - u * 4.0))
            }
            drawTube(&g, points: tailPts, r: 1.2, fill: "B", hi: "L", outline: "O", stripeEvery: 2, stripeCh: "S")
            drawLimb(&g, x0: 14, y0: cy + 3, x1: 9.5, y1: cy + 6.5, x2: 6.5, y2: cy + 10.5, rUpper: 1.8, rLower: 1.3, body: "S", hi: "B", foot: "W")
            drawLimb(&g, x0: 27, y0: cy + 1, x1: 33, y1: cy + 1.5, x2: 38, y2: cy - 1.5, rUpper: 1.8, rLower: 1.3, body: "S", hi: "B", foot: "W")
            drawTube(&g, points: [(13, cy + 2), (21, cy - 1), (29, cy - 2.5)], r: 4.5, fill: "B", hi: "L", outline: "O")
            drawTigerStripes(&g, cx: 21, cy: cy - 3.5, spanX: 8, height: 4)
            drawLimb(&g, x0: 15.5, y0: cy + 3.5, x1: 11.5, y1: cy + 7.5, x2: 8.5, y2: cy + 11.5, rUpper: 1.9, rLower: 1.4, body: "B", hi: "L", foot: "W")
            drawLimb(&g, x0: 28.5, y0: cy + 1.5, x1: 34.5, y1: cy + 3.0, x2: 39.5, y2: cy + 0.5, rUpper: 1.9, rLower: 1.4, body: "B", hi: "L", foot: "W")
            drawTigerHead(&g, hx: 32.5, hy: cy - 5.0, phase: phase, blink: false, happy: false, roaring: true)
            for k in 0..<5 {
                let sx = Int(round(8.0 + Double(k) * 5.0))
                let sy = Int(round(cy + 12.0 - sin(Double(k) * 0.7) * 3.0))
                set(&g, sy, sx, k % 2 == 0 ? "A" : "K")
            }

        case .zodiacRabbit:
            // 玉兔奔月：修长腾空跃向一轮明月，长耳飘扬
            let cy = 24.5 - bob
            let mx = 39, my = 11
            plot(&g, [
                (my - 3, mx), (my - 3, mx + 1),
                (my - 2, mx - 1), (my - 2, mx),
                (my - 1, mx - 2), (my - 1, mx - 1),
                (my, mx - 2), (my, mx - 1),
                (my + 1, mx - 1), (my + 1, mx),
                (my + 2, mx), (my + 2, mx + 1)
            ], "A")
            set(&g, my - 1, mx - 2, "W")

            drawShadedCircle(&g, cx: 12.0, cy: cy + 3.5, r: 2.9, base: "W", hi: "W", shade: "M")
            drawCapsule(&g, x0: 15, y0: cy + 4.5, x1: 8.5, y1: cy + 9.5, r: 1.5, fill: "B", hi: "W")
            drawTube(&g, points: [(14, cy + 3), (21, cy), (27, cy - 3)], r: 4.8, fill: "B", hi: "W", outline: "O")
            drawCapsule(&g, x0: 27, y0: cy - 0.5, x1: 33.5, y1: cy - 3.5, r: 1.3, fill: "B", hi: "W")
            let earFlow = sin(phase * 3.0) * 1.2
            drawRabbitEar(&g, x0: 26.5, y0: cy - 7.5, x1: 16.5, y1: cy - 11.5 + earFlow)
            drawRabbitEar(&g, x0: 29.0, y0: cy - 7.5, x1: 19.5, y1: cy - 13.0 - earFlow)
            drawShadedEllipse(&g, cx: 29.5, cy: cy - 5.5, rx: 5.2, ry: 4.1, base: "B", hi: "W", shade: "M")
            set(&g, Int(round(cy - 5.0)), 35, "P")
            drawHappyEye(&g, cx: 31, cy: Int(round(cy - 6.2)))
            let pOff = Int(phase * 3) % 3
            set(&g, Int(round(cy + 4.0)) - pOff, 14, "A")
            set(&g, Int(round(cy - 1.0)) + pOff, 10, "P")
            set(&g, Int(round(cy + 7.0)) - pOff, 22, "K")

        case .zodiacSnake:
            // 腾蛇乘雾：S 形凌空盘游，穿梭祥云星雾之间
            let count = 34
            var nodes: [(Double, Double, Double)] = []
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let x = 7.0 + t * 28.0
                let wave = sin(t * .pi * 2.4 - phase * 2.4) * (5.2 - t * 1.4)
                let lift = -sin(t * .pi) * 6.0 - t * 6.0
                let y = 31.5 + wave + lift - bob * 0.5
                let r = 0.95 + sin(min(1.0, t * 1.25) * .pi * 0.75) * 2.0
                nodes.append((x, y, r))
            }
            drawSerpentSpine(&g, nodes: nodes, phase: phase)
            drawStarCloud(&g, cx: 21.0, cy: 29.0 + sin(phase) * 1.0, scale: 0.78, goldRim: false)
            let head = nodes.last!
            drawSnakeHead(&g, hx: head.0 + 1.5, hy: head.1, phase: phase, blink: false, happy: false, tongueOut: true, flaredHood: true)
            drawGlowingStar(&g, cx: Int(round(min(44, head.0 + 9.0))), cy: Int(round(max(6, head.1 - 3.0))), phase: phase)

        case .zodiacHorse:
            // 天马行空：四蹄凌空舒展飞驰，鬃尾流霞如星河
            let cy = 23.0 - bob
            let tailWave = sin(phase * 3.8) * 2.5
            drawTube(&g, points: [(12, cy - 1), (7, cy + 1 + tailWave * 0.5), (4, cy + 4 + tailWave)], r: 1.7, fill: "S", hi: "S", outline: "O")
            let gal = sin(phase * 3.6) * 2.2
            drawLimb(&g, x0: 14, y0: cy + 3, x1: 9.5, y1: cy + 6.5, x2: 6.0 - gal, y2: cy + 10.0, rUpper: 1.7, rLower: 1.1, body: "S", hi: "B", foot: "O")
            drawLimb(&g, x0: 27, y0: cy + 2, x1: 32.5, y1: cy + 4.5, x2: 37.5 + gal, y2: cy + 1.5, rUpper: 1.7, rLower: 1.1, body: "S", hi: "B", foot: "O")
            drawShadedEllipse(&g, cx: 21.5, cy: cy, rx: 9.8, ry: 4.9, base: "B", hi: "L", shade: "S")
            drawLimb(&g, x0: 15.5, y0: cy + 3.5, x1: 11.5, y1: cy + 7.5, x2: 8.5 + gal, y2: cy + 11.5, rUpper: 1.8, rLower: 1.2, body: "B", hi: "L", foot: "O")
            drawLimb(&g, x0: 28.5, y0: cy + 2.5, x1: 34.0, y1: cy + 5.5, x2: 39.5 - gal, y2: cy + 3.5, rUpper: 1.8, rLower: 1.2, body: "B", hi: "L", foot: "O")
            drawTube(&g, points: [(28.5, cy - 1.0), (32.0, cy - 6.5), (34.0, cy - 11.0)], r: 2.8, fill: "B", hi: "L", outline: "O")
            drawHorseMane(&g, pts: [(31.0, cy - 10.5), (28.5, cy - 6.5), (26.5, cy - 3.0)], phase: phase * 1.8)
            drawHorseHead(&g, hx: 35.5, hy: cy - 11.5, tilt: 0.05, phase: phase, blink: false, happy: false, neighing: true)
            let sw = Int(phase * 6) % 5
            plot(&g, [(Int(round(cy - 6)), 6 + sw), (Int(round(cy - 6)), 8 + sw), (Int(round(cy + 2)), 4 + sw)], "K")
            plot(&g, [(Int(round(cy - 2)), 9 - sw / 2), (Int(round(cy + 8)), 14 + sw)], "A")

        case .zodiacGoat:
            // 瑞羊踏云漫步：祥云托蹄，蓬松羊毛轻盈漂浮于星海
            let cy = 24.5 - bob * 0.9
            drawStarCloud(&g, cx: 22.0, cy: cy + 11.0, scale: 1.25, goldRim: false)
            let lift = sin(phase * 2.8) * 1.6
            drawLimb(&g, x0: 15, y0: cy + 4, x1: 14, y1: cy + 7.5, x2: 13.5, y2: cy + 10.0 + lift, rUpper: 1.4, rLower: 1.1, body: "S", hi: "S", foot: "O")
            drawLimb(&g, x0: 26, y0: cy + 4, x1: 27, y1: cy + 7.5, x2: 28.0, y2: cy + 10.0 - lift, rUpper: 1.4, rLower: 1.1, body: "S", hi: "S", foot: "O")
            drawShadedCircle(&g, cx: 11.0, cy: cy - 0.5, r: 2.5, base: "W", hi: "W", shade: "S")
            drawWoolCloudBody(&g, cx: 21.5, cy: cy, rx: 9.8, ry: 6.0)
            drawLimb(&g, x0: 17, y0: cy + 4.5, x1: 16.5, y1: cy + 8.0, x2: 16.0, y2: cy + 10.5 - lift, rUpper: 1.5, rLower: 1.1, body: "B", hi: "W", foot: "O")
            drawLimb(&g, x0: 27.5, y0: cy + 4.5, x1: 29.0, y1: cy + 7.5, x2: 30.5, y2: cy + 9.5 + lift, rUpper: 1.5, rLower: 1.1, body: "B", hi: "W", foot: "O")
            drawGoatHead(&g, hx: 32.0, hy: cy - 3.2, phase: phase, blink: false, happy: true, chewing: false)
            drawGlowingStar(&g, cx: 12, cy: Int(round(cy - 10.0)), phase: phase)
            drawGlowingStar(&g, cx: 38, cy: Int(round(cy - 11.0)), phase: phase + 1.5)

        case .zodiacMonkey:
            // 筋斗腾云：脚踏金色筋斗云，金箍棒星光旋舞
            let cy = 24.5 - bob
            drawStarCloud(&g, cx: 23.0, cy: cy + 11.5, scale: 1.32, goldRim: true)
            let ang = phase * 3.2
            for step in -9...9 {
                let sx = Int(round(23.5 + cos(ang) * Double(step)))
                let sy = Int(round(cy - 2.0 + sin(ang) * Double(step) * 0.35))
                set(&g, sy, sx, abs(step) >= 7 ? "A" : "R")
            }
            drawTube(&g, points: [(18, cy + 4), (11, cy + 2), (8, cy - 5 + sway), (12, cy - 10 + sway)], r: 1.1, fill: "B", hi: "L", outline: "O")
            drawLimb(&g, x0: 20, y0: cy + 4, x1: 18, y1: cy + 7.5, x2: 19, y2: cy + 10.0, rUpper: 1.6, rLower: 1.3, body: "S", hi: "B", foot: "W")
            drawLimb(&g, x0: 25, y0: cy + 4, x1: 27, y1: cy + 7.5, x2: 27, y2: cy + 10.0, rUpper: 1.6, rLower: 1.3, body: "B", hi: "L", foot: "W")
            drawShadedEllipse(&g, cx: 23.0, cy: cy + 0.5, rx: 5.5, ry: 6.4, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 24.6, cy: cy + 1.2, rx: 3.2, ry: 4.4, base: "W", hi: "W", shade: "W", outlined: false)
            drawMonkeyHead(&g, hx: 24.5, hy: cy - 8.0, blink: false, happy: true, headband: true)
            drawLimb(&g, x0: 26.5, y0: cy - 1.5, x1: 31.5, y1: cy - 3.5, x2: 29.0, y2: cy - 11.0, rUpper: 1.4, rLower: 1.2, body: "B", hi: "L", foot: "W")

        case .zodiacRooster:
            // 金鸡凌风展翅：双翅舒展御风滑翔，五彩锦羽生辉
            let cy = 24.0 - bob
            let flap = sin(phase * 5.0) * 4.5
            drawTube(&g, points: [(22, cy - 2), (16, cy - 8 - flap * 0.5), (12, cy - 10 - flap)], r: 2.2, fill: "S", hi: "A", outline: "O")
            drawRoosterTail(&g, x: 14.5, y: cy - 0.5, phase: phase * 1.4)
            drawBirdLeg(&g, x0: 21, y0: cy + 5, x1: 18, y1: cy + 9)
            drawBirdLeg(&g, x0: 24, y0: cy + 5, x1: 22, y1: cy + 9.5)
            drawShadedEllipse(&g, cx: 23.0, cy: cy, rx: 8.6, ry: 5.6, base: "B", hi: "W", shade: "M")
            drawTube(&g, points: [(23, cy), (18, cy - 4 + flap * 0.5), (14, cy - 2 + flap)], r: 2.5, fill: "S", hi: "W", outline: "O")
            drawTube(&g, points: [(28.5, cy - 1.5), (31.5, cy - 7.5)], r: 2.8, fill: "S", hi: "A", outline: "O")
            drawRoosterHead(&g, hx: 32.5, hy: cy - 9.0, phase: phase, blink: false, happy: true, crowing: true)
            let fOff = Int(phase * 3) % 4
            set(&g, Int(round(cy + 8.0)) + fOff, 14, "R")
            set(&g, Int(round(cy + 6.0)) + fOff, 26, "A")
            set(&g, Int(round(cy + 9.0)) - fOff, 32, "G")

        case .zodiacDog:
            // 天犬逐流星：柴犬欢快凌空飞跃追逐璀璨流星
            let cy = 25.0 - bob
            let wag = sin(phase * 6.5) * 2.4
            drawShibaTail(&g, x: 12.5, y: cy - 2.5, wag: wag)
            drawLimb(&g, x0: 15, y0: cy + 3, x1: 10.5, y1: cy + 7, x2: 8.0, y2: cy + 10.5, rUpper: 1.7, rLower: 1.2, body: "S", hi: "B", foot: "W")
            drawLimb(&g, x0: 27, y0: cy + 2, x1: 32, y1: cy + 3, x2: 36.5, y2: cy + 0.5, rUpper: 1.7, rLower: 1.2, body: "S", hi: "B", foot: "W")
            drawShadedEllipse(&g, cx: 21.5, cy: cy, rx: 9.0, ry: 5.0, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 22.8, cy: cy + 2.8, rx: 6.2, ry: 1.8, base: "W", hi: "W", shade: "W", outlined: false)
            drawTube(&g, points: [(27.0, cy - 2.5), (30.5, cy + 1.0)], r: 0.95, fill: "R", hi: "R", outline: "O")
            set(&g, Int(round(cy + 2.0)), 31, "A")
            drawLimb(&g, x0: 16.5, y0: cy + 3.5, x1: 12.5, y1: cy + 8, x2: 10.0, y2: cy + 11.5, rUpper: 1.8, rLower: 1.3, body: "B", hi: "L", foot: "W")
            drawLimb(&g, x0: 28.0, y0: cy + 2.5, x1: 33.5, y1: cy + 4.0, x2: 38.0, y2: cy + 2.0, rUpper: 1.8, rLower: 1.3, body: "B", hi: "L", foot: "W")
            drawDogHead(&g, hx: 31.5, hy: cy - 5.2, phase: phase, blink: false, happy: true, panting: true, bone: false)
            let sx = 42, sy = Int(round(cy - 6.0 + sin(phase * 3.0) * 1.5))
            drawGlowingStar(&g, cx: sx, cy: sy, phase: phase)
            set(&g, sy + 1, sx - 2, "K"); set(&g, sy + 2, sx - 4, "A")

        case .zodiacPig:
            // 福猪御云游：乘着金色祥云悠然漂浮，星光元宝环绕
            let cy = 24.5 - bob * 0.85
            drawStarCloud(&g, cx: 22.5, cy: cy + 9.5, scale: 1.35, goldRim: true)
            drawCurlyPigTail(&g, x: 11.5, y: cy - 0.5, phase: phase * 1.4)
            let kick = sin(phase * 4.5) * 1.4
            drawCapsule(&g, x0: 16, y0: cy + 5.5, x1: 15, y1: cy + 9.0 + kick, r: 1.5, fill: "B", hi: "W")
            drawCapsule(&g, x0: 28, y0: cy + 5.5, x1: 29, y1: cy + 9.0 - kick, r: 1.5, fill: "B", hi: "W")
            drawShadedEllipse(&g, cx: 22.0, cy: cy, rx: 10.4, ry: 7.0, base: "B", hi: "W", shade: "S")
            drawShadedEllipse(&g, cx: 22.5, cy: cy + 3.2, rx: 6.8, ry: 2.5, base: "W", hi: "W", shade: "B", outlined: false)
            drawShadedEllipse(&g, cx: 28.0, cy: cy - 6.2, rx: 2.5, ry: 2.0, base: "S", hi: "B", shade: "S")
            drawShadedEllipse(&g, cx: 30.8, cy: cy - 5.8, rx: 2.4, ry: 1.9, base: "B", hi: "W", shade: "S")
            drawPigSnout(&g, x: 33.5, y: cy + 0.4)
            set(&g, Int(round(cy + 1.5)), 30, "P")
            drawHappyEye(&g, cx: 29, cy: Int(round(cy - 1.8)))
            drawGlowingStar(&g, cx: 11, cy: Int(round(cy - 9.0)), phase: phase)
            drawGlowingStar(&g, cx: 38, cy: Int(round(cy - 10.0)), phase: phase + 1.2)

        case .zodiacDragon:
            break
        }
    }

    // MARK: - 13. 星宿显圣 (Signature E — Bespoke Stargazing Pose + 28 Lunar Mansions Constellation Resonance)

    private static func renderStarMansionAscension(_ g: inout [[Character]], theme: PixelPetTheme, phase: Double) {
        let breathe = sin(phase * 1.6) * 0.7
        let sway = sin(phase * 1.2) * 0.9

        // Luminous astral ritual ring on the ground beneath the stargazing zodiac (64x64)
        for i in 0..<24 {
            let a = Double(i) * (.pi * 2.0 / 24.0) + phase * 0.6
            let rx = Int(round(32.0 + cos(a) * 20.5))
            let ry = Int(round(56.0 + sin(a) * 3.5))
            if g.indices.contains(ry) && g[ry].indices.contains(rx) && (g[ry][rx] == "." || g[ry][rx] == "N") {
                g[ry][rx] = (i % 2 == 0) ? "K" : "A"
            }
        }

        // Bespoke poised stargazing / astral-communion stance for each of the 11 zodiacs
        switch theme {
        case .zodiacRat:
            // 虚日鼠·仰星祈瑞：直立端坐，双爪高举托接星辉，长尾弯成新月
            var tailPts: [(Double, Double)] = []
            for i in 0...7 {
                let u = Double(i) / 7.0
                tailPts.append((18.0 - u * 10.5, 40.0 - sin(u * .pi * 1.1) * 5.0 - u * 3.5))
            }
            drawTube(&g, points: tailPts, r: 0.75, fill: "P", hi: "W", outline: "O")
            drawCapsule(&g, x0: 19, y0: 41.2, x1: 27, y1: 41.2, r: 1.3, fill: "P", hi: "W")
            drawShadedEllipse(&g, cx: 23.0, cy: 33.5 + breathe * 0.5, rx: 6.0, ry: 7.4, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 25.0, cy: 34.0 + breathe * 0.5, rx: 3.3, ry: 5.0, base: "W", hi: "W", shade: "M", outlined: false)
            let hx = 24.5, hy = 23.0 + breathe
            drawShadedCircle(&g, cx: hx - 4.0, cy: hy - 4.2, r: 3.4, base: "S", hi: "B", shade: "S")
            drawCircleFill(&g, cx: hx - 3.6, cy: hy - 4.0, r: 1.8, ch: "P")
            drawShadedEllipse(&g, cx: hx + 1.0, cy: hy, rx: 5.8, ry: 4.1, base: "B", hi: "L", shade: "S")
            drawShadedCircle(&g, cx: hx - 1.2, cy: hy - 4.6, r: 3.7, base: "B", hi: "L", shade: "S")
            drawCircleFill(&g, cx: hx - 0.8, cy: hy - 4.4, r: 2.1, ch: "P")
            set(&g, Int(round(hy - 1.0)), Int(round(hx + 6.8)), "P")
            drawBrightEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 1.5)), blink: false)
            // Both tiny paws raised upward cradling a glowing star mote
            drawCapsule(&g, x0: 25.5, y0: 30.5, x1: 31.0, y1: 24.0 + breathe, r: 1.1, fill: "P", hi: "W")
            drawCapsule(&g, x0: 22.0, y0: 30.5, x1: 28.5, y1: 24.5 + breathe, r: 1.1, fill: "P", hi: "W")
            drawGlowingStar(&g, cx: 33, cy: Int(round(20.0 + breathe)), phase: phase)

        case .zodiacOx:
            // 牛金牛·承星镇宇：稳立星台，昂首望天，双角尖端闪耀星芒
            let cy = 30.0 + breathe * 0.4
            drawTube(&g, points: [(11, cy - 1), (8, cy + 3), (7 + sway, cy + 8)], r: 0.85, fill: "S", hi: "B", outline: "O")
            drawLimb(&g, x0: 15, y0: cy + 4, x1: 14.5, y1: cy + 8.5, x2: 14.5, y2: groundY, rUpper: 2.1, rLower: 1.5, body: "S", hi: "B", foot: "O")
            drawLimb(&g, x0: 27, y0: cy + 4, x1: 27.5, y1: cy + 8.5, x2: 28.0, y2: groundY, rUpper: 2.2, rLower: 1.5, body: "S", hi: "B", foot: "O")
            drawShadedEllipse(&g, cx: 21.5, cy: cy, rx: 11.0, ry: 6.8, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 26.0, cy: cy - 3.2, rx: 6.0, ry: 4.8, base: "B", hi: "L", shade: "S", outlined: false)
            drawLimb(&g, x0: 16.5, y0: cy + 4.5, x1: 16.0, y1: cy + 9.0, x2: 16.0, y2: groundY, rUpper: 2.2, rLower: 1.6, body: "B", hi: "L", foot: "O")
            drawLimb(&g, x0: 28.5, y0: cy + 4.0, x1: 29.5, y1: cy + 8.5, x2: 30.5, y2: groundY, rUpper: 2.2, rLower: 1.6, body: "B", hi: "L", foot: "O")
            drawOxHead(&g, hx: 32.5, hy: cy - 5.2, tilt: -0.35, phase: phase, blink: false, happy: false, bellowing: false, chewing: false)
            drawGlowingStar(&g, cx: 32, cy: Int(round(cy - 16.0)), phase: phase)
            drawGlowingStar(&g, cx: 36, cy: Int(round(cy - 15.5)), phase: phase + 1.4)

        case .zodiacTiger:
            // 尾火虎·啸月引星：威严端坐，昂首望穹，虎尾高扬如火炬
            let cy = 32.5 + breathe * 0.4
            var tailPts: [(Double, Double)] = []
            for i in 0...8 {
                let u = Double(i) / 8.0
                tailPts.append((15.0 - u * 7.5, 39.0 - u * 16.5 + sin(phase * 1.8 - u * 2.5) * 1.6))
            }
            drawTube(&g, points: tailPts, r: 1.2, fill: "B", hi: "L", outline: "O", stripeEvery: 2, stripeCh: "S")
            drawShadedEllipse(&g, cx: 19.5, cy: 36.5, rx: 6.2, ry: 5.5, base: "B", hi: "L", shade: "B")
            drawShadedEllipse(&g, cx: 23.5, cy: cy, rx: 6.8, ry: 7.5, base: "B", hi: "L", shade: "B")
            drawTigerStripes(&g, cx: 22.5, cy: cy - 3.0, spanX: 6, height: 5)
            drawShadedEllipse(&g, cx: 26.8, cy: cy + 1.0, rx: 3.4, ry: 5.2, base: "W", hi: "W", shade: "M", outlined: false)
            drawLimb(&g, x0: 26.5, y0: cy + 2.5, x1: 28.0, y1: 37.5, x2: 29.0, y2: groundY, rUpper: 1.9, rLower: 1.5, body: "B", hi: "L", foot: "W")
            drawTigerHead(&g, hx: 26.5, hy: 20.5 + breathe, phase: phase, blink: false, happy: false, roaring: false)
            drawGlowingStar(&g, cx: 27, cy: 14, phase: phase)

        case .zodiacRabbit:
            // 房日兔·桂影映星：端坐举爪捧月，长耳承接星河清辉
            drawShadedCircle(&g, cx: 15.5, cy: 37.8, r: 3.0, base: "W", hi: "W", shade: "M")
            drawCapsule(&g, x0: 19, y0: 41.2, x1: 27.5, y1: 41.2, r: 1.6, fill: "B", hi: "W")
            drawShadedEllipse(&g, cx: 22.5, cy: 33.5 + breathe * 0.4, rx: 6.4, ry: 7.8, base: "B", hi: "W", shade: "M")
            drawShadedEllipse(&g, cx: 25.0, cy: 34.0 + breathe * 0.4, rx: 3.4, ry: 5.4, base: "W", hi: "W", shade: "W", outlined: false)
            let hx = 24.5, hy = 23.5 + breathe
            drawRabbitEar(&g, x0: hx - 2.2, y0: hy - 3.5, x1: hx - 5.2, y1: hy - 12.0)
            drawRabbitEar(&g, x0: hx + 1.2, y0: hy - 3.5, x1: hx + 4.0, y1: hy - 12.2)
            drawShadedEllipse(&g, cx: hx + 0.5, cy: hy, rx: 5.4, ry: 4.3, base: "B", hi: "W", shade: "M")
            set(&g, Int(round(hy + 0.2)), Int(round(hx + 5.6)), "P")
            drawRubyEye(&g, cx: Int(round(hx + 2.2)), cy: Int(round(hy - 1.2)), blink: false)
            drawCapsule(&g, x0: 25.0, y0: 30.5, x1: 31.5, y1: 25.5 + breathe, r: 1.3, fill: "B", hi: "W")
            drawGlowingStar(&g, cx: 34, cy: Int(round(21.5 + breathe)), phase: phase)

        case .zodiacSnake:
            // 翼火蛇·盘星吐翠：灵蛇高盘如柱，翠兜舒展仰望翼宿
            var nodes: [(Double, Double, Double)] = []
            let count = 34
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let x: Double
                let y: Double
                if t < 0.55 {
                    let u = t / 0.55
                    let ang = u * .pi * 2.2 + 0.3
                    x = 23.5 + cos(ang) * (12.0 - u * 4.5)
                    y = 40.0 + sin(ang) * (3.2 - u * 0.8) - u * 3.5
                } else {
                    let u = (t - 0.55) / 0.45
                    x = 24.5 + sin(u * .pi * 1.1) * 2.6 + sway * u
                    y = 36.0 - u * 20.5
                }
                let r = 1.0 + sin(min(1.0, t * 1.25) * .pi * 0.75) * 1.9
                nodes.append((x, y, r))
            }
            drawSerpentSpine(&g, nodes: nodes, phase: phase)
            let head = nodes.last!
            drawSnakeHead(&g, hx: head.0 + 1.2, hy: head.1, phase: phase, blink: false, happy: false, tongueOut: true, flaredHood: true)
            drawGlowingStar(&g, cx: Int(round(head.0 + 6.5)), cy: Int(round(head.1 - 3.5)), phase: phase)

        case .zodiacHorse:
            // 星日马·昂首望河汉：俊马驻足星云，微扬前蹄，引颈仰望星宿
            let cy = 29.0 + breathe * 0.4
            drawTube(&g, points: [(12, cy - 1), (8, cy + 2), (6.5 + sway, cy + 7.5), (7.5 + sway, cy + 11.5)], r: 1.65, fill: "S", hi: "S", outline: "O")
            drawLimb(&g, x0: 14.5, y0: cy + 3, x1: 13.5, y1: cy + 8.5, x2: 14.0, y2: groundY, rUpper: 1.7, rLower: 1.1, body: "S", hi: "B", foot: "O")
            drawLimb(&g, x0: 27.0, y0: cy + 3, x1: 28.0, y1: cy + 8.5, x2: 28.5, y2: groundY, rUpper: 1.7, rLower: 1.1, body: "S", hi: "B", foot: "O")
            drawShadedEllipse(&g, cx: 21.5, cy: cy, rx: 9.6, ry: 5.1, base: "B", hi: "L", shade: "S")
            drawLimb(&g, x0: 16.0, y0: cy + 3.5, x1: 15.0, y1: cy + 9.0, x2: 15.5, y2: groundY, rUpper: 1.8, rLower: 1.2, body: "B", hi: "L", foot: "O")
            // Gracefully raised foreleg!
            let hoofLift = 3.5 + sin(phase * 2.0) * 1.0
            drawLimb(&g, x0: 28.5, y0: cy + 3.0, x1: 33.5, y1: cy + 5.5 - hoofLift * 0.5, x2: 32.0, y2: groundY - hoofLift, rUpper: 1.8, rLower: 1.2, body: "B", hi: "L", foot: "O")
            drawTube(&g, points: [(28.0, cy - 1.0), (29.5, cy - 7.5), (30.5, cy - 13.0 + breathe)], r: 2.8, fill: "B", hi: "L", outline: "O")
            drawHorseMane(&g, pts: [(27.5, cy - 12.5 + breathe), (26.0, cy - 8.0), (25.0, cy - 3.5)], phase: phase)
            drawHorseHead(&g, hx: 32.0, hy: cy - 14.2 + breathe, tilt: -0.32, phase: phase, blink: false, happy: false, neighing: false)

        case .zodiacGoat:
            // 鬼金羊·沐星拂云：瑞羊立于星雾之上，昂首沐浴星辉
            let cy = 30.5 + breathe * 0.5
            drawStarCloud(&g, cx: 22.0, cy: 41.0, scale: 1.15, goldRim: false)
            drawLimb(&g, x0: 15.5, y0: cy + 4, x1: 15.5, y1: cy + 7.5, x2: 15.5, y2: 40.5, rUpper: 1.5, rLower: 1.1, body: "S", hi: "S", foot: "O")
            drawLimb(&g, x0: 26.5, y0: cy + 4, x1: 26.5, y1: cy + 7.5, x2: 26.5, y2: 40.5, rUpper: 1.5, rLower: 1.1, body: "S", hi: "S", foot: "O")
            drawShadedCircle(&g, cx: 11.0, cy: cy - 0.5, r: 2.5, base: "W", hi: "W", shade: "S")
            drawWoolCloudBody(&g, cx: 21.5, cy: cy, rx: 9.8, ry: 6.0)
            drawLimb(&g, x0: 17.0, y0: cy + 4.5, x1: 17.0, y1: cy + 8.0, x2: 17.0, y2: 40.5, rUpper: 1.5, rLower: 1.1, body: "B", hi: "W", foot: "O")
            drawLimb(&g, x0: 28.0, y0: cy + 4.5, x1: 28.0, y1: cy + 8.0, x2: 28.0, y2: 40.5, rUpper: 1.5, rLower: 1.1, body: "B", hi: "W", foot: "O")
            drawGoatHead(&g, hx: 31.5, hy: cy - 5.2 + breathe, phase: phase, blink: false, happy: true, chewing: false)
            drawGlowingStar(&g, cx: 27, cy: Int(round(cy - 14.0)), phase: phase)

        case .zodiacMonkey:
            // 觜火猴·揽星戏月：齐天大圣直立指天揽星，金箍生辉
            let cy = 32.0 + breathe * 0.4
            drawTube(&g, points: [(18, cy + 4), (11, cy + 1), (9, cy - 7 + sway), (13, cy - 12 + sway)], r: 1.1, fill: "B", hi: "L", outline: "O")
            drawLimb(&g, x0: 20, y0: cy + 4, x1: 19, y1: cy + 7.5, x2: 19.5, y2: groundY, rUpper: 1.6, rLower: 1.3, body: "S", hi: "B", foot: "W")
            drawLimb(&g, x0: 25, y0: cy + 4, x1: 26, y1: cy + 7.5, x2: 26.5, y2: groundY, rUpper: 1.6, rLower: 1.3, body: "B", hi: "L", foot: "W")
            drawShadedEllipse(&g, cx: 23.0, cy: cy + 0.5, rx: 5.6, ry: 6.6, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 24.6, cy: cy + 1.2, rx: 3.3, ry: 4.5, base: "W", hi: "W", shade: "W", outlined: false)
            drawMonkeyHead(&g, hx: 24.5, hy: cy - 8.5 + breathe, blink: false, happy: true, headband: true)
            // Left hand on hip, right hand reaching high to pluck a star!
            drawLimb(&g, x0: 19.5, y0: cy - 1.0, x1: 15.5, y1: cy + 1.5, x2: 19.0, y2: cy + 3.5, rUpper: 1.4, rLower: 1.2, body: "B", hi: "L", foot: "W")
            drawLimb(&g, x0: 26.5, y0: cy - 1.5, x1: 31.5, y1: cy - 5.5, x2: 33.0, y2: cy - 14.0 + breathe, rUpper: 1.4, rLower: 1.2, body: "B", hi: "L", foot: "W")
            drawGlowingStar(&g, cx: 34, cy: Int(round(cy - 16.5 + breathe)), phase: phase)

        case .zodiacRooster:
            // 昴日鸡·鸣晓唤星：金鸡引颈望昴宿，双翅微张迎曦光
            let cy = 31.5 + breathe * 0.4
            let wingPoise = 3.5 + sin(phase * 2.4) * 1.2
            drawBirdLeg(&g, x0: 21.5, y0: cy + 4.5, x1: 21.0, y1: groundY)
            drawBirdLeg(&g, x0: 25.0, y0: cy + 4.5, x1: 25.5, y1: groundY)
            drawRoosterTail(&g, x: 15.5, y: cy - 1.0, phase: phase)
            drawShadedEllipse(&g, cx: 23.0, cy: cy, rx: 8.6, ry: 6.0, base: "B", hi: "W", shade: "M")
            drawShadedEllipse(&g, cx: 21.5, cy: cy - wingPoise, rx: 5.8, ry: 3.0, base: "S", hi: "A", shade: "S")
            drawTube(&g, points: [(28.0, cy - 2.0), (29.5, cy - 11.5 + breathe)], r: 2.9, fill: "S", hi: "A", outline: "O")
            drawRoosterHead(&g, hx: 30.0, hy: cy - 13.5 + breathe, phase: phase, blink: false, happy: false, crowing: true)

        case .zodiacDog:
            // 娄金狗·守星望夜：柴犬端坐仰望星穹，项圈金铃微光闪烁
            drawShibaTail(&g, x: 15.5, y: 34.5, wag: sin(phase * 2.8) * 1.4)
            drawShadedEllipse(&g, cx: 21.5, cy: 36.2, rx: 5.6, ry: 5.4, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 24.0, cy: 32.5 + breathe * 0.4, rx: 6.2, ry: 7.2, base: "B", hi: "L", shade: "S")
            drawShadedEllipse(&g, cx: 27.0, cy: 33.0 + breathe * 0.4, rx: 3.4, ry: 5.2, base: "W", hi: "W", shade: "W", outlined: false)
            drawTube(&g, points: [(21.5, 27.5 + breathe * 0.4), (28.5, 28.5 + breathe * 0.4)], r: 1.0, fill: "R", hi: "R", outline: "O")
            set(&g, Int(round(29.8 + breathe * 0.4)), 29, "A")
            drawLimb(&g, x0: 26.5, y0: 34.0, x1: 27.5, y1: 38.0, x2: 28.5, y2: groundY, rUpper: 1.6, rLower: 1.3, body: "B", hi: "L", foot: "W")
            drawDogHead(&g, hx: 26.5, hy: 21.5 + breathe, phase: phase, blink: false, happy: false, panting: false, bone: false)
            drawGlowingStar(&g, cx: 35, cy: 17, phase: phase)

        case .zodiacPig:
            // 室火猪·聚星纳福：福猪坐立举起前蹄接福星，瑞气满满
            drawCurlyPigTail(&g, x: 14.5, y: 36.5, phase: phase)
            drawCapsule(&g, x0: 19, y0: 41.0, x1: 27, y1: 41.2, r: 1.6, fill: "B", hi: "W")
            drawShadedEllipse(&g, cx: 23.0, cy: 33.5 + breathe * 0.4, rx: 8.6, ry: 7.6, base: "B", hi: "W", shade: "S")
            drawShadedEllipse(&g, cx: 25.0, cy: 34.5 + breathe * 0.4, rx: 5.0, ry: 5.0, base: "W", hi: "W", shade: "B", outlined: false)
            // Raised happy front trotters welcoming starlight
            let lift = sin(phase * 2.8) * 1.0
            drawCapsule(&g, x0: 26.5, y0: 31.0, x1: 32.0, y1: 26.0 + lift, r: 1.5, fill: "B", hi: "W")
            drawCapsule(&g, x0: 21.0, y0: 31.0, x1: 16.5, y1: 26.5 - lift, r: 1.5, fill: "B", hi: "W")
            drawShadedEllipse(&g, cx: 21.0, cy: 23.5 + breathe, rx: 2.5, ry: 2.1, base: "S", hi: "B", shade: "S")
            drawShadedEllipse(&g, cx: 25.5, cy: 23.2 + breathe, rx: 2.4, ry: 2.0, base: "B", hi: "W", shade: "S")
            drawPigSnout(&g, x: 31.2, y: 27.0 + breathe)
            drawHappyEye(&g, cx: 27, cy: Int(round(25.2 + breathe)))
            drawGlowingStar(&g, cx: 15, cy: 21, phase: phase)
            drawGlowingStar(&g, cx: 34, cy: 20, phase: phase + 1.2)

        case .zodiacDragon:
            break
        }

        applyStarMansionResonance(&g, theme: theme, phase: phase)
    }

    private static func applyStarMansionResonance(_ g: inout [[Character]], theme: PixelPetTheme, phase: Double) {
        let logicalNodes: [(Int, Int)]
        switch theme {
        case .zodiacRat:     logicalNodes = [(7, 13), (5, 22), (8, 31), (6, 39)]           // 虚日鼠
        case .zodiacOx:      logicalNodes = [(8, 12), (5, 19), (7, 26), (4, 33), (8, 38)]  // 牛金牛
        case .zodiacTiger:   logicalNodes = [(9, 10), (6, 17), (5, 25), (7, 33), (10, 38)] // 尾火虎
        case .zodiacRabbit:  logicalNodes = [(5, 16), (7, 22), (6, 29), (8, 35)]           // 房日兔
        case .zodiacSnake:   logicalNodes = [(8, 11), (5, 18), (8, 25), (5, 32), (8, 39)]  // 翼火蛇
        case .zodiacHorse:   logicalNodes = [(7, 12), (4, 20), (6, 28), (4, 36)]           // 星日马
        case .zodiacGoat:    logicalNodes = [(6, 16), (4, 24), (8, 24), (6, 32)]           // 鬼金羊
        case .zodiacMonkey:  logicalNodes = [(7, 15), (4, 24), (7, 33)]                    // 觜火猴
        case .zodiacRooster: logicalNodes = [(6, 14), (4, 20), (7, 24), (4, 29), (7, 35)]  // 昴日鸡
        case .zodiacDog:     logicalNodes = [(7, 14), (5, 23), (6, 33)]                    // 娄金狗
        case .zodiacPig:     logicalNodes = [(5, 16), (5, 31), (9, 18), (9, 33)]           // 室火猪
        case .zodiacDragon:  logicalNodes = []
        }
        let nodes = logicalNodes.map { (si($0.0), si($0.1)) }

        // Shimmering vertical starlight communion beam from central mansion star down to the zodiac
        if let mid = nodes.dropFirst(nodes.count / 2).first {
            let flowOffset = Int(phase * 5.0) % 3
            for r in (mid.0 + 3)..<27 where (r + flowOffset) % 3 == 0 {
                if g.indices.contains(r) && g[r].indices.contains(mid.1) && (g[r][mid.1] == "." || g[r][mid.1] == "N") {
                    g[r][mid.1] = (r % 2 == 0) ? "K" : "A"
                }
            }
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
            if pulse {
                for (dr, dc) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let nr = r + dr, nc = c + dc
                    if g.indices.contains(nr) && g[nr].indices.contains(nc) && (g[nr][nc] == "." || g[nr][nc] == "N") {
                        g[nr][nc] = "A"
                    }
                }
            }
        }

        for i in 0..<12 {
            let a = phase * 1.4 + Double(i) * (.pi * 2.0 / 12.0)
            let rx = Int(round(32.0 + cos(a) * 24.0))
            let ry = Int(round(48.0 + sin(a) * 7.2))
            if g.indices.contains(ry) && g[ry].indices.contains(rx) && (g[ry][rx] == "." || g[ry][rx] == "N") {
                g[ry][rx] = (i % 2 == 0) ? "K" : "A"
            }
        }
    }

    private static func drawStarCloud(_ g: inout [[Character]], cx: Double, cy: Double, scale cloudScale: Double, goldRim: Bool) {
        let puffs: [(Double, Double, Double)] = [
            (-5.0 * cloudScale, 1.0 * cloudScale, 3.0 * cloudScale),
            (0.0, -0.8 * cloudScale, 3.8 * cloudScale),
            (5.0 * cloudScale, 1.0 * cloudScale, 3.0 * cloudScale)
        ]
        let rimCh: Character = goldRim ? "A" : "K"
        let fillCh: Character = goldRim ? "A" : "C"
        let topCh: Character = "W"
        for (dx, dy, r) in puffs {
            let x = sx(cx + dx), y = sy(cy + dy), rS = r * Self.scale
            let ir = Int(ceil(rS + 1.0))
            let ix = Int(round(x)), iy = Int(round(y))
            for py in -ir...ir {
                for px in -ir...ir {
                    let d = hypot(Double(px), Double(py))
                    if d <= rS {
                        let ch: Character = (py < 0) ? topCh : fillCh
                        setRaw(&g, iy + py, ix + px, ch)
                    } else if d <= rS + 0.95 {
                        let rr = iy + py, cc = ix + px
                        if g.indices.contains(rr) && g[rr].indices.contains(cc) && (g[rr][cc] == "." || g[rr][cc] == "N") {
                            g[rr][cc] = rimCh
                        }
                    }
                }
            }
        }
    }

    private static func drawGlowingStar(_ g: inout [[Character]], cx: Int, cy: Int, phase: Double) {
        let rx = si(cx), ry = si(cy)
        let bright = sin(phase * 3.5) > 0
        setRaw(&g, ry, rx, "W")
        plotRaw(&g, [(ry - 1, rx), (ry + 1, rx), (ry, rx - 1), (ry, rx + 1)], bright ? "A" : "K")
        if bright {
            plotRaw(&g, [(ry - 2, rx), (ry + 2, rx), (ry, rx - 2), (ry, rx + 2)], "K")
        }
    }

    // MARK: - Species-Themed Overlays (Edge Peek, Skill VFX, Hearts, Sleep Zzz, Overheat)

    private static func applyEdgePeekOverlay(_ g: inout [[Character]], edge: PetScreenEdge, look: PetPeekDirection, phase: Double) {
        let twinkle = Int(phase * 3) % 2 == 0
        let lr: Int
        let lc: Int
        switch edge {
        case .left, .right:
            lr = (look == .up) ? 10 : ((look == .down) ? 30 : 20)
            lc = 43
        case .top:
            lr = 36; lc = 34
        case .bottom:
            lr = 10; lc = 34
        }
        let r = si(lr), c = si(lc)
        if g.indices.contains(r) && g[r].indices.contains(c) && (g[r][c] == "." || g[r][c] == "N") {
            plotRaw(&g, [(r, c), (r - 1, c), (r + 1, c), (r, c - 1), (r, c + 1)], twinkle ? "A" : "K")
            setRaw(&g, r, c, "W")
        }
    }

    private static func applyCommonOverlays(_ g: inout [[Character]], theme: PixelPetTheme, flags f: Flags, phase: Double) {
        if f.sleeping {
            let zLift = Int(round(sin(phase * 1.2) * 1.8))
            let zc = 34, zr = 20 + zLift
            plot(&g, [(zr, zc), (zr, zc + 1), (zr, zc + 2), (zr + 1, zc + 1), (zr + 2, zc), (zr + 2, zc + 1), (zr + 2, zc + 2)], "Z")
            plot(&g, [(zr - 4, zc + 4), (zr - 4, zc + 5), (zr - 3, zc + 5), (zr - 2, zc + 4), (zr - 2, zc + 5)], "Z")
            return
        }

        if f.happy {
            let lift = Int(round(sin(phase * 2.5) * 1.5))
            let hc = 28, hr = 9 + lift
            plot(&g, [
                (hr, hc - 1), (hr, hc + 1),
                (hr + 1, hc - 2), (hr + 1, hc - 1), (hr + 1, hc), (hr + 1, hc + 1), (hr + 1, hc + 2),
                (hr + 2, hc - 1), (hr + 2, hc), (hr + 2, hc + 1),
                (hr + 3, hc)
            ], "H")
        }

        if f.overheated {
            let sft = Int(phase * 3) % 3
            plot(&g, [(12 - sft, 24), (11 - sft, 25), (10 - sft, 24)], "C")
            plot(&g, [(13 - sft, 30), (12 - sft, 31), (11 - sft, 30)], "C")
        }

        if f.scanning {
            let sweepX = 5 + (Int(phase * 11.0) % (cols - 10))
            for r in 8..<(rows - 8) where g[r][sweepX] == "." || g[r][sweepX] == "N" {
                if (r + Int(phase * 4)) % 2 == 0 {
                    g[r][sweepX] = (r % 4 == 0) ? "A" : "K"
                }
            }
            // Radar reticle
            let rc = 34, rr = 12
            plot(&g, [(rr - 2, rc), (rr + 2, rc), (rr, rc - 2), (rr, rc + 2)], "K")
        }

        if f.cleaning {
            // Dedicated signature cleanup VFX for all 11 non-dragon zodiacs (64x64)
            switch theme {
            case .zodiacRat:
                // 灵巧清扫：金色旋风尘拂弧线 + 闪烁金星碎屑
                let sweep = phase * 5.2
                for k in 0..<3 {
                    let a0 = sweep + Double(k) * (.pi * 2.0 / 3.0)
                    for s in 0..<8 {
                        let a = a0 + Double(s) * 0.18
                        let r = 13.0 + Double(s) * 1.8
                        let rx = Int(round(32.0 + cos(a) * r))
                        let ry = Int(round(35.0 + sin(a) * r * 0.72))
                        if g.indices.contains(ry) && g[ry].indices.contains(rx) && (g[ry][rx] == "." || g[ry][rx] == "N") {
                            g[ry][rx] = (s % 2 == 0) ? "A" : "W"
                        }
                    }
                }
                drawGlowingStar(&g, cx: 10 + (Int(phase * 6) % 6), cy: 14, phase: phase)
                drawGlowingStar(&g, cx: 38 - (Int(phase * 6) % 6), cy: 18, phase: phase + 1.1)

            case .zodiacOx:
                // 雷蹄镇尘：地面雷环冲击波 + 闪电
                let rad = 6 + (Int(phase * 8) % 14)
                for dx in -rad...rad where abs(dx) > rad - 3 {
                    set(&g, Int(groundY) - 1, 24 + dx, "A")
                    set(&g, Int(groundY) - 2, 24 + dx, "K")
                }
                plot(&g, [(8, 34), (9, 33), (10, 34), (11, 33), (12, 32)], "A")
                plot(&g, [(10, 12), (11, 13), (12, 12), (13, 13)], "K")

            case .zodiacTiger:
                // 虎啸净化：三重金红白发光虎爪斩痕
                let off = Int(phase * 5) % 4
                for i in 0..<8 {
                    set(&g, 12 + i + off, 34 + i / 2, "A")
                    set(&g, 14 + i + off, 37 + i / 2, "R")
                    set(&g, 16 + i + off, 40 + i / 2, "W")
                }

            case .zodiacRabbit:
                // 星跃除尘：悬空明月清辉 + 飘落桂花星露涟漪
                let mx = 36, my = 11
                plot(&g, [(my - 2, mx), (my - 1, mx - 1), (my, mx - 1), (my + 1, mx - 1), (my + 2, mx), (my - 1, mx), (my + 1, mx)], "A")
                set(&g, my, mx - 1, "W")
                let drop = Int(phase * 6) % 12
                for idx in 0..<6 {
                    let px = si(9 + idx * 6)
                    let py = si(11) + ((drop + idx * 4) % 32)
                    if g.indices.contains(py) && g[py].indices.contains(px) && (g[py][px] == "." || g[py][px] == "N") {
                        g[py][px] = (idx % 2 == 0) ? "A" : "K"
                    }
                }
                let ringR = 5 + (Int(phase * 7) % 10)
                set(&g, Int(groundY), 24 - ringR, "K"); set(&g, Int(groundY), 24 + ringR, "K")
                set(&g, Int(groundY) - 1, 24 - ringR + 1, "W"); set(&g, Int(groundY) - 1, 24 + ringR - 1, "W")

            case .zodiacSnake:
                // 翠鳞涤净：上升双螺旋青碧竹雾丝带
                for h in 0..<34 {
                    let y = 52 - h
                    let wave1 = Int(round(32.0 + sin(Double(h) * 0.28 - phase * 4.5) * 18.5))
                    let wave2 = Int(round(32.0 + sin(Double(h) * 0.28 - phase * 4.5 + .pi) * 18.5))
                    if g.indices.contains(y) && g[y].indices.contains(wave1) && (g[y][wave1] == "." || g[y][wave1] == "N") {
                        g[y][wave1] = (h % 3 == 0) ? "A" : "G"
                    }
                    if g.indices.contains(y) && g[y].indices.contains(wave2) && (g[y][wave2] == "." || g[y][wave2] == "N") {
                        g[y][wave2] = (h % 2 == 0) ? "K" : "T"
                    }
                }

            case .zodiacHorse:
                // 疾风扫荡：三道横贯画布的青白疾风丝带
                for k in 0..<3 {
                    let y0 = 16 + k * 12
                    for x in 8..<56 {
                        let y = y0 + Int(round(sin(Double(x) * 0.26 - phase * 4.0 + Double(k)) * 2.6))
                        if g.indices.contains(y) && g[y].indices.contains(x) && (g[y][x] == "." || g[y][x] == "N") {
                            g[y][x] = (x % 3 == 0) ? "C" : "K"
                        }
                    }
                }

            case .zodiacGoat:
                // 云絮拂尘：环绕蓬松祥云团 + 柔光拂尘弧线
                for i in 0..<4 {
                    let a = phase * 2.6 + Double(i) * (.pi * 0.5)
                    let cx = Int(round(24.0 + cos(a) * 15.0))
                    let cy = Int(round(24.0 + sin(a) * 11.0))
                    let r = si(cy), c = si(cx)
                    if g.indices.contains(r) && g[r].indices.contains(c) && (g[r][c] == "." || g[r][c] == "N") {
                        drawCloudPuff(&g, cx: cx, cy: cy, ch: (i % 2 == 0) ? "W" : "C")
                    }
                }
                for x in stride(from: 10, through: 54, by: 3) {
                    let y = 14 + Int(round(sin(Double(x) * 0.22 + phase * 3.5) * 2.5))
                    if g.indices.contains(y) && g[y].indices.contains(x) && (g[y][x] == "." || g[y][x] == "N") {
                        g[y][x] = "K"
                    }
                }

            case .zodiacMonkey:
                // 金箍清场：头顶高速旋转金箍棒光弧
                let ang = phase * 4.5
                for step in -12...12 {
                    let rx = Int(round(32.0 + cos(ang) * Double(step)))
                    let ry = Int(round(16.0 + sin(ang) * Double(step) * 0.45))
                    setRaw(&g, ry, rx, abs(step) >= 9 ? "A" : "R")
                }

            case .zodiacRooster:
                // 晨鸣破霾：破晓金阳升起 + 万道晨光射线横扫
                let sunX = 36, sunY = 11
                drawCircleFill(&g, cx: Double(sunX), cy: Double(sunY), r: 2.3, ch: "A")
                set(&g, sunY, sunX, "W")
                let rayPulse = Int(phase * 4) % 4
                let rSunX = si(sunX), rSunY = si(sunY)
                let rayDirs: [(Int, Int)] = [(-1, 0), (-1, 1), (0, 1), (-2, 1), (-1, -1), (1, 1)]
                for (dc, dr) in rayDirs {
                    for step in 4..<(11 + rayPulse) {
                        let rr = rSunY + dr * step
                        let cc = rSunX + dc * step
                        if g.indices.contains(rr) && g[rr].indices.contains(cc) && (g[rr][cc] == "." || g[rr][cc] == "N") {
                            g[rr][cc] = (step % 2 == 0) ? "A" : "R"
                        }
                    }
                }

            case .zodiacDog:
                // 忠犬巡清：暖金守护雷达环扩散 + 四向星盾闪烁
                let r = 9.0 + Double(Int(phase * 11) % 16)
                for i in 0..<20 {
                    let a = Double(i) * (.pi * 2.0 / 20.0)
                    let rx = Int(round(32.0 + cos(a) * r))
                    let ry = Int(round(36.0 + sin(a) * r * 0.78))
                    if g.indices.contains(ry) && g[ry].indices.contains(rx) && (g[ry][rx] == "." || g[ry][rx] == "N") {
                        g[ry][rx] = (i % 2 == 0) ? "A" : "K"
                    }
                }
                drawGlowingStar(&g, cx: 10, cy: 14, phase: phase)
                drawGlowingStar(&g, cx: 38, cy: 14, phase: phase + 0.8)
                drawGlowingStar(&g, cx: 10, cy: 36, phase: phase + 1.6)
                drawGlowingStar(&g, cx: 38, cy: 36, phase: phase + 2.4)

            case .zodiacPig:
                // 福气净空：祥瑞金元宝雨 + 喜庆红金福星闪烁
                let fall = Int(phase * 5) % 12
                let ingotCols = [10, 19, 29, 38]
                for (idx, ic) in ingotCols.enumerated() {
                    let ir = 8 + ((fall + idx * 4) % 20)
                    let r = si(ir), c = si(ic)
                    if g.indices.contains(r) && g[r].indices.contains(c) && (g[r][c] == "." || g[r][c] == "N") {
                        plotRaw(&g, [(r, c - 1), (r, c), (r, c + 1), (r - 1, c)], "A")
                        setRaw(&g, r - 1, c, "W")
                    }
                }
                drawGlowingStar(&g, cx: 14, cy: 12, phase: phase)
                drawGlowingStar(&g, cx: 34, cy: 13, phase: phase + 1.0)
                set(&g, 16, 24, "R"); set(&g, 15, 23, "R"); set(&g, 15, 25, "R")

            case .zodiacDragon:
                break
            }
        }
    }

    // MARK: - Species-Specific Translucent Backdrop ("N") & Foreground ("F") Atmospheric Layers (64x64)

    /// Renders a soft translucent backdrop cloud/mist/haze silhouette (`"N"`) behind the animal,
    /// matching the Dragon's signature multi-plane depth without competing with the pet's silhouette.
    private static func renderBackdropAtmosphere(
        _ g: inout [[Character]],
        theme: PixelPetTheme,
        flags f: Flags,
        posture: PetActionPosture,
        phase: Double
    ) {
        guard f.peekingEdge == nil, theme != .zodiacDragon else { return }
        let drift = sin(phase * 0.55) * 2.4
        let lift = cos(phase * 0.45) * 1.1
        let calm = f.sleeping ? 0.65 : 1.0

        switch theme {
        case .zodiacRat:
            // 月夜银岚：低矮柔和的月光薄雾带
            drawMistBankRaw(&g, cx: 20.0 + drift, cy: 52.0, rx: 14.0 * calm, ry: 4.0, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 45.0 - drift * 0.8, cy: 48.0 + lift, rx: 12.0 * calm, ry: 3.5, ch: "N", onlyOverEmpty: true)

        case .zodiacOx:
            // 山岚厚雾：山谷沉稳流云带
            drawMistBankRaw(&g, cx: 18.0 + drift * 0.7, cy: 49.0, rx: 16.0 * calm, ry: 4.8, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 44.0 - drift * 0.6, cy: 45.0 + lift, rx: 15.0 * calm, ry: 4.2, ch: "N", onlyOverEmpty: true)

        case .zodiacTiger:
            // 林岚峡风：苍林斜掠山雾与高岚
            drawMistBankRaw(&g, cx: 17.0 + drift, cy: 48.0, rx: 15.0 * calm, ry: 4.2, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 46.0 - drift, cy: 37.0 + lift, rx: 13.0 * calm, ry: 3.6, ch: "N", onlyOverEmpty: true)

        case .zodiacRabbit:
            // 桂华云纱：轻盈月影云纱环绕中后景
            drawMistBankRaw(&g, cx: 18.0 + drift, cy: 46.0 + lift, rx: 14.0 * calm, ry: 4.5, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 46.0 - drift * 0.9, cy: 26.0 - lift, rx: 12.5 * calm, ry: 4.0, ch: "N", onlyOverEmpty: true)

        case .zodiacSnake:
            // 翠影竹雾：青碧幽雾自下而上袅袅缭绕
            drawMistBankRaw(&g, cx: 21.0 + drift, cy: 51.0, rx: 16.5 * calm, ry: 4.8, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 42.0 - drift, cy: 36.0 + lift, rx: 13.5 * calm, ry: 4.2, ch: "N", onlyOverEmpty: true)

        case .zodiacHorse:
            // 清风红尘：奔腾赤岚流云
            drawMistBankRaw(&g, cx: 16.0 + drift * 1.2, cy: 50.0, rx: 16.0 * calm, ry: 4.0, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 44.0 - drift, cy: 40.0 + lift, rx: 13.0 * calm, ry: 3.4, ch: "N", onlyOverEmpty: true)

        case .zodiacGoat:
            // 软绵祥云：蓬松双层祥云托底
            drawMistBankRaw(&g, cx: 20.0 + drift * 0.8, cy: 50.0, rx: 15.5 * calm, ry: 5.0, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 44.0 - drift * 0.8, cy: 46.0 + lift, rx: 14.5 * calm, ry: 4.8, ch: "N", onlyOverEmpty: true)

        case .zodiacMonkey:
            // 筋斗云霞：暖金云海与流霞
            drawMistBankRaw(&g, cx: 20.0 + drift * 1.1, cy: 52.0, rx: 15.5 * calm, ry: 4.6, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 46.0 - drift, cy: 32.0 + lift, rx: 13.0 * calm, ry: 3.8, ch: "N", onlyOverEmpty: true)

        case .zodiacRooster:
            // 晨曦微岚：破晓柔金霞雾
            drawMistBankRaw(&g, cx: 46.0 - drift * 0.6, cy: 20.0 + lift, rx: 13.5 * calm, ry: 4.8, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 20.0 + drift, cy: 51.0, rx: 15.0 * calm, ry: 4.0, ch: "N", onlyOverEmpty: true)

        case .zodiacDog:
            // 暖灯暮霭：温馨琥珀暮霭薄雾
            drawMistBankRaw(&g, cx: 20.0 + drift * 0.8, cy: 52.0, rx: 15.0 * calm, ry: 4.2, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 45.0 - drift * 0.8, cy: 44.0 + lift, rx: 12.5 * calm, ry: 3.6, ch: "N", onlyOverEmpty: true)

        case .zodiacPig:
            // 瑞气桃云：圆润喜庆祥瑞云团
            drawMistBankRaw(&g, cx: 19.0 + drift * 0.8, cy: 51.0, rx: 15.5 * calm, ry: 4.8, ch: "N", onlyOverEmpty: true)
            drawMistBankRaw(&g, cx: 45.0 - drift * 0.8, cy: 47.0 + lift, rx: 14.0 * calm, ry: 4.5, ch: "N", onlyOverEmpty: true)

        case .zodiacDragon:
            break
        }

        // Extra elevated cloud cushion for Signature D (celestial leap) & Signature E (star mansion)
        if (posture == .signatureD || posture == .signatureE) && !f.sleeping {
            drawMistBankRaw(&g, cx: 32.0 + drift * 0.5, cy: 54.0, rx: 22.0, ry: 4.2, ch: "N", onlyOverEmpty: true)
        }
    }

    /// Renders delicate translucent foreground veil/wisp bands (`"F"`) across the lower paws/feet
    /// and corners (y >= 48), creating rich front-to-back depth while keeping every face & eye 100% clear.
    private static func renderForegroundAtmosphere(
        _ g: inout [[Character]],
        theme: PixelPetTheme,
        flags f: Flags,
        posture: PetActionPosture,
        phase: Double
    ) {
        guard f.peekingEdge == nil, theme != .zodiacDragon else { return }
        let drift = sin(phase * 0.72 + 1.1) * 2.8
        let yBase = f.sleeping ? 57.5 : 55.5

        switch theme {
        case .zodiacSnake, .zodiacRabbit, .zodiacGoat, .zodiacMonkey, .zodiacPig:
            // Lush twin foreground mist ribbons softly lapping over feet/lower tail
            drawForegroundWispRaw(&g, cx: 18.0 + drift, cy: yBase, rx: 10.5, ry: 2.3, ch: "F")
            drawForegroundWispRaw(&g, cx: 46.0 - drift * 0.85, cy: yBase - 1.0, rx: 9.5, ry: 2.1, ch: "F")
        case .zodiacOx, .zodiacTiger, .zodiacHorse, .zodiacRooster:
            // Sweeping atmospheric ground veil wisps
            drawForegroundWispRaw(&g, cx: 22.0 + drift * 1.1, cy: yBase + 0.5, rx: 11.5, ry: 2.0, ch: "F")
            drawForegroundWispRaw(&g, cx: 47.0 - drift, cy: yBase - 0.5, rx: 8.5, ry: 1.8, ch: "F")
        case .zodiacRat, .zodiacDog:
            // Gentle twilight mist wisps at lower corners
            drawForegroundWispRaw(&g, cx: 17.0 + drift * 0.9, cy: yBase + 0.5, rx: 9.0, ry: 1.9, ch: "F")
            drawForegroundWispRaw(&g, cx: 47.0 - drift * 0.8, cy: yBase, rx: 8.5, ry: 1.8, ch: "F")
        case .zodiacDragon:
            break
        }
    }

    private static func drawMistBankRaw(
        _ g: inout [[Character]],
        cx: Double, cy: Double, rx: Double, ry: Double,
        ch: Character,
        onlyOverEmpty: Bool
    ) {
        let puffs: [(Double, Double, Double, Double)] = [
            (-rx * 0.45, ry * 0.18, rx * 0.55, ry * 0.78),
            (0.0, -ry * 0.12, rx * 0.65, ry),
            (rx * 0.45, ry * 0.22, rx * 0.52, ry * 0.75)
        ]
        for (dx, dy, prx, pry) in puffs {
            let x0 = cx + dx, y0 = cy + dy
            let minX = max(1, Int(floor(x0 - prx)))
            let maxX = min(cols - 2, Int(ceil(x0 + prx)))
            let minY = max(1, Int(floor(y0 - pry)))
            let maxY = min(rows - 2, Int(ceil(y0 + pry)))
            guard minX <= maxX && minY <= maxY else { continue }
            for y in minY...maxY {
                for x in minX...maxX {
                    let nx = (Double(x) - x0) / max(prx, 0.5)
                    let ny = (Double(y) - y0) / max(pry, 0.5)
                    let d = nx * nx + ny * ny
                    if d <= 1.0 {
                        // Soft dithered outer rim for painterly cloud edges
                        if d > 0.78 && ((x + y) & 1) == 1 { continue }
                        if !onlyOverEmpty || g[y][x] == "." {
                            g[y][x] = ch
                        }
                    }
                }
            }
        }
    }

    private static func drawForegroundWispRaw(
        _ g: inout [[Character]],
        cx: Double, cy: Double, rx: Double, ry: Double,
        ch: Character
    ) {
        let minX = max(1, Int(floor(cx - rx)))
        let maxX = min(cols - 2, Int(ceil(cx + rx)))
        let minY = max(48, Int(floor(cy - ry))) // Strictly lower zone — never overlaps face/eyes
        let maxY = min(rows - 2, Int(ceil(cy + ry)))
        guard minX <= maxX && minY <= maxY else { return }
        for y in minY...maxY {
            for x in minX...maxX {
                let nx = (Double(x) - cx) / max(rx, 0.5)
                let ny = (Double(y) - cy) / max(ry, 0.5)
                let d = nx * nx + ny * ny
                if d <= 1.0 {
                    // Gossamer edge feathering
                    if d > 0.65 && ((x + y) & 1) == 1 { continue }
                    let cur = g[y][x]
                    // Never paint over eyes or sparkle highlights
                    if cur == "E" || cur == "H" || cur == "Z" { continue }
                    g[y][x] = ch
                }
            }
        }
    }

    // MARK: - Crisp 64x64 Native Procedural Pixel Primitives (Logical 48x48 -> Raw 64x64)

    private static func drawShadedEllipse(
        _ g: inout [[Character]],
        cx: Double, cy: Double, rx: Double, ry: Double,
        base: Character, hi: Character, shade: Character,
        outlined: Bool = true
    ) {
        let rcx = sx(cx), rcy = sy(cy)
        let rrx = rx * scale, rry = ry * scale
        let orx = rrx + 1.0, ory = rry + 1.0
        let irx = Int(ceil(orx + 0.5))
        let iry = Int(ceil(ory + 0.5))
        let icx = Int(round(rcx)), icy = Int(round(rcy))
        for dy in -iry...iry {
            for dx in -irx...irx {
                let nx = Double(dx) / max(rrx, 0.5)
                let ny = Double(dy) / max(rry, 0.5)
                let d = nx * nx + ny * ny
                if d <= 1.0 {
                    let ch: Character
                    if ny < -0.42 && nx < 0.48 {
                        ch = hi
                    } else if ny > 0.50 {
                        ch = shade
                    } else {
                        ch = base
                    }
                    setRaw(&g, icy + dy, icx + dx, ch)
                } else if outlined {
                    let onx = Double(dx) / max(orx, 0.5)
                    let ony = Double(dy) / max(ory, 0.5)
                    if onx * onx + ony * ony <= 1.0 {
                        let r = icy + dy, c = icx + dx
                        if g.indices.contains(r) && g[r].indices.contains(c) && (g[r][c] == "." || g[r][c] == "N") {
                            g[r][c] = "O"
                        }
                    }
                }
            }
        }
    }

    private static func drawShadedCircle(
        _ g: inout [[Character]],
        cx: Double, cy: Double, r: Double,
        base: Character, hi: Character, shade: Character
    ) {
        drawShadedEllipse(&g, cx: cx, cy: cy, rx: r, ry: r, base: base, hi: hi, shade: shade, outlined: true)
    }

    private static func drawCircleFill(_ g: inout [[Character]], cx: Double, cy: Double, r: Double, ch: Character) {
        drawCircleFillRaw(&g, cx: sx(cx), cy: sy(cy), r: r * scale, ch: ch)
    }

    private static func drawCircleFillRaw(_ g: inout [[Character]], cx: Double, cy: Double, r: Double, ch: Character) {
        let ir = Int(ceil(r))
        let icx = Int(round(cx)), icy = Int(round(cy))
        for dy in -ir...ir {
            for dx in -ir...ir where hypot(Double(dx), Double(dy)) <= r {
                setRaw(&g, icy + dy, icx + dx, ch)
            }
        }
    }

    private static func drawCapsule(
        _ g: inout [[Character]],
        x0: Double, y0: Double, x1: Double, y1: Double,
        r: Double, fill: Character, hi: Character
    ) {
        drawTube(&g, points: [(x0, y0), (x1, y1)], r: r, fill: fill, hi: hi, outline: "O")
    }

    private static func drawTube(
        _ g: inout [[Character]],
        points: [(Double, Double)],
        r: Double,
        fill: Character,
        hi: Character,
        outline: Character,
        stripeEvery: Int = 0,
        stripeCh: Character = "S"
    ) {
        guard points.count >= 2 else { return }
        let rS = r * scale
        var samples: [(Double, Double)] = []
        for i in 0..<(points.count - 1) {
            let p0 = (sx(points[i].0), sy(points[i].1))
            let p1 = (sx(points[i + 1].0), sy(points[i + 1].1))
            let steps = max(2, Int(ceil(hypot(p1.0 - p0.0, p1.1 - p0.1) * 1.5)))
            for s in 0...steps {
                let u = Double(s) / Double(steps)
                samples.append((p0.0 + (p1.0 - p0.0) * u, p0.1 + (p1.1 - p0.1) * u))
            }
        }
        // Crisp 1px outline pass in raw 64x64 space
        let ro = Int(ceil(rS + 1.0))
        for (x, y) in samples {
            let cx = Int(round(x)), cy = Int(round(y))
            for dy in -ro...ro {
                for dx in -ro...ro where hypot(Double(dx), Double(dy)) <= rS + 0.95 {
                    setRaw(&g, cy + dy, cx + dx, outline)
                }
            }
        }
        // Fill pass in raw 64x64 space
        let ri = Int(ceil(rS))
        for (idx, (x, y)) in samples.enumerated() {
            let cx = Int(round(x)), cy = Int(round(y))
            let isStripe = (stripeEvery > 0) && ((idx / 4) % stripeEvery == 0)
            for dy in -ri...ri {
                for dx in -ri...ri where hypot(Double(dx), Double(dy)) <= rS {
                    let ch: Character = isStripe ? stripeCh : ((dy < 0 && dx <= 0) ? hi : fill)
                    setRaw(&g, cy + dy, cx + dx, ch)
                }
            }
        }
    }

    private static func drawLimb(
        _ g: inout [[Character]],
        x0: Double, y0: Double,
        x1: Double, y1: Double,
        x2: Double, y2: Double,
        rUpper: Double, rLower: Double,
        body: Character, hi: Character, foot: Character
    ) {
        drawTube(&g, points: [(x0, y0), (x1, y1)], r: rUpper, fill: body, hi: hi, outline: "O")
        drawTube(&g, points: [(x1, y1), (x2, y2)], r: rLower, fill: body, hi: hi, outline: "O")
        let fx = Int(round(sx(x2))), fy = Int(round(sy(y2)))
        plotRaw(&g, [(fy, fx - 1), (fy, fx), (fy, fx + 1), (fy, fx + 2)], foot)
    }

    private static func drawBrightEye(_ g: inout [[Character]], cx: Int, cy: Int, blink: Bool) {
        if blink {
            drawClosedEye(&g, cx: cx, cy: cy)
            return
        }
        let rx = si(cx), ry = si(cy)
        for dy in 0...2 {
            for dx in 0...2 {
                setRaw(&g, ry + dy, rx + dx, "E")
            }
        }
        setRaw(&g, ry, rx + 2, "W")
    }

    private static func drawClosedEye(_ g: inout [[Character]], cx: Int, cy: Int) {
        let rx = si(cx), ry = si(cy)
        plotRaw(&g, [(ry + 1, rx), (ry + 1, rx + 1), (ry + 1, rx + 2)], "O")
    }

    private static func drawHappyEye(_ g: inout [[Character]], cx: Int, cy: Int) {
        let rx = si(cx), ry = si(cy)
        plotRaw(&g, [(ry + 2, rx - 1), (ry + 1, rx), (ry, rx + 1), (ry + 1, rx + 2), (ry + 2, rx + 3)], "O")
    }

    private static func drawWhiskers(_ g: inout [[Character]], x: Double, y: Double, dir: Int, phase: Double) {
        let w = Int(round(sin(phase * 2.2) * 0.8))
        let ix = Int(round(sx(x))), iy = Int(round(sy(y)))
        setRaw(&g, iy - 2 + w, ix + dir * 2, "O")
        setRaw(&g, iy - 2 + w, ix + dir * 3, "O")
        setRaw(&g, iy - 2 + w, ix + dir * 4, "O")
        setRaw(&g, iy + 1 - w, ix + dir * 2, "O")
        setRaw(&g, iy + 1 - w, ix + dir * 3, "O")
        setRaw(&g, iy + 1 - w, ix + dir * 4, "O")
    }

    private static func drawCheese(_ g: inout [[Character]], x: Int, y: Int, scale: Double) {
        let rx = si(x), ry = si(y)
        plotRaw(&g, [
            (ry - 3, rx), (ry - 2, rx - 1), (ry - 2, rx), (ry - 2, rx + 1),
            (ry - 1, rx - 2), (ry - 1, rx - 1), (ry - 1, rx), (ry - 1, rx + 1), (ry - 1, rx + 2),
            (ry, rx - 3), (ry, rx - 2), (ry, rx - 1), (ry, rx), (ry, rx + 1), (ry, rx + 2), (ry, rx + 3),
            (ry + 1, rx - 3), (ry + 1, rx - 2), (ry + 1, rx - 1), (ry + 1, rx), (ry + 1, rx + 1), (ry + 1, rx + 2), (ry + 1, rx + 3)
        ], "A")
        setRaw(&g, ry, rx, "S"); setRaw(&g, ry, rx - 2, "S") // cheese holes
        setRaw(&g, ry - 2, rx, "W")
    }

    private static func drawCarrot(_ g: inout [[Character]], x: Int, y: Int) {
        let rx = si(x), ry = si(y)
        plotRaw(&g, [(ry - 4, rx - 1), (ry - 4, rx + 1), (ry - 3, rx), (ry - 3, rx - 1), (ry - 3, rx + 1)], "G")
        plotRaw(&g, [
            (ry - 2, rx - 1), (ry - 2, rx), (ry - 2, rx + 1),
            (ry - 1, rx - 1), (ry - 1, rx), (ry - 1, rx + 1),
            (ry, rx - 1), (ry, rx), (ry, rx + 1),
            (ry + 1, rx), (ry + 2, rx), (ry + 3, rx)
        ], "S")
        setRaw(&g, ry - 1, rx, "A")
    }

    private static func drawBanana(_ g: inout [[Character]], x: Int, y: Int) {
        let rx = si(x), ry = si(y)
        plotRaw(&g, [(ry - 3, rx - 1), (ry - 2, rx), (ry - 1, rx + 1), (ry, rx + 1), (ry + 1, rx + 1), (ry + 2, rx), (ry + 3, rx - 1)], "A")
        setRaw(&g, ry - 1, rx + 2, "W")
    }

    private static func drawGrassPatch(_ g: inout [[Character]], x: Int, y: Int, width: Int) {
        let rx = si(x), ry = si(y), rw = si(width)
        for dx in stride(from: 0, through: rw, by: 5) {
            setRaw(&g, ry, rx + dx, "G")
            setRaw(&g, ry - 1, rx + dx + 1, "G")
            setRaw(&g, ry - 2, rx + dx + 2, "G")
            setRaw(&g, ry, rx + dx + 3, "G")
        }
    }

    private static func drawCloudPuff(_ g: inout [[Character]], cx: Int, cy: Int, ch: Character) {
        let rx = si(cx), ry = si(cy)
        plotRaw(&g, [(ry, rx - 2), (ry, rx - 1), (ry, rx), (ry, rx + 1), (ry, rx + 2), (ry - 1, rx - 1), (ry - 1, rx), (ry - 1, rx + 1)], ch)
    }

    private static func drawSoundArcs(_ g: inout [[Character]], x: Int, y: Int, phase: Double, ch: Character) {
        let rx = si(x), ry = si(y)
        let p = Int(phase * 4) % 4
        let d1 = 2 + p
        let d2 = 6 + p
        plotRaw(&g, [(ry - 3, rx + d1), (ry - 1, rx + d1 + 1), (ry + 1, rx + d1 + 1), (ry + 3, rx + d1)], ch)
        plotRaw(&g, [(ry - 4, rx + d2), (ry - 2, rx + d2 + 1), (ry, rx + d2 + 2), (ry + 2, rx + d2 + 1), (ry + 4, rx + d2)], ch)
    }

    private static func setRaw(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        guard r >= 0 && r < rows && c >= 0 && c < cols else { return }
        g[r][c] = ch
    }

    private static func plotRaw(_ g: inout [[Character]], _ coords: [(Int, Int)], _ ch: Character) {
        for (r, c) in coords { setRaw(&g, r, c, ch) }
    }

    /// Logical 48x48 coordinate setter mapped seamlessly onto the native 64x64 grid.
    private static func set(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        setRaw(&g, si(r), si(c), ch)
    }

    private static func plot(_ g: inout [[Character]], _ coords: [(Int, Int)], _ ch: Character) {
        for (r, c) in coords { set(&g, r, c, ch) }
    }
}

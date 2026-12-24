import AppKit
import Foundation

// MARK: - Shared Pet Navigation & Animation State

enum PetScreenEdge: Equatable {
    case bottom
    case top
    case left
    case right

    var isHorizontal: Bool { self == .bottom || self == .top }
}

enum PetPeekDirection: Equatable {
    case center
    case up
    case down
    case left
    case right
}

enum PixelPetState: Equatable {
    case idle
    case walking
    case typing(rightPaw: Bool, overheated: Bool)
    case happy
    case sleeping
    case scanningSkill
    case cleaningSkill
    case peeking(edge: PetScreenEdge, look: PetPeekDirection)
    case dragging(swing: Double)
    case stageExit(progress: Double)
    case stageEntrance(progress: Double)
    case crossingScreen(progress: Double)
}

// MARK: - Later-Heaven Bagua (后天八卦) & 12-Branch Cosmology

enum BaguaTrigram: Int, CaseIterable {
    case kan = 0   // 坎 ☵ 水 (子)
    case gen = 1   // 艮 ☶ 山 (丑寅)
    case zhen = 2  // 震 ☳ 雷 (卯)
    case xun = 3   // 巽 ☴ 风 (辰巳)
    case li = 4    // 离 ☲ 火 (午)
    case kun = 5   // 坤 ☷ 地 (未申)
    case dui = 6   // 兑 ☱ 泽 (酉)
    case qian = 7  // 乾 ☰ 天 (戌亥)

    var name: String {
        switch self {
        case .kan:  return "坎"
        case .gen:  return "艮"
        case .zhen: return "震"
        case .xun:  return "巽"
        case .li:   return "离"
        case .kun:  return "坤"
        case .dui:  return "兑"
        case .qian: return "乾"
        }
    }

    var symbol: String {
        switch self {
        case .kan:  return "☵"
        case .gen:  return "☶"
        case .zhen: return "☳"
        case .xun:  return "☴"
        case .li:   return "☲"
        case .kun:  return "☷"
        case .dui:  return "☱"
        case .qian: return "☰"
        }
    }

    /// Three Yao lines from bottom (inner) to top (outer): true = Yang (solid), false = Yin (broken).
    var yaoLines: [Bool] {
        switch self {
        case .kan:  return [false, true, false]
        case .gen:  return [false, false, true]
        case .zhen: return [true, false, false]
        case .xun:  return [false, true, true]
        case .li:   return [true, false, true]
        case .kun:  return [false, false, false]
        case .dui:  return [true, true, false]
        case .qian: return [true, true, true]
        }
    }

    /// Center position in the 12-Earthly-Branch circle (0 = 子, 3 = 卯, 6 = 午, 9 = 酉).
    var branchSectorCenter: Double {
        switch self {
        case .kan:  return 0.0
        case .gen:  return 1.5
        case .zhen: return 3.0
        case .xun:  return 4.5
        case .li:   return 6.0
        case .kun:  return 7.5
        case .dui:  return 9.0
        case .qian: return 10.5
        }
    }

    var tint: NSColor {
        switch self {
        case .kan:  return NSColor(calibratedRed: 0.36, green: 0.80, blue: 1.00, alpha: 1.0)
        case .gen:  return NSColor(calibratedRed: 0.90, green: 0.78, blue: 0.54, alpha: 1.0)
        case .zhen: return NSColor(calibratedRed: 0.42, green: 0.92, blue: 0.68, alpha: 1.0)
        case .xun:  return NSColor(calibratedRed: 0.48, green: 0.94, blue: 0.82, alpha: 1.0)
        case .li:   return NSColor(calibratedRed: 1.00, green: 0.58, blue: 0.36, alpha: 1.0)
        case .kun:  return NSColor(calibratedRed: 0.96, green: 0.84, blue: 0.52, alpha: 1.0)
        case .dui:  return NSColor(calibratedRed: 0.96, green: 0.95, blue: 0.84, alpha: 1.0)
        case .qian: return NSColor(calibratedRed: 1.00, green: 0.88, blue: 0.44, alpha: 1.0)
        }
    }
}

// MARK: - Pixel Pet Themes (12 Chinese Zodiac)

enum PixelPetCategory {
    case zodiac
}

enum PixelPetTheme: String, CaseIterable {
    // 十二生肖 (12 Chinese Zodiac)
    case zodiacRat
    case zodiacOx
    case zodiacTiger
    case zodiacRabbit
    case zodiacDragon
    case zodiacSnake
    case zodiacHorse
    case zodiacGoat
    case zodiacMonkey
    case zodiacRooster
    case zodiacDog
    case zodiacPig

    var category: PixelPetCategory {
        .zodiac
    }

    static var zodiacCases: [PixelPetTheme] {
        allCases
    }

    var title: String {
        switch self {
        case .zodiacRat:     return L("子鼠", "Rat")
        case .zodiacOx:      return L("丑牛", "Ox")
        case .zodiacTiger:   return L("寅虎", "Tiger")
        case .zodiacRabbit:  return L("卯兔", "Rabbit")
        case .zodiacDragon:  return L("辰龙", "Dragon")
        case .zodiacSnake:   return L("巳蛇", "Snake")
        case .zodiacHorse:   return L("午马", "Horse")
        case .zodiacGoat:    return L("未羊", "Goat")
        case .zodiacMonkey:  return L("申猴", "Monkey")
        case .zodiacRooster: return L("酉鸡", "Rooster")
        case .zodiacDog:     return L("戌狗", "Dog")
        case .zodiacPig:     return L("亥猪", "Pig")
        }
    }

    var petGreeting: String {
        switch self {
        case .zodiacRat:     return L("吱吱 ~", "Squeak ~")
        case .zodiacOx:      return L("哞 ~", "Moo ~")
        case .zodiacTiger:   return L("嗷呜 ~", "Roar ~")
        case .zodiacRabbit:  return L("蹦蹦 ~", "Hop ~")
        case .zodiacDragon:  return L("腾云驾雾 ~", "Soaring on clouds ~")
        case .zodiacSnake:   return L("嘶嘶 ~", "Hiss ~")
        case .zodiacHorse:   return L("哒哒 ~", "Neigh ~")
        case .zodiacGoat:    return L("咩 ~", "Baa ~")
        case .zodiacMonkey:  return L("吱呀 ~", "Ooh ~")
        case .zodiacRooster: return L("喔喔 ~", "Cluck ~")
        case .zodiacDog:     return L("汪汪 ~", "Woof ~")
        case .zodiacPig:     return L("哼唧 ~", "Oink ~")
        }
    }

    var skillTitle: String {
        switch self {
        case .zodiacRat:     return L("子夜初萌", "Midnight Sprout")
        case .zodiacOx:      return L("坤厚载物", "Earthly Grace")
        case .zodiacTiger:   return L("虎啸风生", "Roaring Gale")
        case .zodiacRabbit:  return L("动如脱兔", "Swift as Hare")
        case .zodiacDragon:  return L("飞龙在天", "Dragon Soaring")
        case .zodiacSnake:   return L("腾蛇游雾", "Mist Serpent")
        case .zodiacHorse:   return L("天马行空", "Skyward Steed")
        case .zodiacGoat:    return L("三阳开泰", "Auspicious Dawn")
        case .zodiacMonkey:  return L("灵台方寸", "Mindful Spirit")
        case .zodiacRooster: return L("闻鸡起舞", "Dawn Awakening")
        case .zodiacDog:     return L("黄耳传书", "Faithful Herald")
        case .zodiacPig:     return L("丰年瑞兆", "Harvest Blessing")
        }
    }

    var earthlyBranch: String {
        switch self {
        case .zodiacRat:     return "子"
        case .zodiacOx:      return "丑"
        case .zodiacTiger:   return "寅"
        case .zodiacRabbit:  return "卯"
        case .zodiacDragon:  return "辰"
        case .zodiacSnake:   return "巳"
        case .zodiacHorse:   return "午"
        case .zodiacGoat:    return "未"
        case .zodiacMonkey:  return "申"
        case .zodiacRooster: return "酉"
        case .zodiacDog:     return "戌"
        case .zodiacPig:     return "亥"
        }
    }

    /// Traditional 28 Lunar Mansions correspondence for each of the 12 Chinese Zodiacs (星宿说).
    var starMansionTitle: String {
        switch self {
        case .zodiacRat:     return L("虚日鼠", "Xu · Rat")
        case .zodiacOx:      return L("牛金牛", "Niu · Ox")
        case .zodiacTiger:   return L("尾火虎", "Wei · Tiger")
        case .zodiacRabbit:  return L("房日兔", "Fang · Rabbit")
        case .zodiacDragon:  return L("亢金龙", "Kang · Dragon")
        case .zodiacSnake:   return L("翼火蛇", "Yi · Snake")
        case .zodiacHorse:   return L("星日马", "Xing · Horse")
        case .zodiacGoat:    return L("鬼金羊", "Gui · Goat")
        case .zodiacMonkey:  return L("觜火猴", "Zui · Monkey")
        case .zodiacRooster: return L("昴日鸡", "Mao · Rooster")
        case .zodiacDog:     return L("娄金狗", "Lou · Dog")
        case .zodiacPig:     return L("室火猪", "Shi · Pig")
        }
    }

    /// Later-Heaven Bagua (后天八卦) palace governing this zodiac's Earthly Branch.
    var baguaTrigram: BaguaTrigram {
        switch self {
        case .zodiacRat:                  return .kan
        case .zodiacOx, .zodiacTiger:     return .gen
        case .zodiacRabbit:               return .zhen
        case .zodiacDragon, .zodiacSnake: return .xun
        case .zodiacHorse:                return .li
        case .zodiacGoat, .zodiacMonkey:  return .kun
        case .zodiacRooster:              return .dui
        case .zodiacDog, .zodiacPig:      return .qian
        }
    }

    private static let cachedPalettes: [PixelPetTheme: [Character: NSColor]] = {
        var map: [PixelPetTheme: [Character: NSColor]] = [:]
        for theme in PixelPetTheme.allCases {
            map[theme] = theme.buildPalette()
        }
        return map
    }()

    /// Pre-packed premultiplied RGBA8888 (little-endian: R in lowest byte) lookup table per theme
    /// for zero-allocation bitmap blitting (eliminating thousands of per-pixel CGContext.fill calls).
    private static let cachedRGBAPalettes: [PixelPetTheme: [Character: UInt32]] = {
        var map: [PixelPetTheme: [Character: UInt32]] = [:]
        for theme in PixelPetTheme.allCases {
            var lut: [Character: UInt32] = [:]
            for (ch, color) in theme.palette {
                let rgb = color.usingColorSpace(.deviceRGB) ?? color
                let a = max(0.0, min(1.0, rgb.alphaComponent))
                let r = UInt32(round(max(0.0, min(1.0, rgb.redComponent)) * a * 255.0))
                let g = UInt32(round(max(0.0, min(1.0, rgb.greenComponent)) * a * 255.0))
                let b = UInt32(round(max(0.0, min(1.0, rgb.blueComponent)) * a * 255.0))
                let ab = UInt32(round(a * 255.0))
                lut[ch] = r | (g << 8) | (b << 16) | (ab << 24)
            }
            map[theme] = lut
        }
        return map
    }()

    var palette: [Character: NSColor] {
        Self.cachedPalettes[self] ?? buildPalette()
    }

    var rgbaPalette: [Character: UInt32] {
        Self.cachedRGBAPalettes[self] ?? [:]
    }

    private func buildPalette() -> [Character: NSColor] {
        var colors: [Character: NSColor] = [
            "H": NSColor(calibratedRed: 0.96, green: 0.30, blue: 0.42, alpha: 1), // heart
            "Z": NSColor(calibratedRed: 0.45, green: 0.74, blue: 0.98, alpha: 1), // sleep Z
            "C": NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.98, alpha: 0.92), // steam
            "R": NSColor(calibratedRed: 0.92, green: 0.24, blue: 0.24, alpha: 1), // red comb/mane/fire/tongue
            "A": NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.24, alpha: 1), // gold horn/antler/beak/pearl
            "G": NSColor(calibratedRed: 0.28, green: 0.76, blue: 0.40, alpha: 1), // green leaf/plume
            "T": NSColor(calibratedRed: 0.16, green: 0.64, blue: 0.66, alpha: 1), // teal plume accent
            "K": NSColor(calibratedRed: 0.20, green: 0.86, blue: 0.98, alpha: 1)  // cyan skill/radar energy
        ]

        switch self {
        case .zodiacRat:
            colors["O"] = NSColor(calibratedRed: 0.20, green: 0.21, blue: 0.27, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.82, green: 0.84, blue: 0.90, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.66, green: 0.69, blue: 0.76, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.46, green: 0.49, blue: 0.57, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.86, green: 0.88, blue: 0.92, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.98, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.98, green: 0.63, blue: 0.74, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.14, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.62, green: 0.70, blue: 0.88, alpha: 0.56) // moonlit night mist
            colors["F"] = NSColor(calibratedRed: 0.86, green: 0.90, blue: 0.98, alpha: 0.46) // starlight veil

        case .zodiacOx:
            colors["O"] = NSColor(calibratedRed: 0.17, green: 0.11, blue: 0.07, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.73, green: 0.52, blue: 0.36, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.56, green: 0.37, blue: 0.24, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.35, green: 0.21, blue: 0.13, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.85, green: 0.78, blue: 0.70, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 0.96, green: 0.91, blue: 0.84, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.96, green: 0.69, blue: 0.71, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.12, alpha: 1)
            colors["A"] = NSColor(calibratedRed: 0.96, green: 0.86, blue: 0.56, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.74, green: 0.78, blue: 0.82, alpha: 0.54) // mountain morning mist
            colors["F"] = NSColor(calibratedRed: 0.90, green: 0.93, blue: 0.88, alpha: 0.44) // pale dew veil

        case .zodiacTiger:
            colors["O"] = NSColor(calibratedRed: 0.19, green: 0.10, blue: 0.04, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 1.00, green: 0.73, blue: 0.34, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.98, green: 0.56, blue: 0.15, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.22, green: 0.12, blue: 0.05, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.93, green: 0.87, blue: 0.78, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 0.99, green: 0.96, blue: 0.90, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.98, green: 0.62, blue: 0.68, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.72, green: 0.76, blue: 0.74, alpha: 0.56) // deep forest mountain fog
            colors["F"] = NSColor(calibratedRed: 0.96, green: 0.86, blue: 0.72, alpha: 0.46) // autumn wind mist

        case .zodiacRabbit:
            colors["O"] = NSColor(calibratedRed: 0.23, green: 0.18, blue: 0.29, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.97, green: 0.96, blue: 0.99, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.85, green: 0.82, blue: 0.91, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.96, green: 0.52, blue: 0.16, alpha: 1) // carrot orange
            colors["W"] = NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.99, green: 0.62, blue: 0.74, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.80, green: 0.16, blue: 0.30, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.80, green: 0.82, blue: 0.96, alpha: 0.42) // lunar silver mist
            colors["F"] = NSColor(calibratedRed: 0.98, green: 0.94, blue: 0.84, alpha: 0.35) // osmanthus moon-silk

        case .zodiacDragon:
            colors["O"] = NSColor(calibratedRed: 0.04, green: 0.15, blue: 0.10, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.13, green: 0.68, blue: 0.48, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.06, green: 0.43, blue: 0.31, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.36, green: 0.86, blue: 0.64, alpha: 1)
            colors["D"] = NSColor(calibratedRed: 0.11, green: 0.33, blue: 0.32, alpha: 0.72)
            colors["W"] = NSColor(calibratedRed: 0.99, green: 0.91, blue: 0.55, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.96, green: 0.42, blue: 0.36, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 1.00, green: 0.96, blue: 0.34, alpha: 1)
            colors["A"] = NSColor(calibratedRed: 0.98, green: 0.76, blue: 0.18, alpha: 1)
            colors["R"] = NSColor(calibratedRed: 0.93, green: 0.23, blue: 0.21, alpha: 1)
            colors["C"] = NSColor(calibratedRed: 0.97, green: 0.99, blue: 1.00, alpha: 0.92)
            colors["M"] = NSColor(calibratedRed: 0.84, green: 0.93, blue: 0.97, alpha: 0.70)
            colors["N"] = NSColor(calibratedRed: 0.50, green: 0.73, blue: 0.82, alpha: 0.74)
            colors["K"] = NSColor(calibratedRed: 0.24, green: 0.86, blue: 0.96, alpha: 0.92)
            colors["T"] = NSColor(calibratedRed: 0.11, green: 0.54, blue: 0.62, alpha: 0.88)

        case .zodiacSnake:
            colors["O"] = NSColor(calibratedRed: 0.07, green: 0.22, blue: 0.14, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.50, green: 0.90, blue: 0.62, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.30, green: 0.76, blue: 0.46, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.16, green: 0.50, blue: 0.30, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.78, green: 0.92, blue: 0.82, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 0.96, green: 0.93, blue: 0.58, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.98, green: 0.64, blue: 0.70, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.14, alpha: 1)
            colors["R"] = NSColor(calibratedRed: 0.95, green: 0.24, blue: 0.30, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.48, green: 0.78, blue: 0.64, alpha: 0.58) // emerald bamboo fog
            colors["F"] = NSColor(calibratedRed: 0.78, green: 0.95, blue: 0.84, alpha: 0.46) // pale bamboo vapor

        case .zodiacHorse:
            colors["O"] = NSColor(calibratedRed: 0.19, green: 0.10, blue: 0.06, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.86, green: 0.58, blue: 0.34, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.72, green: 0.42, blue: 0.21, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.26, green: 0.13, blue: 0.07, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.86, green: 0.89, blue: 0.94, alpha: 0.82)
            colors["W"] = NSColor(calibratedRed: 0.98, green: 0.94, blue: 0.88, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.94, green: 0.66, blue: 0.64, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.10, green: 0.09, blue: 0.10, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.88, green: 0.72, blue: 0.64, alpha: 0.54) // sunset wind & dust haze
            colors["F"] = NSColor(calibratedRed: 0.99, green: 0.88, blue: 0.72, alpha: 0.48) // golden-rose wind veil

        case .zodiacGoat:
            colors["O"] = NSColor(calibratedRed: 0.28, green: 0.24, blue: 0.22, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.99, green: 0.90, blue: 0.80, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.94, green: 0.82, blue: 0.70, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.80, green: 0.76, blue: 0.72, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.90, green: 0.88, blue: 0.86, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 0.99, green: 0.98, blue: 0.96, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.98, green: 0.68, blue: 0.74, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.14, green: 0.12, blue: 0.14, alpha: 1)
            colors["A"] = NSColor(calibratedRed: 0.84, green: 0.63, blue: 0.35, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.92, alpha: 0.56) // auspicious cloud shadow
            colors["F"] = NSColor(calibratedRed: 0.98, green: 0.98, blue: 1.00, alpha: 0.50) // silky cloud wisp

        case .zodiacMonkey:
            colors["O"] = NSColor(calibratedRed: 0.21, green: 0.12, blue: 0.07, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.78, green: 0.50, blue: 0.28, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.62, green: 0.37, blue: 0.19, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.43, green: 0.23, blue: 0.11, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.92, green: 0.78, blue: 0.62, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 0.98, green: 0.85, blue: 0.68, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.98, green: 0.60, blue: 0.64, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.12, green: 0.10, blue: 0.12, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.82, green: 0.80, blue: 0.70, alpha: 0.54) // celestial mountain mist
            colors["F"] = NSColor(calibratedRed: 0.99, green: 0.90, blue: 0.62, alpha: 0.48) // golden somersault cloud veil

        case .zodiacRooster:
            colors["O"] = NSColor(calibratedRed: 0.22, green: 0.16, blue: 0.12, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 1.00, green: 0.99, blue: 0.95, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.99, green: 0.95, blue: 0.86, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.93, green: 0.55, blue: 0.17, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.88, green: 0.82, blue: 0.72, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 1.00, green: 0.99, blue: 0.97, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.98, green: 0.66, blue: 0.68, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
            colors["A"] = NSColor(calibratedRed: 0.98, green: 0.75, blue: 0.16, alpha: 1)
            colors["R"] = NSColor(calibratedRed: 0.92, green: 0.18, blue: 0.20, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.94, green: 0.78, blue: 0.66, alpha: 0.54) // rose-gold dawn haze
            colors["F"] = NSColor(calibratedRed: 1.00, green: 0.92, blue: 0.76, alpha: 0.48) // sunrise cream mist

        case .zodiacDog:
            colors["O"] = NSColor(calibratedRed: 0.23, green: 0.14, blue: 0.08, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 0.98, green: 0.76, blue: 0.44, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.91, green: 0.63, blue: 0.29, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.72, green: 0.43, blue: 0.17, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.92, green: 0.86, blue: 0.76, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 0.99, green: 0.96, blue: 0.91, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.98, green: 0.60, blue: 0.66, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.80, green: 0.74, blue: 0.84, alpha: 0.52) // twilight mist
            colors["F"] = NSColor(calibratedRed: 0.99, green: 0.88, blue: 0.70, alpha: 0.46) // warm lantern-gold veil

        case .zodiacPig:
            colors["O"] = NSColor(calibratedRed: 0.34, green: 0.18, blue: 0.22, alpha: 1)
            colors["L"] = NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.88, alpha: 1)
            colors["B"] = NSColor(calibratedRed: 0.99, green: 0.73, blue: 0.80, alpha: 1)
            colors["S"] = NSColor(calibratedRed: 0.91, green: 0.54, blue: 0.64, alpha: 1)
            colors["M"] = NSColor(calibratedRed: 0.96, green: 0.80, blue: 0.84, alpha: 1)
            colors["W"] = NSColor(calibratedRed: 1.00, green: 0.88, blue: 0.91, alpha: 1)
            colors["P"] = NSColor(calibratedRed: 0.96, green: 0.48, blue: 0.61, alpha: 1)
            colors["E"] = NSColor(calibratedRed: 0.14, green: 0.12, blue: 0.16, alpha: 1)
            colors["N"] = NSColor(calibratedRed: 0.94, green: 0.76, blue: 0.82, alpha: 0.54) // rosy auspicious mist
            colors["F"] = NSColor(calibratedRed: 1.00, green: 0.90, blue: 0.92, alpha: 0.48) // festive cloud veil
        }
        return colors
    }
}

// MARK: - Anatomically Distinct Pixel-Art Sprite Composer (24x16 / 28x16 Side-Profile)

enum PixelPetSpriteComposer {
    private static let thumbnailCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 64
        return c
    }()
    private static let sharedColorSpace = CGColorSpaceCreateDeviceRGB()

    static func clearThumbnailCache() {
        thumbnailCache.removeAllObjects()
    }

    /// Renders a pixel-art character grid into a crisp 1x `CGImage` in a single tight memory pass
    /// so CoreGraphics can blit the entire sprite with one GPU-accelerated nearest-neighbor draw call.
    static func makeCGImage(
        from grid: [[Character]],
        theme: PixelPetTheme,
        facingLeft: Bool,
        flipVertically: Bool = true
    ) -> CGImage? {
        let rows = grid.count
        guard rows > 0, let cols = grid.first?.count, cols > 0 else { return nil }
        let lut = theme.rgbaPalette
        let pixelCount = rows * cols
        var data = Data(count: pixelCount * 4)
        data.withUnsafeMutableBytes { rawBuf in
            let dst = rawBuf.bindMemory(to: UInt32.self)
            for r in 0..<rows {
                let row = grid[r]
                let dstRow = flipVertically ? (rows - 1 - r) : r
                let rowOffset = dstRow * cols
                let rowCount = min(cols, row.count)
                if facingLeft {
                    for c in 0..<rowCount {
                        let ch = row[c]
                        if ch != ".", let rgba = lut[ch] {
                            dst[rowOffset + (cols - 1 - c)] = rgba
                        }
                    }
                } else {
                    for c in 0..<rowCount {
                        let ch = row[c]
                        if ch != ".", let rgba = lut[ch] {
                            dst[rowOffset + c] = rgba
                        }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: cols,
            height: rows,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: cols * 4,
            space: sharedColorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    static func thumbnailImage(for theme: PixelPetTheme, size: NSSize = NSSize(width: 28, height: 18)) -> NSImage {
        let cacheKey = "\(theme.rawValue)_\(Int(size.width))x\(Int(size.height))" as NSString
        if let cached = thumbnailCache.object(forKey: cacheKey) {
            return cached
        }
        let grid: [[Character]] = (theme == .zodiacDragon)
            ? CelestialDragonComposer.grid(
                state: .idle,
                phase: 0.85,
                motion: DragonMotionState(pitch: -0.35, speed: 0.7, posture: .ascendingSlow, bodyScale: 1.0, lookBack: false, cloudVeil: 0.5)
            )
            : ProceduralPetComposer.grid(
                for: theme,
                state: .idle,
                phase: 0.8,
                motion: PetMotionState(posture: .idle, speed: 0.0, breathScale: 1.0)
            )
        let rows = grid.count
        let cols = grid.first?.count ?? 24
        let palette = theme.palette

        let scale: CGFloat = 2.0
        let pxW = Int(size.width * scale)
        let pxH = Int(size.height * scale)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            let cg = ctx.cgContext
            cg.setShouldAntialias(false)
            cg.interpolationQuality = .none
            cg.clear(CGRect(x: 0, y: 0, width: size.width, height: size.height))

            var minR = rows, maxR = -1, minC = cols, maxC = -1
            for r in 0..<rows {
                for c in 0..<cols where grid[r][c] != "." {
                    if r < minR { minR = r }
                    if r > maxR { maxR = r }
                    if c < minC { minC = c }
                    if c > maxC { maxC = c }
                }
            }
            if maxR >= minR && maxC >= minC {
                let spanW = CGFloat(maxC - minC + 1)
                let spanH = CGFloat(maxR - minR + 1)
                let cell = min((size.width - 2) / spanW, (size.height - 2) / spanH)
                let drawW = cell * spanW
                let drawH = cell * spanH
                let ox = (size.width - drawW) / 2
                let oy = (size.height - drawH) / 2

                for r in minR...maxR {
                    for c in minC...maxC {
                        let ch = grid[r][c]
                        guard ch != ".", let color = palette[ch] else { continue }
                        let flippedRow = maxR - r
                        let rect = CGRect(
                            x: ox + CGFloat(c - minC) * cell,
                            y: oy + CGFloat(flippedRow) * cell,
                            width: ceil(cell * scale) / scale,
                            height: ceil(cell * scale) / scale
                        )
                        cg.setFillColor(color.cgColor)
                        cg.fill(rect)
                    }
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let img = NSImage(size: size)
        img.addRepresentation(rep)
        thumbnailCache.setObject(img, forKey: cacheKey)
        return img
    }

    static func grid(
        for theme: PixelPetTheme,
        state: PixelPetState,
        frame: Int,
        phase: Double = 0,
        dragonMotion: DragonMotionState? = nil,
        petMotion: PetMotionState? = nil
    ) -> [[Character]] {
        let effectivePhase = (phase == 0) ? Double(frame) * 0.35 : phase
        if theme == .zodiacDragon {
            return CelestialDragonComposer.grid(state: state, phase: effectivePhase, motion: dragonMotion ?? DragonMotionState())
        }
        return ProceduralPetComposer.grid(for: theme, state: state, phase: effectivePhase, motion: petMotion ?? PetMotionState())
    }
}

// MARK: - Classical Chinese Dragon Posture & 2D Motion Model

enum DragonPosture: String, CaseIterable {
    case ascendingSlow    // 缓升龙（昂首缓升，腾云而上）
    case ascendingSwift   // 急升龙（直冲云霄，劲风破雾）
    case descending       // 回降龙（龙头居上向下俯冲，气势如虹）
    case glidingPearl     // 行龙戏珠（端庄S拱飞腾，四爪踏云逐珠）
    case walkingStride    // 落地行龙（四足踏步漫行，虎掌鹰爪迈步）
    case cloudVeiled      // 穿云见首不见尾（九龙图式虚实相生，云雾遮掩躯干）
    case cloudPeek        // 回首探身（云隙探首回望，隐介藏形）
    case coiled           // 盘曲潜藏（古朴C形盘曲护珠，龙能小而隐）
    case emergingWaves    // 潜渊出水（漩涡浪花遮腹，破水而出）
    case sleepingWaves    // 潜伏波涛（潜龙勿用，静卧碧波）

    var poeticBubble: String {
        switch self {
        case .ascendingSlow:  return L("缓升腾云 ~", "Ascending clouds ~")
        case .ascendingSwift: return L("飞龙在天！", "Soaring skyward!")
        case .descending:     return L("回降俯冲 ~", "Swooping down ~")
        case .glidingPearl:   return L("行龙戏珠 ~", "Chasing the pearl ~")
        case .walkingStride:  return L("踏云漫步 ~", "Striding gracefully ~")
        case .cloudVeiled:    return L("见首不见尾 ~", "Veiled in mist ~")
        case .cloudPeek:      return L("云隙回首 ~", "Peeking through clouds ~")
        case .coiled:         return L("隐介藏形 ~", "Coiled in serenity ~")
        case .emergingWaves:  return L("破水而出！", "Rising from waves!")
        case .sleepingWaves:  return L("潜龙勿用 ~", "Slumbering in waves ~")
        }
    }
}

struct DragonMotionState: Equatable {
    /// Pitch angle in right-facing canvas space (+X right, +Y down), in radians.
    /// Negative = climbing upward (升龙), 0 = horizontal (行龙), Positive = diving downward (回降龙).
    var pitch: Double = -0.18
    /// Normalized movement speed (0 = hovering/coiled, 1 = brisk flight)
    var speed: Double = 0.65
    /// Active classical dragon posture
    var posture: DragonPosture = .glidingPearl
    /// Dynamic scale factor ("龙能大能小"): ~0.78 (隐介藏形) .. 1.08 (兴云吐雾)
    var bodyScale: Double = 1.0
    /// Whether the dragon head is turning back to glance behind ("回首")
    var lookBack: Bool = false
    /// Cloud/mist veiling density (0.0 .. 1.0)
    var cloudVeil: Double = 0.45
}

// MARK: - Procedural 64x64 Classical "九似" Eastern Chinese Dragon (纵横四海 · 乘时变化 · 四足踏云)

/// Renders a 64x64 classical Chinese Dragon embodying the traditional "九似" (Nine Resemblances):
/// 角似鹿 (forked deer antlers), 头似驼 (sculpted camel-bridge head), 眼似兔/虾 (expressive protruding eyes),
/// 耳似牛 (tufted ox ears), 项似蛇 (slender arched neck), 腹似蜃 (ribbed ventral plates),
/// 鳞似鱼/鲤 (layered emerald carp scales), 掌似虎 (padded tiger palms), 爪似鹰 (fanned eagle talons + elbow flame tufts).
/// Supports graceful sculptural flight (zero snake-like wriggling), 4-legged desktop striding,
/// cloud-veiled emergence, coiled form, and wave-breaking postures.
enum CelestialDragonComposer {
    static let cols = 64
    static let rows = 64

    private struct SpineNode {
        var x: Double
        var y: Double
        var angle: Double
        var r: Double
        var z: Double
        var t: Double
    }

    static func grid(state: PixelPetState, phase: Double, motion: DragonMotionState = DragonMotionState()) -> [[Character]] {
        var g = Array(repeating: Array(repeating: Character("."), count: cols), count: rows)
        if case .dragging(let swing) = state {
            renderLiftedDragon(&g, swing: swing, phase: phase)
            return g
        }
        if case .stageExit(let progress) = state {
            renderStageDragon(&g, isEntrance: false, progress: progress, phase: phase)
            return g
        }
        if case .stageEntrance(let progress) = state {
            renderStageDragon(&g, isEntrance: true, progress: progress, phase: phase)
            return g
        }
        if case .sleeping = state {
            renderSleepingInWaves(&g, phase: phase)
            return g
        }
        if case .peeking(let edge, let look) = state {
            renderEdgePeekDragon(&g, edge: edge, look: look, phase: phase, motion: motion)
            return g
        }
        switch motion.posture {
        case .sleepingWaves:
            renderSleepingInWaves(&g, phase: phase)
        case .walkingStride:
            renderWalkingDragon(&g, state: state, phase: phase, motion: motion)
        case .cloudPeek:
            renderCloudPeek(&g, state: state, phase: phase, motion: motion)
        case .coiled:
            renderCoiledDragon(&g, state: state, phase: phase, motion: motion)
        case .emergingWaves:
            renderEmergingWaves(&g, state: state, phase: phase, motion: motion)
        case .cloudVeiled:
            renderCloudVeiledDragon(&g, state: state, phase: phase, motion: motion)
        case .ascendingSlow, .ascendingSwift, .descending, .glidingPearl:
            renderDynamicFlightDragon(&g, state: state, phase: phase, motion: motion)
        }
        return g
    }

    /// Anatomical body radius along spine `t` (0 = tail tip -> 1 = neck meeting head):
    /// Slender tail -> muscular hind haunches -> supple waist -> broad proud chest -> graceful serpent neck.
    private static func dragonRadius(at t: Double, scale s: Double) -> Double {
        let r: Double
        if t < 0.28 {
            // Long tapering tail ribbon
            let u = t / 0.28
            r = 0.85 + u * u * 1.15
        } else if t < 0.44 {
            // Muscular hind haunches (hips)
            let u = (t - 0.28) / 0.16
            r = 2.00 + sin(u * .pi) * 0.48
        } else if t < 0.62 {
            // Supple waist
            let u = (t - 0.44) / 0.18
            r = 2.05 + u * 0.30
        } else if t < 0.80 {
            // Proud broad chest & shoulders
            let u = (t - 0.62) / 0.18
            r = 2.35 + sin(u * .pi) * 0.48
        } else {
            // Graceful slender serpent-like neck (项似蛇) rising into the mane
            let u = (t - 0.80) / 0.20
            r = 2.35 - u * 0.60
        }
        return r * s
    }

    // MARK: - 1. Graceful Sculptural 2D Flight: 升龙 · 回降龙 · 行龙戏珠

    private static func renderDynamicFlightDragon(
        _ g: inout [[Character]],
        state: PixelPetState,
        phase: Double,
        motion: DragonMotionState
    ) {
        let s = clamp(motion.bodyScale, 0.80, 1.08)
        let posture = motion.posture
        let isSwift = (posture == .ascendingSwift)
        let isAscending = (posture == .ascendingSlow || posture == .ascendingSwift)
        let isDescending = (posture == .descending)
        let flags = stateFlags(state)

        // Flight heading axis aligned to 2D velocity
        let axisAngle: Double
        if isSwift {
            axisAngle = clamp(min(motion.pitch, -0.78), -1.12, -0.72)
        } else if isAscending {
            axisAngle = clamp(min(motion.pitch, -0.34), -0.72, -0.28)
        } else if isDescending {
            axisAngle = clamp(max(motion.pitch, 0.38), 0.34, 0.98)
        } else {
            axisAngle = clamp(motion.pitch, -0.26, 0.26)
        }

        let fx = cos(axisAngle), fy = sin(axisAngle)
        let nx = -fy, ny = fx // perpendicular normal (in right-facing canvas, +n points "downward" from spine)

        // 1. Serene drifting auspicious background clouds (后景祥云)
        let cloudDrift = phase * (isSwift ? 2.2 : (0.7 + motion.speed * 0.9))
        drawCloud(&g, cx: wrapCoord(15.0 - cloudDrift * fx, span: 56) + 4, cy: wrapCoord(47.0 - cloudDrift * fy, span: 52) + 6, scale: 1.0, layer: .mist)
        drawCloud(&g, cx: wrapCoord(46.0 - cloudDrift * 0.7 * fx, span: 56) + 4, cy: wrapCoord(18.0 - cloudDrift * 0.7 * fy, span: 52) + 6, scale: 0.88, layer: .mist)

        // 2. Sculptural Imperial Dragon S-Arch (NOT a rapid wriggling sine-wave snake!):
        //    - Proud raised chest & arched neck (head stays dignified & calm)
        //    - Graceful calligraphic dip at the waist
        //    - Subtle lift at the haunches, then a slow silk-ribbon flowing tail
        let spineLen = (isSwift ? 40.0 : 38.5) * s
        let centerX = 29.5 - fx * 2.2
        let centerY = 33.5 - fy * 2.2 + sin(phase * 0.65) * 0.9

        let count = 48
        var nodes: [SpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let along = (t - 0.5) * spineLen

            // Static calligraphic posture curve:
            // Tail sweeps low/up gracefully -> haunch arches up -> waist dips -> chest rises proudly -> neck arches gracefully
            let baseArch: Double
            if isSwift {
                // Stretching upward like a calligraphic brushstroke piercing the clouds
                baseArch = (-sin(t * .pi * 1.65) * 4.2 + (t > 0.75 ? -2.2 * ((t - 0.75) / 0.25) : 0.0)) * s
            } else if isDescending {
                // High rear arch swooping into a commanding forward dive
                baseArch = (-sin(t * .pi * 1.55 + 0.4) * 5.2) * s
            } else {
                // Classic regal imperial dragon flying profile:
                // t=0..0.35 tail trails gently, t=0.35..0.60 waist dips cleanly, t=0.65..0.90 proud chest & swan-like neck lift
                let arch = -sin((t - 0.12) * .pi * 1.85) * 5.0
                let proudNeck = (t > 0.72) ? -pow((t - 0.72) / 0.28, 1.3) * 4.4 : 0.0
                baseArch = (arch + proudNeck) * s
            }

            // Slow, weighted silk-ribbon undulation:
            // Minimal motion at the head/chest (dignified!), gently increasing toward the flowing tail!
            let tailWeight = pow(1.0 - t, 1.55)
            let ribbonWave = sin(phase * 0.95 - (1.0 - t) * 3.1) * (0.65 + 3.2 * tailWeight) * s

            let lateral = baseArch + ribbonWave
            let px = centerX + fx * along + nx * lateral
            let py = centerY + fy * along + ny * lateral
            let r = dragonRadius(at: t, scale: s)
            let z = 0.25 + 0.55 * sin((t - 0.25) * .pi * 1.5)
            nodes.append(SpineNode(x: px, y: py, angle: axisAngle, r: r, z: z, t: t))
        }
        computeTangents(&nodes)

        // 3. Far-side articulated dragon limbs (rendered behind the torso for true 3D depth)
        let hindIdx = 16
        let frontIdx = 33
        let gaitA = sin(phase * 0.95)
        let gaitB = sin(phase * 0.95 + .pi)

        drawDragonLimb(
            &g,
            hipNode: nodes[hindIdx],
            isFront: false,
            isFarSide: true,
            stridePhase: gaitB,
            groundedY: nil,
            scale: s
        )
        drawDragonLimb(
            &g,
            hipNode: nodes[frontIdx],
            isFront: true,
            isFarSide: true,
            stridePhase: gaitA,
            groundedY: nil,
            scale: s
        )

        // 4. Flowing crimson-gold flame tail plume (龙尾焰羽)
        drawFlameTail(&g, tailNode: nodes[0], phase: phase, scale: s)

        // 5. Spine body (carp scales, clam-ribbed ventral belly, golden-crimson dorsal fins)
        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...0.30, veiledShadow: false)

        // Mid-layer auspicious cloud pillow tucked beneath the waist ("踏云而行")
        let midNode = nodes[22]
        drawCloud(
            &g,
            cx: Int(round(midNode.x + sin(phase * 0.5) * 1.5)),
            cy: Int(round(midNode.y + 4.5)),
            scale: 1.0 * s,
            layer: .mid
        )

        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: 0.30...2.0, veiledShadow: false)

        // 6. Near-side articulated dragon limbs (虎掌鹰爪 + 赤金肘毛)
        drawDragonLimb(
            &g,
            hipNode: nodes[hindIdx],
            isFront: false,
            isFarSide: false,
            stridePhase: gaitA,
            groundedY: nil,
            scale: s
        )
        drawDragonLimb(
            &g,
            hipNode: nodes[frontIdx],
            isFront: true,
            isFarSide: false,
            stridePhase: gaitB,
            groundedY: nil,
            scale: s
        )

        // 7. Sculpted "九似" Dragon Head (鹿角、驼头、牛耳、兔/虾目、赤鬣、口角须、颔须)
        let headNode = nodes[count - 1]
        // Keep the head proudly poised (never pitching wildly with the spine wave!)
        let headAngle = motion.lookBack
            ? clamp(axisAngle * 0.35 - 0.10, -0.35, 0.25)
            : clamp(axisAngle * 0.65 + sin(phase * 0.65) * 0.05, -0.82, 0.68)
        let blink = !flags.happy && !flags.typing && !flags.cleaning && (sin(phase * 0.37) > 0.96)
        drawNineResemblancesHead(
            &g,
            hx: headNode.x,
            hy: headNode.y,
            angle: headAngle,
            phase: phase,
            scale: s,
            happy: flags.happy || blink,
            roaring: flags.cleaning || isSwift,
            lookBack: motion.lookBack
        )

        // 8. Luminous Dragon Pearl (火珠 / 额下珠) gracefully poised ahead of the snout
        let pearlDist = 12.2 * s
        let bob = sin(phase * 0.85 + 0.5) * 1.8
        let pAngle = motion.lookBack ? (headAngle + .pi * 0.88) : headAngle
        let pearlX = Int(round(clamp(headNode.x + cos(pAngle) * pearlDist - sin(pAngle) * bob, 5, Double(cols - 6))))
        let pearlY = Int(round(clamp(headNode.y + sin(pAngle) * pearlDist + cos(pAngle) * bob, 5, Double(rows - 6))))
        drawDragonPearl(&g, px: pearlX, py: pearlY, phase: phase, radiant: flags.happy || flags.typing || flags.cleaning || posture == .glidingPearl)

        // 9. Subtle foreground cloud curl & swift ascent wind streaks
        let foreNode = nodes[isDescending ? 10 : 8]
        drawCloud(&g, cx: Int(round(foreNode.x)), cy: Int(round(foreNode.y + 4.0)), scale: 0.92 * s, layer: .bright)
        if isSwift {
            for k in 0..<4 {
                let prog = (phase * 2.2 + Double(k) * 3.1).truncatingRemainder(dividingBy: 14.0)
                let sx = Int(round(centerX + nx * (Double(k - 1) * 7.5 - 3.0) - fx * (prog - 4.0)))
                let sy = Int(round(centerY + ny * (Double(k - 1) * 7.5 - 3.0) - fy * (prog - 4.0)))
                for step in 0..<4 {
                    set(&g, sy - Int(round(fy * Double(step))), sx - Int(round(fx * Double(step))), step == 0 ? "C" : "M")
                }
            }
        }

        // 10. State VFX (兴云吐雾 / 灵目扫尘 / 兴云净世 / 戏珠吉星)
        applyDragonStateVFX(&g, headX: headNode.x, headY: headNode.y, headAngle: headAngle, pearlX: pearlX, pearlY: pearlY, phase: phase, flags: flags)
    }

    // MARK: - 2. Grounded Quadruped Stride: "落地行龙 · 四足踏步"

    private static func renderWalkingDragon(
        _ g: inout [[Character]],
        state: PixelPetState,
        phase: Double,
        motion: DragonMotionState
    ) {
        let s = clamp(motion.bodyScale, 0.86, 1.06)
        let flags = stateFlags(state)
        let groundY = 52.5
        let stepCycle = phase * 1.65 // natural unhurried walking stride
        let bodyBob = abs(sin(stepCycle)) * 0.75

        // Subtle misty ground puffs trailing beneath the stepping paws
        let puffOffset = Int(round(sin(stepCycle) * 1.8))
        drawCloud(&g, cx: 19 - puffOffset, cy: Int(groundY) + 1, scale: 0.62, layer: .mist)
        drawCloud(&g, cx: 40 + puffOffset, cy: Int(groundY) + 1, scale: 0.62, layer: .mist)

        // Regal low-slung strolling spine (traditional Chinese dragon proportion: torso glides sleekly above compact muscular legs):
        // Tail trails gracefully behind -> hind hip at (22, 46) -> supple waist -> chest at (41, 44.8) -> proud arched neck up to head at (46, 31)!
        let count = 46
        var nodes: [SpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let px: Double
            let py: Double
            if t < 0.32 {
                // Graceful curling tail sweeping back and joining hind hip seamlessly
                let u = t / 0.32
                px = 6.0 + u * 16.0
                let tailSway = sin(stepCycle * 0.5 - (1.0 - u) * 2.2) * 1.8 * (1.0 - u)
                py = 46.0 - bodyBob * u - (1.0 - u) * 5.5 + sin(u * .pi) * 2.2 + tailSway
            } else if t < 0.76 {
                // Horizontal muscular torso gliding sleekly ~6px above ground plane
                let u = (t - 0.32) / 0.44
                px = 22.0 + u * 19.0
                let waistDip = sin(u * .pi) * 1.8
                py = 46.0 + waistDip - u * 1.2 - bodyBob
            } else {
                // Proud swan-like S-curved dragon neck rising from chest (41, 44.8) up to head (46, 31.3)
                let u = (t - 0.76) / 0.24
                px = 41.0 + sin(u * .pi * 0.65) * 5.8
                py = 44.8 - u * 13.5 - bodyBob * 0.7
            }
            let r = dragonRadius(at: t, scale: s)
            nodes.append(SpineNode(x: px, y: py, angle: 0, r: r, z: 0.5, t: t))
        }
        computeTangents(&nodes)

        let hindIdx = 16
        let frontIdx = 34
        let diagA = sin(stepCycle)           // front-near & hind-far
        let diagB = sin(stepCycle + .pi)     // front-far & hind-near

        // 1. Far-side legs stepping in diagonal quadruped gait
        drawDragonLimb(&g, hipNode: nodes[hindIdx], isFront: false, isFarSide: true, stridePhase: diagA, groundedY: groundY - 1.0, scale: s)
        drawDragonLimb(&g, hipNode: nodes[frontIdx], isFront: true, isFarSide: true, stridePhase: diagB, groundedY: groundY - 1.0, scale: s)

        // 2. Flame tail & torso spine
        drawFlameTail(&g, tailNode: nodes[0], phase: phase, scale: s)
        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: false)

        // 3. Near-side legs stepping cleanly on the desktop ground plane
        drawDragonLimb(&g, hipNode: nodes[hindIdx], isFront: false, isFarSide: false, stridePhase: diagB, groundedY: groundY, scale: s)
        drawDragonLimb(&g, hipNode: nodes[frontIdx], isFront: true, isFarSide: false, stridePhase: diagA, groundedY: groundY, scale: s)

        // 4. Keep clean auspicious cloud puffs under paws (no dotted shadow line)

        // 5. Noble "九似" Dragon Head held high & proud while striding
        let headNode = nodes[count - 1]
        let headAngle = motion.lookBack ? 0.08 : (-0.06 + sin(stepCycle) * 0.04)
        let blink = !flags.happy && !flags.typing && !flags.cleaning && (sin(phase * 0.37) > 0.96)
        drawNineResemblancesHead(
            &g,
            hx: headNode.x,
            hy: headNode.y,
            angle: headAngle,
            phase: phase,
            scale: s,
            happy: flags.happy || blink,
            roaring: flags.cleaning,
            lookBack: motion.lookBack
        )

        // 6. Floating Dragon Pearl bobbing gently ahead of the striding dragon
        let pearlX = Int(round(clamp(headNode.x + (motion.lookBack ? -12.0 : 11.5), 5, Double(cols - 6))))
        let pearlY = Int(round(clamp(headNode.y + 1.5 + sin(phase * 1.1) * 1.8, 6, Double(rows - 8))))
        drawDragonPearl(&g, px: pearlX, py: pearlY, phase: phase, radiant: flags.happy || flags.typing || flags.cleaning)
        applyDragonStateVFX(&g, headX: headNode.x, headY: headNode.y, headAngle: headAngle, pearlX: pearlX, pearlY: pearlY, phase: phase, flags: flags)
    }

    // MARK: - 3. Cloud-Veiled Dragon: "穿云破雾 · 神龙见首不见尾" (《九龙图》式虚实相生)

    private static func renderCloudVeiledDragon(
        _ g: inout [[Character]],
        state: PixelPetState,
        phase: Double,
        motion: DragonMotionState
    ) {
        let s = clamp(motion.bodyScale, 0.85, 1.08)
        let flags = stateFlags(state)
        let axisAngle = clamp(motion.pitch, -0.58, 0.58)
        let fx = cos(axisAngle), fy = sin(axisAngle)
        let nx = -fy, ny = fx

        // Grand sweeping calligraphic arch spanning the canvas so the dragon feels colossal
        let spineLen = 47.0 * s
        let centerX = 31.0
        let centerY = 32.5 + sin(phase * 0.45) * 1.0

        let count = 52
        var nodes: [SpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let along = (t - 0.5) * spineLen
            let baseCurve = -sin(t * .pi * 2.15 - 0.35) * 8.2 * s
            let slowDrift = sin(phase * 0.75 - (1.0 - t) * 2.5) * (0.6 + 2.2 * (1.0 - t)) * s
            let lateral = baseCurve + slowDrift
            let px = centerX + fx * along + nx * lateral
            let py = centerY + fy * along + ny * lateral
            let r = dragonRadius(at: t, scale: s)
            // Distinct emerging crests (head, mid dorsal arch, tail tip) & recessed cloud troughs
            let z = sin(t * .pi * 2.15 + 0.35)
            nodes.append(SpineNode(x: px, y: py, angle: axisAngle, r: r, z: z, t: t))
        }
        computeTangents(&nodes)

        // 1. Deep background ink-cloud sea (浓云远景)
        drawCloudBank(&g, cx: 18, cy: 36, width: 22, height: 11, layer: .mist)
        drawCloudBank(&g, cx: 36, cy: 30, width: 22, height: 11, layer: .mist)
        drawCloudBank(&g, cx: 46, cy: 38, width: 18, height: 9, layer: .mist)

        // 2. Shadowed body segments receding into mist ("虚" — ink-jade shadow)
        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...0.12, veiledShadow: true)

        // 3. Thick middle cloud billows veiling mid-trunk & tail base ("神龙见首不见尾")
        let veil1 = nodes[12]
        let veil2 = nodes[35]
        drawCloudBank(&g, cx: Int(round(veil1.x)), cy: Int(round(veil1.y + 1.0)), width: 19, height: 11, layer: .mid)
        drawCloudBank(&g, cx: Int(round(veil2.x)), cy: Int(round(veil2.y + 1.5)), width: 18, height: 10, layer: .mid)
        drawCloud(&g, cx: Int(round(veil1.x - 4)), cy: Int(round(veil1.y - 2)), scale: 1.25, layer: .bright)
        drawCloud(&g, cx: Int(round(veil2.x + 1)), cy: Int(round(veil2.y + 2)), scale: 1.25, layer: .bright)

        // 4. Emerging crisp solid parts ("实"):
        drawFlameTail(&g, tailNode: nodes[0], phase: phase, scale: s)
        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: 0.12...2.0, veiledShadow: false)

        // One muscular tiger-eagle claw reaching dramatically out of the cloud rift!
        let clawNode = nodes[28]
        drawDragonLimb(&g, hipNode: clawNode, isFront: true, isFarSide: false, stridePhase: sin(phase * 0.8), groundedY: nil, scale: s * 1.05)

        // Majestic "九似" dragon head surging out of the front cloud bank!
        let headNode = nodes[count - 3]
        let headAngle = clamp(axisAngle * 0.55 + sin(phase * 0.5) * 0.06, -0.75, 0.65)
        let blink = !flags.happy && !flags.typing && !flags.cleaning && (sin(phase * 0.37) > 0.96)
        drawNineResemblancesHead(
            &g,
            hx: headNode.x,
            hy: headNode.y,
            angle: headAngle,
            phase: phase,
            scale: s * 1.06,
            happy: flags.happy || blink,
            roaring: flags.cleaning,
            lookBack: motion.lookBack
        )

        // 5. Foreground billowing clouds framing the emerging head, arch & claw (虚实相生)
        drawCloud(&g, cx: Int(round(headNode.x - fx * 6.0)), cy: Int(round(headNode.y - fy * 6.0 + 3.5)), scale: 1.15, layer: .bright)
        drawCloud(&g, cx: Int(round(clawNode.x - 4.0)), cy: Int(round(clawNode.y + 5.0)), scale: 1.05, layer: .bright)
        drawCloud(&g, cx: Int(round(nodes[6].x + 2.0)), cy: Int(round(nodes[6].y + 2.0)), scale: 1.0, layer: .mid)

        let pearlX = Int(round(clamp(headNode.x + cos(headAngle) * 11.5, 5, Double(cols - 6))))
        let pearlY = Int(round(clamp(headNode.y + sin(headAngle) * 11.5 + sin(phase) * 1.5, 5, Double(rows - 6))))
        drawDragonPearl(&g, px: pearlX, py: pearlY, phase: phase, radiant: flags.happy || flags.typing || flags.cleaning)
        applyDragonStateVFX(&g, headX: headNode.x, headY: headNode.y, headAngle: headAngle, pearlX: pearlX, pearlY: pearlY, phase: phase, flags: flags)
    }

    // MARK: - 4. Cloud Peek & Look-Back: "回首探身 · 隐介藏形"

    private static func renderCloudPeek(
        _ g: inout [[Character]],
        state: PixelPetState,
        phase: Double,
        motion: DragonMotionState
    ) {
        let s = clamp(motion.bodyScale, 0.84, 1.06)
        let flags = stateFlags(state)
        let sway = sin(phase * 0.65) * 1.3

        drawCloudBank(&g, cx: 28, cy: 40, width: 22, height: 11, layer: .mist)
        drawCloudBank(&g, cx: 36, cy: 33, width: 18, height: 9, layer: .mist)

        var hiddenNodes: [SpineNode] = []
        for i in 0..<24 {
            let t = Double(i) / 23.0
            let ang = .pi * 1.15 - t * (.pi * 0.92)
            let x = 28.0 + cos(ang) * 16.0 * s
            let y = 37.0 - sin(ang) * 11.0 * s + sway * 0.4
            hiddenNodes.append(SpineNode(x: x, y: y, angle: 0, r: (2.3 + sin(t * .pi) * 0.5) * s, z: -0.5, t: t))
        }
        computeTangents(&hiddenNodes)
        drawSpineSegments(&g, nodes: hiddenNodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: true)

        drawCloudBank(&g, cx: 24, cy: 42, width: 20, height: 9, layer: .mid)
        drawCloudBank(&g, cx: 42, cy: 39, width: 15, height: 8, layer: .mid)

        var neckNodes: [SpineNode] = []
        for i in 0..<14 {
            let t = Double(i) / 13.0
            let x = 39.0 + sin(t * .pi * 0.8) * 4.2 * s
            let y = 37.0 - t * 14.5 * s + sway * t
            neckNodes.append(SpineNode(x: x, y: y, angle: -1.4, r: (2.35 - t * 0.55) * s, z: 0.8, t: 0.75 + t * 0.25))
        }
        computeTangents(&neckNodes)
        drawSpineSegments(&g, nodes: neckNodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: false)

        let headNode = neckNodes[neckNodes.count - 1]
        let blink = !flags.happy && !flags.typing && !flags.cleaning && (sin(phase * 0.35) > 0.96)
        drawNineResemblancesHead(
            &g,
            hx: headNode.x,
            hy: headNode.y,
            angle: 0.12 + sin(phase * 0.55) * 0.06,
            phase: phase,
            scale: s * 1.05,
            happy: flags.happy || blink,
            roaring: flags.cleaning,
            lookBack: true
        )

        let clawAnchor = SpineNode(x: 24.5, y: 35.5 + sway * 0.5, angle: 0.1, r: 2.1, z: 1.0, t: 0.65)
        drawDragonLimb(&g, hipNode: clawAnchor, isFront: true, isFarSide: false, stridePhase: 0.2, groundedY: nil, scale: s)

        drawCloud(&g, cx: 36, cy: 38, scale: 1.2, layer: .bright)
        drawCloud(&g, cx: 20, cy: 43, scale: 1.1, layer: .bright)
        drawCloud(&g, cx: 46, cy: 42, scale: 0.95, layer: .bright)

        let pearlX = Int(round(20.0 + sin(phase * 0.8) * 1.4))
        let pearlY = Int(round(22.0 + cos(phase * 0.7) * 1.8))
        drawDragonPearl(&g, px: pearlX, py: pearlY, phase: phase, radiant: true)
        applyDragonStateVFX(&g, headX: headNode.x, headY: headNode.y, headAngle: .pi - 0.12, pearlX: pearlX, pearlY: pearlY, phase: phase, flags: flags)
    }

    // MARK: - 5. Coiled Dragon: "盘曲护珠 · 龙能小而隐"

    private static func renderCoiledDragon(
        _ g: inout [[Character]],
        state: PixelPetState,
        phase: Double,
        motion: DragonMotionState
    ) {
        let s = clamp(motion.bodyScale, 0.78, 0.98)
        let flags = stateFlags(state)
        let breathe = sin(phase * 0.75) * 0.7

        drawCloud(&g, cx: 18, cy: 44, scale: 1.0, layer: .mist)
        drawCloud(&g, cx: 46, cy: 43, scale: 0.95, layer: .mist)
        drawCloud(&g, cx: 32, cy: 49, scale: 1.15, layer: .mid)

        let cx = 32.0
        let cy = 32.0 + breathe * 0.6
        let rx = 14.5 * s
        let ry = 13.0 * s

        let count = 48
        var nodes: [SpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let ang = 0.55 + t * (.pi * 1.52)
            let ripple = sin(t * .pi * 2.0 - phase * 0.7) * 0.6 * s
            let px = cx + cos(ang) * (rx + ripple)
            let py = cy + sin(ang) * (ry + ripple)
            let r = dragonRadius(at: t, scale: s)
            nodes.append(SpineNode(x: px, y: py, angle: ang + .pi * 0.5, r: r, z: 0.5, t: t))
        }
        computeTangents(&nodes)

        drawFlameTail(&g, tailNode: nodes[0], phase: phase, scale: s)
        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: false)

        drawDragonLimb(&g, hipNode: nodes[16], isFront: false, isFarSide: false, stridePhase: 0.0, groundedY: nil, scale: s * 0.92)
        drawDragonLimb(&g, hipNode: nodes[34], isFront: true, isFarSide: false, stridePhase: 0.3, groundedY: nil, scale: s * 0.92)

        let headNode = nodes[count - 1]
        let blink = !flags.happy && !flags.typing && !flags.cleaning && (sin(phase * 0.35) > 0.95)
        drawNineResemblancesHead(
            &g,
            hx: headNode.x - 1.0,
            hy: headNode.y + 1.0,
            angle: -0.28,
            phase: phase,
            scale: s * 1.02,
            happy: flags.happy || blink,
            roaring: flags.cleaning,
            lookBack: true
        )

        let pearlX = Int(round(cx + sin(phase * 0.8) * 1.1))
        let pearlY = Int(round(cy + cos(phase * 0.9) * 1.2))
        drawDragonPearl(&g, px: pearlX, py: pearlY, phase: phase, radiant: true)
        drawCloud(&g, cx: 24, cy: 46, scale: 0.95, layer: .bright)
        applyDragonStateVFX(&g, headX: headNode.x, headY: headNode.y, headAngle: .pi - 0.25, pearlX: pearlX, pearlY: pearlY, phase: phase, flags: flags)
    }

    // MARK: - 6. Emerging from Abyssal Waves: "潜渊出水 · 破浪腾空"

    private static func renderEmergingWaves(
        _ g: inout [[Character]],
        state: PixelPetState,
        phase: Double,
        motion: DragonMotionState
    ) {
        let s = clamp(motion.bodyScale, 0.88, 1.08)
        let flags = stateFlags(state)

        drawCloud(&g, cx: 18, cy: 18, scale: 0.9, layer: .mist)
        drawCloud(&g, cx: 48, cy: 16, scale: 0.85, layer: .mist)
        drawOceanWaves(&g, baseTopY: 43.0, phase: phase * 0.95, backLayer: true)

        let count = 44
        var nodes: [SpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let px: Double
            let py: Double
            let z: Double
            if t < 0.48 {
                let u = t / 0.48
                px = 10.0 + u * 21.0
                py = 48.0 - sin(u * .pi) * 13.5 * s + sin(phase * 0.9 + u * 2.5) * 0.9
                z = (u > 0.15 && u < 0.78) ? 0.6 : -0.6
            } else {
                let u = (t - 0.48) / 0.52
                px = 31.0 + u * 11.0 * s + sin(u * .pi * 1.15 - phase * 0.6) * 2.4 * s
                py = 47.0 - u * 26.5 * s
                z = (u > 0.18) ? 0.8 : -0.5
            }
            let r = dragonRadius(at: t, scale: s)
            nodes.append(SpineNode(x: px, y: py, angle: -0.9, r: r, z: z, t: t))
        }
        computeTangents(&nodes)

        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...0.0, veiledShadow: true)
        drawOceanWaves(&g, baseTopY: 46.5, phase: phase * 1.15, backLayer: false)
        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: 0.0...2.0, veiledShadow: false)

        drawDragonLimb(&g, hipNode: nodes[33], isFront: true, isFarSide: false, stridePhase: 0.5, groundedY: nil, scale: s)

        let headNode = nodes[count - 1]
        let headAngle = -0.36 + sin(phase * 0.65) * 0.07
        let blink = !flags.happy && !flags.typing && !flags.cleaning && (sin(phase * 0.37) > 0.96)
        drawNineResemblancesHead(
            &g,
            hx: headNode.x,
            hy: headNode.y,
            angle: headAngle,
            phase: phase,
            scale: s * 1.03,
            happy: flags.happy || blink,
            roaring: true,
            lookBack: false
        )

        drawCloud(&g, cx: 31, cy: 46, scale: 0.9, layer: .bright)
        for k in 0..<10 {
            let p = (phase * 1.5 + Double(k) * 0.75).truncatingRemainder(dividingBy: 3.4)
            let side = (k % 2 == 0) ? 1.0 : -1.0
            let sx = Int(round(32.0 + side * (2.5 + p * 3.4)))
            let sy = Int(round(45.0 - p * 4.8 + p * p * 1.05))
            set(&g, sy, sx, k % 2 == 0 ? "C" : "K")
        }

        let pearlX = Int(round(clamp(headNode.x + 11.5, 6, Double(cols - 6))))
        let pearlY = Int(round(clamp(headNode.y - 3.5 + sin(phase) * 1.5, 6, Double(rows - 6))))
        drawDragonPearl(&g, px: pearlX, py: pearlY, phase: phase, radiant: true)
        applyDragonStateVFX(&g, headX: headNode.x, headY: headNode.y, headAngle: headAngle, pearlX: pearlX, pearlY: pearlY, phase: phase, flags: flags)
    }

    // MARK: - 7. Sleeping Form: "隐则潜伏于波涛之内" (潜龙勿用)

    private static func renderSleepingInWaves(_ g: inout [[Character]], phase: Double) {
        drawCloud(&g, cx: 16, cy: 22, scale: 1.0, layer: .mist)
        drawCloud(&g, cx: 44, cy: 24, scale: 0.9, layer: .mist)

        let breathe = sin(phase * 0.65) * 0.8
        let cx = 29.0
        let cy = 41.0 + breathe
        let rx = 15.5
        let ry = 8.0

        var nodes: [SpineNode] = []
        for i in 0..<42 {
            let t = Double(i) / 41.0
            let ang = .pi * 1.06 - t * (.pi * 1.12)
            let px = cx + cos(ang) * rx
            let py = cy - sin(ang) * ry
            let r = dragonRadius(at: t, scale: 0.95)
            nodes.append(SpineNode(x: px, y: py, angle: 0, r: r, z: 0.5, t: t))
        }
        computeTangents(&nodes)

        drawOceanWaves(&g, baseTopY: 43.0, phase: phase * 0.6, backLayer: true)
        drawSpineSegments(&g, nodes: nodes, phase: phase * 0.5, zRange: (-2.0)...2.0, veiledShadow: false)

        let headNode = nodes[nodes.count - 1]
        drawNineResemblancesHead(
            &g,
            hx: headNode.x - 1.0,
            hy: headNode.y - 2.0,
            angle: 0.10,
            phase: phase * 0.35,
            scale: 0.95,
            happy: true,
            roaring: false,
            lookBack: false
        )
        drawDragonPearl(&g, px: 54, py: Int(round(39.0 + sin(phase * 0.65 + 1.0) * 0.8)), phase: phase * 0.45, radiant: false)
        drawOceanWaves(&g, baseTopY: 46.5, phase: phase * 0.75, backLayer: false)

        let zLift = Int(round(sin(phase * 0.85) * 1.5))
        let zc = 45, zr = 22 + zLift
        plot(&g, [(zr, zc), (zr, zc + 1), (zr, zc + 2), (zr + 1, zc + 1), (zr + 2, zc), (zr + 2, zc + 1), (zr + 2, zc + 2)], "Z")
        plot(&g, [(zr - 4, zc + 4), (zr - 4, zc + 5), (zr - 3, zc + 5), (zr - 2, zc + 4), (zr - 2, zc + 5)], "Z")
    }

    // MARK: - 8. Screen-Edge Exploration Peek: "扒缘望气 · 探首巡屏"

    private static func renderEdgePeekDragon(
        _ g: inout [[Character]],
        edge: PetScreenEdge,
        look: PetPeekDirection,
        phase: Double,
        motion: DragonMotionState
    ) {
        let s = clamp(motion.bodyScale, 0.88, 1.04)
        let sway = sin(phase * 0.85) * 1.2

        if edge == .left || edge == .right {
            // Clinging along the vertical screen border (always composed facing +X; panel mirrors for .left)
            drawCloud(&g, cx: 24, cy: 48, scale: 1.0, layer: .mist)
            drawCloud(&g, cx: 42, cy: 50, scale: 0.9, layer: .mid)

            let headTiltY: Double
            let headAngle: Double
            switch look {
            case .up:
                headTiltY = -4.5
                headAngle = -0.58
            case .down:
                headTiltY = 4.5
                headAngle = 0.56
            default:
                headTiltY = 0.0
                headAngle = 0.02
            }

            // Coiled vertical clinging spine: tail curls low-left -> body hugs right border -> neck leans out peering up/down
            let count = 44
            var nodes: [SpineNode] = []
            nodes.reserveCapacity(count)
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let px: Double
                let py: Double
                if t < 0.35 {
                    let u = t / 0.35
                    px = 18.0 + u * 23.0
                    py = 52.0 - sin(u * .pi * 0.8) * 6.0 + sway * (1.0 - u)
                } else if t < 0.78 {
                    let u = (t - 0.35) / 0.43
                    px = 41.0 + sin(u * .pi) * 6.0 + u * 5.0
                    py = 48.0 - u * 20.0
                } else {
                    let u = (t - 0.78) / 0.22
                    px = 46.0 + u * 6.5
                    py = 28.0 - u * 2.0 + u * headTiltY
                }
                let r = dragonRadius(at: t, scale: s)
                nodes.append(SpineNode(x: px, y: py, angle: 0, r: r, z: 0.5, t: t))
            }
            computeTangents(&nodes)

            drawFlameTail(&g, tailNode: nodes[0], phase: phase, scale: s)
            drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: false)

            // Two compact tiger-eagle claws gripping firmly toward the vertical edge
            let hindGrip = SpineNode(x: nodes[18].x + 1.5, y: nodes[18].y, angle: -0.3, r: nodes[18].r, z: 1.0, t: 0.40)
            let frontGrip = SpineNode(x: nodes[33].x + 1.5, y: nodes[33].y, angle: -0.1, r: nodes[33].r, z: 1.0, t: 0.75)
            drawDragonLimb(&g, hipNode: hindGrip, isFront: false, isFarSide: false, stridePhase: 0.1, groundedY: nil, scale: s * 0.92)
            drawDragonLimb(&g, hipNode: frontGrip, isFront: true, isFarSide: false, stridePhase: 0.3, groundedY: nil, scale: s * 0.95)

            let headNode = nodes[count - 1]
            drawNineResemblancesHead(
                &g,
                hx: headNode.x,
                hy: headNode.y,
                angle: headAngle,
                phase: phase,
                scale: s,
                happy: false,
                roaring: false,
                lookBack: false
            )

            // Floating curiosity pearl glimmer in gaze direction
            let gx = Int(round(clamp(headNode.x + cos(headAngle) * 10.0, 6, Double(cols - 5))))
            let gy = Int(round(clamp(headNode.y + sin(headAngle) * 10.0, 6, Double(rows - 6))))
            drawDragonPearl(&g, px: gx, py: gy, phase: phase, radiant: true)
        } else {
            // Horizontal ledge peek (.bottom or .top): gripping the horizontal border and looking left & right
            let isTop = (edge == .top)
            let baseY = isTop ? 22.0 : 46.0
            drawCloud(&g, cx: 22, cy: Int(baseY) + (isTop ? -4 : 5), scale: 0.95, layer: .mist)
            drawCloud(&g, cx: 42, cy: Int(baseY) + (isTop ? -4 : 5), scale: 0.85, layer: .mid)

            let count = 44
            var nodes: [SpineNode] = []
            nodes.reserveCapacity(count)
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let px = 10.0 + t * 35.0
                let arch = sin(t * .pi * 1.4) * (isTop ? 3.2 : -3.2)
                let neckLift = (t > 0.74) ? pow((t - 0.74) / 0.26, 1.2) * (isTop ? 8.5 : -9.5) : 0.0
                let py = baseY + arch + neckLift + sway * (1.0 - t) * 0.7
                let r = dragonRadius(at: t, scale: s)
                nodes.append(SpineNode(x: px, y: py, angle: 0, r: r, z: 0.5, t: t))
            }
            computeTangents(&nodes)

            drawFlameTail(&g, tailNode: nodes[0], phase: phase, scale: s)
            drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: false)

            let gripY: Double? = isTop ? nil : (baseY + 6.0)
            drawDragonLimb(&g, hipNode: nodes[16], isFront: false, isFarSide: false, stridePhase: 0.0, groundedY: gripY, scale: s * 0.92)
            drawDragonLimb(&g, hipNode: nodes[33], isFront: true, isFarSide: false, stridePhase: 0.25, groundedY: gripY, scale: s * 0.95)

            let headNode = nodes[count - 1]
            let headAngle = isTop ? 0.28 : -0.12
            drawNineResemblancesHead(
                &g,
                hx: headNode.x,
                hy: headNode.y,
                angle: headAngle,
                phase: phase,
                scale: s,
                happy: false,
                roaring: false,
                lookBack: false
            )
            let px = Int(round(clamp(headNode.x + 11.0, 6, Double(cols - 5))))
            let py = Int(round(clamp(headNode.y + (isTop ? 3.0 : -1.5), 6, Double(rows - 6))))
            drawDragonPearl(&g, px: px, py: py, phase: phase, radiant: true)
        }
    }

    // MARK: - 9. Picked-Up / Lifted Dragon: "提拎龙颈 · 龙尾晃荡"

    private static func renderLiftedDragon(_ g: inout [[Character]], swing: Double, phase: Double) {
        let clampedSwing = clamp(swing, -1.0, 1.0)
        let pivotX = 32.0
        let pivotY = 14.0
        let s = 0.94

        // Subtle golden grip sparkle right at the scruff pinch point
        let sparkle = Int(phase * 4) % 2 == 0
        plot(&g, [(10, 31), (10, 32), (10, 33), (9, 32)], sparkle ? "A" : "W")

        // Vertical dangling S-curve spine hanging from the nape down toward the tail
        let count = 46
        var nodes: [SpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let hang = 1.0 - t
            let pendulumX = clampedSwing * pow(hang, 1.15) * 16.5
            let wiggle = sin(phase * 3.4 - hang * 4.2) * (1.2 + hang * 3.8)
            let sCurl = sin(hang * .pi * 1.9) * 5.2
            let px = pivotX + pendulumX + sCurl + wiggle * 0.55
            let py = pivotY + hang * 38.5
            let r = dragonRadius(at: t, scale: s)
            nodes.append(SpineNode(x: px, y: py, angle: -.pi * 0.5, r: r, z: 0.5, t: t))
        }
        computeTangents(&nodes)

        // Flailing four claws dangling in mid-air
        let flailA = sin(phase * 5.0) * 1.5
        let flailB = sin(phase * 5.0 + .pi) * 1.5
        drawDragonLimb(&g, hipNode: nodes[16], isFront: false, isFarSide: true, stridePhase: flailB, groundedY: nil, scale: s * 0.95)
        drawDragonLimb(&g, hipNode: nodes[33], isFront: true, isFarSide: true, stridePhase: flailA, groundedY: nil, scale: s * 0.95)

        drawFlameTail(&g, tailNode: nodes[0], phase: phase * 1.6, scale: s)
        drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: false)

        drawDragonLimb(&g, hipNode: nodes[16], isFront: false, isFarSide: false, stridePhase: flailA, groundedY: nil, scale: s * 0.95)
        drawDragonLimb(&g, hipNode: nodes[33], isFront: true, isFarSide: false, stridePhase: flailB, groundedY: nil, scale: s * 0.95)

        // Startled noble dragon head tilted slightly by the scruff lift
        let headNode = nodes[count - 1]
        let headAngle = clamp(clampedSwing * 0.35 + sin(phase * 2.5) * 0.08, -0.45, 0.45)
        drawNineResemblancesHead(
            &g,
            hx: headNode.x + 1.5,
            hy: headNode.y + 1.0,
            angle: headAngle,
            phase: phase * 1.8,
            scale: s * 1.02,
            happy: false,
            roaring: abs(clampedSwing) > 0.35,
            lookBack: false
        )

        // Dragon Pearl orbiting playfully around the lifted dragon
        let orbitA = phase * 2.6
        let pearlX = Int(round(clamp(pivotX + cos(orbitA) * 16.0, 5, Double(cols - 6))))
        let pearlY = Int(round(clamp(pivotY + 6.0 + sin(orbitA) * 6.5, 5, Double(rows - 6))))
        drawDragonPearl(&g, px: pearlX, py: pearlY, phase: phase * 1.5, radiant: true)
    }

    // MARK: - 10. Signature Stage Exit & Entrance: "雷云漩涡 · 乘雷腾霄 / 破云降临"

    private static func renderStageDragon(_ g: inout [[Character]], isEntrance: Bool, progress: Double, phase: Double) {
        let t = clamp(progress, 0.0, 1.0)
        let easeOut = 1.0 - pow(1.0 - t, 3.0)
        let easeIn = t * t * t

        // Swirling thundercloud vortex canopy
        let cloudIntensity = isEntrance ? (1.0 - t * 0.55) : (0.45 + t * 0.55)
        let vortexY = isEntrance ? Int(round(18.0 + (1.0 - easeOut) * 10.0)) : Int(round(20.0 - easeIn * 6.0))
        let bankW = Int(round(24.0 + cloudIntensity * 18.0))
        drawCloudBank(&g, cx: 32, cy: vortexY, width: bankW, height: 12, layer: .mist)
        drawCloudBank(&g, cx: 22, cy: vortexY + 3, width: bankW / 2 + 4, height: 9, layer: .mid)
        drawCloudBank(&g, cx: 42, cy: vortexY + 3, width: bankW / 2 + 4, height: 9, layer: .mid)

        // Crackling golden-cyan lightning bolts!
        let showBolt = isEntrance ? (t < 0.72) : (t > 0.20 && t < 0.92)
        if showBolt {
            let boltSeed = Int(phase * 6.0) % 3
            drawDragonLightning(&g, startX: 16 + boltSeed * 3, startY: 8, endX: 25 + boltSeed * 2, endY: 52, ch: "K")
            drawDragonLightning(&g, startX: 48 - boltSeed * 3, startY: 6, endX: 39 - boltSeed * 2, endY: 50, ch: "A")
        }

        // Swirling spiritual aura sparks
        for i in 0..<12 {
            let ang = phase * 3.5 + Double(i) * (.pi * 2.0 / 12.0)
            let rad = (isEntrance ? (22.0 * (1.0 - easeOut * 0.5)) : (10.0 + easeIn * 16.0))
            let sx = Int(round(32.0 + cos(ang) * rad))
            let sy = Int(round(32.0 + sin(ang) * rad * 0.65))
            set(&g, sy, sx, i % 3 == 0 ? "W" : (i % 2 == 0 ? "A" : "K"))
        }

        // Dragon body visibility & vertical dive/ascension choreography
        let visibleScale = isEntrance ? (0.48 + easeOut * 0.56) : (1.02 - easeIn * 0.60)
        let showBody = isEntrance ? (t > 0.10) : (t < 0.86)
        if showBody {
            let yShift = isEntrance ? (-(1.0 - easeOut) * 26.0) : (-easeIn * 28.0)
            let angle = isEntrance ? (0.42 * (1.0 - easeOut) - 0.14) : (-0.82 - easeIn * 0.35)
            let fx = cos(angle), fy = sin(angle)
            let nx = -fy, ny = fx
            let spineLen = 38.0 * visibleScale
            let cx = 31.0
            let cy = 35.0 + yShift

            let count = 44
            var nodes: [SpineNode] = []
            nodes.reserveCapacity(count)
            for i in 0..<count {
                let u = Double(i) / Double(count - 1)
                let along = (u - 0.5) * spineLen
                let coil = sin(u * .pi * 2.1 - phase * 2.6) * (6.2 * visibleScale)
                let px = cx + fx * along + nx * coil
                let py = cy + fy * along + ny * coil
                let r = dragonRadius(at: u, scale: visibleScale)
                nodes.append(SpineNode(x: px, y: py, angle: angle, r: r, z: 0.5, t: u))
            }
            computeTangents(&nodes)

            drawFlameTail(&g, tailNode: nodes[0], phase: phase * 1.8, scale: visibleScale)
            drawSpineSegments(&g, nodes: nodes, phase: phase, zRange: (-2.0)...2.0, veiledShadow: false)
            drawDragonLimb(&g, hipNode: nodes[15], isFront: false, isFarSide: false, stridePhase: sin(phase * 3.5), groundedY: nil, scale: visibleScale)
            drawDragonLimb(&g, hipNode: nodes[31], isFront: true, isFarSide: false, stridePhase: cos(phase * 3.5), groundedY: nil, scale: visibleScale)

            let headNode = nodes[count - 1]
            drawNineResemblancesHead(
                &g,
                hx: headNode.x,
                hy: headNode.y,
                angle: angle * 0.7,
                phase: phase * 1.5,
                scale: visibleScale * 1.04,
                happy: false,
                roaring: true,
                lookBack: false
            )

            let px = Int(round(clamp(headNode.x + cos(angle) * 11.0 * visibleScale, 5, Double(cols - 6))))
            let py = Int(round(clamp(headNode.y + sin(angle) * 11.0 * visibleScale, 5, Double(rows - 6))))
            drawDragonPearl(&g, px: px, py: py, phase: phase * 2.0, radiant: true)
        }

        // Foreground billowing bright cloud veil framing the portal
        drawCloud(&g, cx: 20, cy: vortexY + 6, scale: 1.1 * cloudIntensity, layer: .bright)
        drawCloud(&g, cx: 44, cy: vortexY + 5, scale: 1.1 * cloudIntensity, layer: .bright)
    }

    private static func drawDragonLightning(_ g: inout [[Character]], startX: Int, startY: Int, endX: Int, endY: Int, ch: Character) {
        let steps = 14
        var cx = Double(startX)
        var cy = Double(startY)
        let dx = Double(endX - startX) / Double(steps)
        let dy = Double(endY - startY) / Double(steps)
        for i in 0...steps {
            let jitter = (i == 0 || i == steps) ? 0.0 : ((i % 2 == 0 ? 1.0 : -1.0) * 2.8)
            let px = Int(round(cx + jitter))
            let py = Int(round(cy))
            set(&g, py, px, i % 3 == 0 ? "W" : ch)
            set(&g, py, px + 1, ch)
            cx += dx
            cy += dy
        }
    }

    // MARK: - Spine, Articulated Tiger-Eagle Limbs & "九似" Dragon Head Sub-Composers

    private struct StateFlags {
        var happy: Bool
        var typing: Bool
        var overheated: Bool
        var scanning: Bool
        var cleaning: Bool
    }

    private static func stateFlags(_ state: PixelPetState) -> StateFlags {
        switch state {
        case .happy:
            return StateFlags(happy: true, typing: false, overheated: false, scanning: false, cleaning: false)
        case .typing(_, let hot):
            return StateFlags(happy: false, typing: true, overheated: hot, scanning: false, cleaning: false)
        case .scanningSkill:
            return StateFlags(happy: false, typing: false, overheated: false, scanning: true, cleaning: false)
        case .cleaningSkill:
            return StateFlags(happy: false, typing: false, overheated: false, scanning: false, cleaning: true)
        default:
            return StateFlags(happy: false, typing: false, overheated: false, scanning: false, cleaning: false)
        }
    }

    private static func computeTangents(_ nodes: inout [SpineNode]) {
        guard nodes.count >= 2 else { return }
        for i in 0..<nodes.count {
            let prev = nodes[max(0, i - 1)]
            let next = nodes[min(nodes.count - 1, i + 1)]
            nodes[i].angle = atan2(next.y - prev.y, next.x - prev.x)
        }
    }

    private static func drawSpineSegments(
        _ g: inout [[Character]],
        nodes: [SpineNode],
        phase: Double,
        zRange: ClosedRange<Double>,
        veiledShadow: Bool
    ) {
        let outlineCh: Character = veiledShadow ? "D" : "O"
        for node in nodes where zRange.contains(node.z) {
            let outerR = Int(ceil(node.r + 1.0))
            let cx = Int(round(node.x)), cy = Int(round(node.y))
            for dy in -outerR...outerR {
                for dx in -outerR...outerR {
                    if hypot(Double(dx), Double(dy)) <= node.r + 0.90 {
                        set(&g, cy + dy, cx + dx, outlineCh)
                    }
                }
            }
        }

        // Carp scales (鳞似鱼/鲤) + Ribbed clam-shell belly (腹似蜃) + Dorsal fin crest (背鳍)
        for (idx, node) in nodes.enumerated() where zRange.contains(node.z) {
            let innerR = Int(ceil(node.r))
            let cx = Int(round(node.x)), cy = Int(round(node.y))
            let ux = sin(node.angle), uy = -cos(node.angle)
            for dy in -innerR...innerR {
                for dx in -innerR...innerR {
                    let dist = hypot(Double(dx), Double(dy))
                    guard dist <= node.r - 0.05 else { continue }
                    if veiledShadow {
                        set(&g, cy + dy, cx + dx, (idx + dx + dy) % 3 == 0 ? "N" : "D")
                        continue
                    }
                    let upProj = Double(dx) * ux + Double(dy) * uy
                    let ch: Character
                    if upProj <= -(node.r - 1.05) && node.t > 0.14 {
                        // Ventral clam-plate ribbing (腹似蜃)
                        ch = (idx % 3 == 0) ? "A" : "W"
                    } else if upProj >= (node.r - 0.80) && (idx % 2 == 0) {
                        ch = "L"
                    } else if ((idx + dx) % 3 == 0) && ((dy + idx) % 2 == 0) {
                        // Layered carp scale pocket shadow
                        ch = "S"
                    } else {
                        ch = "B"
                    }
                    set(&g, cy + dy, cx + dx, ch)
                }
            }

            // Sweeping golden-crimson dorsal ridge fins
            if !veiledShadow && idx >= 4 && idx <= nodes.count - 4 && idx % 3 == 0 {
                let crestDist = node.r + 1.1
                let rx = Int(round(node.x + ux * crestDist))
                let ry = Int(round(node.y + uy * crestDist))
                set(&g, ry, rx, (idx % 6 == 0) ? "A" : "R")
                if idx % 6 == 0 && node.t > 0.20 {
                    set(&g, Int(round(node.y + uy * (crestDist + 1.1))), Int(round(node.x + ux * (crestDist + 1.1))), "R")
                }
            }
        }
    }

    private static func drawFlameTail(_ g: inout [[Character]], tailNode: SpineNode, phase: Double, scale: Double) {
        let bx = -cos(tailNode.angle), by = -sin(tailNode.angle)
        let nx = -by, ny = bx
        for step in 1...7 {
            let d = Double(step) * scale
            let sway = sin(phase * 1.10 + Double(step) * 0.55) * (0.4 + Double(step) * 0.22)
            let tx = Int(round(tailNode.x + bx * d + nx * sway))
            let ty = Int(round(tailNode.y + by * d + ny * sway))
            let ch: Character = (step <= 2) ? "A" : ((step + Int(phase * 1.5)) % 2 == 0 ? "R" : "A")
            set(&g, ty, tx, ch)
            if step >= 2 && step <= 5 {
                set(&g, Int(round(Double(ty) + ny)), Int(round(Double(tx) + nx)), step == 3 ? "A" : "R")
                if step <= 4 {
                    set(&g, Int(round(Double(ty) - ny)), Int(round(Double(tx) - nx)), "R")
                }
            }
        }
    }

    /// Articulated 2-joint Dragon Limb: Muscular shoulder/thigh -> bent elbow/knee with crimson flame tuft (肘毛)
    /// -> forearm/shin -> rounded Tiger Palm (掌似虎) -> fanned golden-ivory Eagle Talons (爪似鹰).
    private static func drawDragonLimb(
        _ g: inout [[Character]],
        hipNode: SpineNode,
        isFront: Bool,
        isFarSide: Bool,
        stridePhase: Double,
        groundedY: Double?,
        scale s: Double
    ) {
        let fx = cos(hipNode.angle), fy = sin(hipNode.angle)
        let downX = -sin(hipNode.angle), downY = cos(hipNode.angle)

        let bodyCh: Character = isFarSide ? "S" : "B"
        let hiCh: Character = isFarSide ? "B" : "L"
        let talonCh: Character = "A"

        let hipX: Double
        let hipY: Double
        let kneeX: Double
        let kneeY: Double
        let pawX: Double
        let pawY: Double

        if let gY = groundedY {
            // Compact grounded quadruped walking gait proportional to dragon torso
            let farOffX = isFarSide ? 1.8 : 0.0
            hipX = hipNode.x + farOffX
            hipY = hipNode.y + hipNode.r * 0.35

            let stepReach = stridePhase * 2.5 * s
            let footLift = max(0.0, stridePhase) * 1.5 * s
            pawX = hipX + (isFront ? 1.3 : -0.7) * s + stepReach
            pawY = min(gY, gY - footLift)

            // Agile compact joint articulation (front elbow tucked, hind hock angled back)
            let midX = (hipX + pawX) * 0.5 + (isFront ? -0.9 : -1.5) * s
            let midY = (hipY + pawY) * 0.5 + (isFront ? 0.3 : 0.1) * s
            kneeX = midX
            kneeY = midY
        } else {
            // Compact tucked imperial dragon flight limbs proportional to sinuous body
            let farShift = isFarSide ? 2.0 : 0.0
            hipX = hipNode.x + fx * farShift + downX * (hipNode.r * 0.45)
            hipY = hipNode.y + fy * farShift + downY * (hipNode.r * 0.45)

            if isFront {
                // Front limb: compact tucked elbow, forearm curled gracefully forward
                let sway = stridePhase * 0.85
                kneeX = hipX + (-fx * 0.9 + downX * 2.1) * s
                kneeY = hipY + (-fy * 0.9 + downY * 2.1) * s
                pawX = kneeX + (fx * (2.3 + sway) + downX * 1.1) * s
                pawY = kneeY + (fy * (2.3 + sway) + downY * 1.1) * s
            } else {
                // Hind limb: compact muscular thigh, talon treading clouds close to body
                let sway = stridePhase * 0.95
                kneeX = hipX + (-fx * 1.5 + downX * 2.0) * s
                kneeY = hipY + (-fy * 1.5 + downY * 2.0) * s
                pawX = kneeX + (fx * (0.9 + sway) + downX * 1.7) * s
                pawY = kneeY + (fy * (0.9 + sway) + downY * 1.7) * s
            }
        }

        // Helper to draw thick crisp pixel limb segment
        func drawSegment(x0: Double, y0: Double, x1: Double, y1: Double, radius: Double) {
            let steps = max(4, Int(ceil(hypot(x1 - x0, y1 - y0) * 1.6)))
            for i in 0...steps {
                let u = Double(i) / Double(steps)
                let cx = Int(round(x0 + (x1 - x0) * u))
                let cy = Int(round(y0 + (y1 - y0) * u))
                let rOut = Int(ceil(radius + 0.8))
                for dy in -rOut...rOut {
                    for dx in -rOut...rOut {
                        let d = hypot(Double(dx), Double(dy))
                        if d <= radius {
                            set(&g, cy + dy, cx + dx, (dx <= 0 && dy <= 0) ? hiCh : bodyCh)
                        } else if d <= radius + 0.85 {
                            if g.indices.contains(cy + dy) && g[cy + dy].indices.contains(cx + dx) && g[cy + dy][cx + dx] != bodyCh && g[cy + dy][cx + dx] != hiCh {
                                set(&g, cy + dy, cx + dx, "O")
                            }
                        }
                    }
                }
            }
        }

        // Upper limb (thigh/shoulder) & sleek lower limb (forearm/shin)
        let upperR = (groundedY != nil ? 1.05 : 1.08) * s
        let lowerR = (groundedY != nil ? 0.75 : 0.80) * s
        drawSegment(x0: hipX, y0: hipY, x1: kneeX, y1: kneeY, radius: upperR)
        drawSegment(x0: kneeX, y0: kneeY, x1: pawX, y1: pawY, radius: lowerR)

        // Crisp Chinese Dragon crimson-gold elbow flame tuft (肘毛)
        if !isFarSide {
            let kx = Int(round(kneeX)), ky = Int(round(kneeY))
            set(&g, ky, kx - 2, "R")
            set(&g, ky - 1, kx - 2, "A")
        }

        // Rounded Tiger Palm pad (掌似虎)
        let px = Int(round(pawX)), py = Int(round(pawY))
        plot(&g, [(py - 1, px), (py, px - 1), (py, px), (py, px + 1), (py + 1, px)], "O")
        set(&g, py, px, "A")
        set(&g, py, px + 1, "A")

        // Fanned curved golden-ivory Imperial Eagle Talons (五爪金龙 · 爪似鹰 — 5 crisp toes!)
        if groundedY != nil {
            // Flat gripping ground stance (5 talons: 1 rear + 4 forward)
            set(&g, py + 1, px - 2, "A")
            set(&g, py + 1, px - 1, talonCh)
            set(&g, py + 1, px + 1, talonCh)
            set(&g, py + 1, px + 2, talonCh)
            set(&g, py, px + 2, "A")
            set(&g, py, px + 3, talonCh)
            set(&g, py - 1, px + 2, talonCh)
        } else {
            // Expressive fanned clutching talons in mid-air (5 imperial talons)
            set(&g, py - 2, px + 1, talonCh)
            set(&g, py - 1, px + 2, "A")
            set(&g, py - 1, px + 3, talonCh)
            set(&g, py, px + 2, "A")
            set(&g, py, px + 3, talonCh)
            set(&g, py + 1, px + 2, "A")
            set(&g, py + 1, px + 3, talonCh)
            set(&g, py + 2, px + 1, talonCh)
            set(&g, py + 2, px - 1, talonCh)
        }
    }

    /// Sculpted "九似" Dragon Head:
    /// 角似鹿 (forked deer antlers), 头似驼 (two-tier camel snout & brow), 耳似牛 (tufted ox ears),
    /// 眼似兔/虾 (expressive luminous eyes beneath brow ridge), 赤鬣 (crimson mane), 口角须 + 颔须 (whiskers & chin beard).
    private static func drawNineResemblancesHead(
        _ g: inout [[Character]],
        hx: Double,
        hy: Double,
        angle: Double,
        phase: Double,
        scale: Double,
        happy: Bool,
        roaring: Bool,
        lookBack: Bool
    ) {
        let rawFx = cos(angle), rawFy = sin(angle)
        let ux = sin(angle), uy = -cos(angle) // local "up" in canvas Y-down space
        let fx = lookBack ? -rawFx : rawFx
        let fy = lookBack ? -rawFy : rawFy

        func plotLocal(_ df: Double, _ du: Double, _ ch: Character) {
            let x = Int(round(hx + (df * fx + du * ux) * scale))
            let y = Int(round(hy + (df * fy + du * uy) * scale))
            set(&g, y, x, ch)
        }

        // 1. 角似鹿: Tall, gracefully branched golden-ivory deer antlers sweeping upward & backward
        let antlerMain: [(Double, Double, Character)] = [
            // Rear antler
            (-1.2, 3.0, "O"), (-1.4, 3.4, "A"), (-2.3, 4.5, "A"), (-3.4, 5.7, "A"), (-4.6, 6.8, "W"), (-5.5, 7.6, "W"),
            // Rear antler fork tine
            (-2.5, 5.5, "A"), (-1.9, 6.7, "W"),
            // Front antler
            (0.8, 3.1, "O"), (0.6, 3.6, "A"), (0.1, 4.9, "A"), (-0.7, 6.2, "A"), (-1.6, 7.4, "W"),
            // Front antler fork tine
            (1.1, 5.2, "A"), (1.8, 6.2, "W")
        ]
        for (df, du, ch) in antlerMain { plotLocal(df, du, ch) }

        // 2. 耳似牛: Distinct tufted ox-like ears tucked right behind the antlers
        let oxEar: [(Double, Double, Character)] = [
            (-2.2, 2.6, "O"), (-3.0, 3.1, "O"), (-3.6, 3.6, "O"),
            (-2.5, 2.7, "S"), (-3.1, 3.1, "L"), (-2.7, 2.2, "A")
        ]
        for (df, du, ch) in oxEar { plotLocal(df, du, ch) }

        // 3. 赤鬣: Lush flowing imperial crimson mane framing the crown & cheek
        let maneWave = sin(phase * 1.05) * 0.75
        let manePts: [(Double, Double, Character)] = [
            (-2.6, 2.0, "R"), (-4.0, 2.4 + maneWave * 0.5, "R"), (-5.4, 2.1 + maneWave, "A"),
            (-2.9, 0.8, "R"), (-4.4, 1.0 + maneWave * 0.6, "R"), (-6.0, 0.8 + maneWave, "R"),
            (-3.0, -0.5, "R"), (-4.5, -0.5 + maneWave * 0.6, "A"), (-5.8, -0.7 + maneWave, "R"),
            (-2.6, -1.8, "R"), (-3.8, -2.1 + maneWave * 0.5, "R"), (-4.8, -2.5 + maneWave, "A")
        ]
        for (df, du, ch) in manePts { plotLocal(df, du, ch) }

        // 4. 头似驼: Two-tier sculpted cranium + arched brow dome + noble upturned camel-like snout & jaw
        for df in stride(from: -2.6, through: 6.8, by: 0.5) {
            for du in stride(from: -3.0, through: 3.2, by: 0.5) {
                // Step down cleanly from high forehead dome (df <= 2.3) to sculpted snout bridge (df > 2.3)
                if df > 2.3 && du > 1.65 { continue }
                // Slight upturned flare at the muzzle tip (df >= 5.2)
                if df > 2.3 && df < 5.2 && du > 1.25 { continue }
                if df < -1.2 && du > 2.4 { continue }
                if df < 0.0 && du < -1.9 { continue }
                if df > 6.1 && du < -1.6 { continue }

                let isTopBridge = (df > 2.3 && df < 5.2 && du > 0.75) || (df >= 5.2 && du > 1.15) || (df <= 2.3 && du > 2.55)
                let isBorder = (df <= -2.1 || df >= 6.3 || du <= -2.4 || isTopBridge || (df < 0.4 && du <= -1.4))
                if isBorder {
                    plotLocal(df, du, "O")
                } else if du <= -1.2 {
                    // Lower jaw & subtle crimson mouth cleft
                    plotLocal(df, du, (roaring && df >= 2.8 && df <= 5.6) ? "R" : "W")
                } else if df <= -0.5 {
                    plotLocal(df, du, "S")
                } else if du >= 1.5 && df <= 2.2 {
                    // Luminous jade brow dome highlight
                    plotLocal(df, du, "L")
                } else {
                    plotLocal(df, du, (du >= 0.4 && df >= 2.6 && df <= 5.0) ? "L" : "B")
                }
            }
        }

        // Flared dragon nostril / coral snout tip + fang detail when roaring
        plotLocal(5.8, 0.8, "P")
        plotLocal(6.1, 0.2, "P")
        if roaring {
            plotLocal(4.4, -2.5, "W")
            plotLocal(5.4, -2.1, "W")
            plotLocal(4.8, -1.5, "R")
        }

        // 5. 眼似兔/虾: Expressive luminous protruding dragon eye framed by dark sculpted brow ridge
        if happy {
            plotLocal(0.4, 1.1, "O")
            plotLocal(1.1, 1.6, "O")
            plotLocal(1.8, 1.1, "O")
        } else {
            // Bold arched dark eyebrow
            plotLocal(0.2, 2.3, "O")
            plotLocal(1.0, 2.5, "O")
            plotLocal(1.8, 2.2, "O")
            // Luminous golden sclera + crisp dark pupil + white glint
            plotLocal(0.5, 1.0, "E")
            plotLocal(1.3, 1.0, "O")
            plotLocal(0.5, 1.6, "E")
            plotLocal(1.3, 1.6, "W")
        }

        // 6. 颔须 (Flowing golden chin beard beneath the lower jaw)
        let beardWave = sin(phase * 1.05) * 0.55
        plotLocal(2.0, -2.8, "A")
        plotLocal(1.4, -3.6 + beardWave * 0.4, "A")
        plotLocal(0.7, -4.4 + beardWave, "W")
        plotLocal(3.2, -2.8, "R")
        plotLocal(2.7, -3.5 + beardWave * 0.4, "A")

        // 7. 口角须 (Long, graceful twin golden whiskers streaming outward & sweeping back like silk ribbons)
        for step in 1...7 {
            let sStep = Double(step)
            let w1 = sin(phase * 1.05 - sStep * 0.45) * 0.95
            let w2 = cos(phase * 0.95 - sStep * 0.45) * 0.80
            // Lower primary whisker flowing outward & gracefully downward
            plotLocal(5.0 + sStep * 0.65, -1.0 - sStep * 0.48 + w1, step >= 5 ? "W" : "A")
            // Upper fine whisker sweeping gently outward & back along the cheek
            if step <= 5 {
                plotLocal(5.4 + sStep * 0.45, -0.1 - sStep * 0.22 + w2 * 0.6, "A")
            }
        }
    }

    private static func drawDragonPearl(_ g: inout [[Character]], px: Int, py: Int, phase: Double, radiant: Bool) {
        let pulse = sin(phase * 1.8) > 0
        if radiant {
            plot(&g, [(py - 2, px), (py + 2, px), (py, px - 2), (py, px + 2)], pulse ? "R" : "A")
            if pulse {
                plot(&g, [(py - 2, px - 2), (py - 2, px + 2), (py + 2, px - 2), (py + 2, px + 2)], "A")
            }
        }
        plot(&g, [(py - 1, px), (py + 1, px), (py, px - 1), (py, px + 1)], "A")
        set(&g, py, px, "W")
    }

    private enum CloudLayer {
        case mist   // soft background wash (M/N)
        case mid    // medium veiling cloud (C/M/N)
        case bright // crisp foreground cloud highlight (C/M)
    }

    private static func drawCloud(_ g: inout [[Character]], cx: Int, cy: Int, scale: Double, layer: CloudLayer) {
        let topCh: Character
        let midCh: Character
        let baseCh: Character
        switch layer {
        case .mist:   topCh = "M"; midCh = "N"; baseCh = "N"
        case .mid:    topCh = "C"; midCh = "M"; baseCh = "N"
        case .bright: topCh = "C"; midCh = "C"; baseCh = "M"
        }

        let offsets: [(dr: Int, dc: Int, ch: Character)] = [
            (-2, -1, topCh), (-2, 0, topCh), (-2, 1, topCh),
            (-1, -3, topCh), (-1, -2, topCh), (-1, -1, topCh), (-1, 0, topCh), (-1, 1, topCh), (-1, 2, topCh), (-1, 3, midCh),
            (0, -5, midCh), (0, -4, topCh), (0, -3, topCh), (0, -2, topCh), (0, -1, topCh), (0, 0, topCh), (0, 1, topCh), (0, 2, midCh), (0, 3, midCh), (0, 4, midCh),
            (1, -4, baseCh), (1, -3, midCh), (1, -2, midCh), (1, -1, midCh), (1, 0, midCh), (1, 1, midCh), (1, 2, baseCh), (1, 3, baseCh),
            (2, -2, baseCh), (2, -1, baseCh), (2, 0, baseCh), (2, 1, baseCh)
        ]
        for (dr, dc, ch) in offsets {
            let r = cy + Int(round(Double(dr) * scale))
            let c = cx + Int(round(Double(dc) * scale))
            set(&g, r, c, ch)
        }
    }

    private static func drawCloudBank(_ g: inout [[Character]], cx: Int, cy: Int, width: Int, height: Int, layer: CloudLayer) {
        let rx = max(3.0, Double(width) * 0.5)
        let ry = max(2.0, Double(height) * 0.5)
        for dy in -Int(ceil(ry))...Int(ceil(ry)) {
            for dx in -Int(ceil(rx))...Int(ceil(rx)) {
                let norm = (Double(dx) * Double(dx)) / (rx * rx) + (Double(dy) * Double(dy)) / (ry * ry)
                let bump = 0.16 * sin(Double(dx) * 0.65)
                guard norm <= 1.0 + bump else { continue }
                let ch: Character
                switch layer {
                case .mist:
                    ch = (dy < 0) ? "M" : "N"
                case .mid:
                    ch = (dy <= -Int(ry * 0.35)) ? "C" : ((dy <= Int(ry * 0.3)) ? "M" : "N")
                case .bright:
                    ch = (dy <= 0) ? "C" : "M"
                }
                set(&g, cy + dy, cx + dx, ch)
            }
        }
    }

    private static func drawOceanWaves(_ g: inout [[Character]], baseTopY: Double, phase: Double, backLayer: Bool) {
        for x in 1..<(cols - 1) {
            let w1 = baseTopY + sin(Double(x) * 0.28 - phase) * (backLayer ? 1.8 : 2.3)
            let w2 = baseTopY + 5.5 + sin(Double(x) * 0.22 + phase * 0.8 + 1.4) * 1.6
            let top1 = Int(round(w1))
            let top2 = Int(round(w2))
            for y in top1..<rows {
                if y == top1 {
                    set(&g, y, x, (x + Int(phase * 2)) % 3 == 0 ? "C" : "K")
                } else if y < top2 {
                    set(&g, y, x, backLayer ? "N" : "T")
                } else if y == top2 {
                    set(&g, y, x, (x + Int(phase * 2)) % 3 == 0 ? "C" : "K")
                } else {
                    set(&g, y, x, (x + y) % 3 == 0 ? "S" : "T")
                }
            }
        }
    }

    private static func applyDragonStateVFX(
        _ g: inout [[Character]],
        headX: Double,
        headY: Double,
        headAngle: Double,
        pearlX: Int,
        pearlY: Int,
        phase: Double,
        flags: StateFlags
    ) {
        let fx = cos(headAngle), fy = sin(headAngle)
        let nx = -fy, ny = fx

        if flags.typing {
            for i in 0..<5 {
                let p = (phase * 1.8 + Double(i) * 1.25).truncatingRemainder(dividingBy: 5.5)
                let dist = 7.0 + p * 1.6
                let wave = sin(p * 1.4 + Double(i)) * 1.8
                let mx = Int(round(headX + fx * dist + nx * wave))
                let my = Int(round(headY + fy * dist + ny * wave))
                set(&g, my, mx, i % 2 == 0 ? "C" : "K")
            }
            if flags.overheated {
                let sft = Int(phase * 2) % 3
                let hx = Int(round(headX)), hy = Int(round(headY))
                plot(&g, [(hy - 8, hx - 2 + sft), (hy - 7, hx - 1 + sft), (hy - 6, hx - 2 + sft)], "K")
                plot(&g, [(hy - 7, hx + 3 - sft), (hy - 6, hx + 4 - sft)], "A")
            }
        } else if flags.scanning {
            let sweep = Double(Int(phase * 3.0) % 9)
            for k in -5...5 {
                if (k + Int(sweep)) % 2 == 0 {
                    let sx = Int(round(headX + fx * (8.5 + sweep) + nx * Double(k)))
                    let sy = Int(round(headY + fy * (8.5 + sweep) + ny * Double(k)))
                    if sy >= 0 && sy < rows && sx >= 0 && sx < cols && g[sy][sx] == "." {
                        set(&g, sy, sx, abs(k) % 3 == 0 ? "A" : "K")
                    }
                }
            }
        } else if flags.cleaning {
            for step in 0..<12 {
                let dist = 7.0 + Double(step)
                let spread = 1 + step / 3
                let wave = sin(phase * 2.2 - Double(step) * 0.5) * 1.3
                for d in -spread...spread {
                    let bx = Int(round(headX + fx * dist + nx * (Double(d) + wave)))
                    let by = Int(round(headY + fy * dist + ny * (Double(d) + wave)))
                    let hash = abs(step + d + Int(phase * 3))
                    let ch: Character = (hash % 4 == 0) ? "W" : ((hash % 3 == 0) ? "A" : ((hash % 2 == 0) ? "R" : "K"))
                    set(&g, by, bx, ch)
                }
            }
        } else if flags.happy {
            let twinkle = Int(phase * 2) % 2 == 0
            let hx = Int(round(headX)), hy = Int(round(headY))
            let stars: [(Int, Int)] = twinkle
                ? [(pearlY - 3, pearlX), (pearlY + 3, pearlX + 1), (hy - 8, hx + 3)]
                : [(pearlY - 2, pearlX + 2), (pearlY + 2, pearlX - 2), (hy - 7, hx + 5)]
            for (r, c) in stars { set(&g, r, c, "A") }
        }
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }

    private static func wrapCoord(_ x: Double, span: Int) -> Int {
        let s = Double(span)
        var m = x.truncatingRemainder(dividingBy: s)
        if m < 0 { m += s }
        return Int(round(m))
    }

    private static func set(_ g: inout [[Character]], _ r: Int, _ c: Int, _ ch: Character) {
        guard r >= 0 && r < rows && c >= 0 && c < cols else { return }
        g[r][c] = ch
    }

    private static func plot(_ g: inout [[Character]], _ coords: [(Int, Int)], _ ch: Character) {
        for (r, c) in coords { set(&g, r, c, ch) }
    }
}

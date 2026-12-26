import AppKit
import Foundation

// MARK: - Inline Developer Calculator & Unit / Timestamp / Base Converter

enum InlineCalculator {
    struct CalcResult: Equatable {
        let expression: String
        let answer: String
        let detail: String
        let copyValue: String
        let symbol: String
    }

    static func evaluate(_ rawInput: String) -> CalcResult? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else { return nil }
        let lower = trimmed.lowercased()

        // 1. Generators: uuid / guid / pwd / pass
        if lower == "uuid" || lower == "guid" {
            let uuid = UUID().uuidString.lowercased()
            return CalcResult(
                expression: trimmed,
                answer: uuid,
                detail: L("UUID v4 · 回车复制", "UUID v4 · Enter to copy"),
                copyValue: uuid,
                symbol: "key.horizontal"
            )
        }
        if lower == "pwd" || lower == "pass" || lower == "password" {
            let pwd = generatePassword(length: 16)
            return CalcResult(
                expression: trimmed,
                answer: pwd,
                detail: L("16 位随机安全密码 · 回车复制", "16-char random password · Enter to copy"),
                copyValue: pwd,
                symbol: "lock.shield"
            )
        }

        // 2. Unix Timestamp <-> Date
        if let tsResult = evaluateTimestamp(trimmed, lower: lower) {
            return tsResult
        }

        // 3. Base conversion (0xFF, 0b1010, 255 to hex/bin/oct)
        if let baseResult = evaluateBaseConversion(trimmed, lower: lower) {
            return baseResult
        }

        // 4. Unit conversion (256GB in MB, 32C in F, 100km to mi, 2h in s)
        if let unitResult = evaluateUnitConversion(trimmed) {
            return unitResult
        }

        // 5. Arithmetic expression (must contain operator or math function)
        if let mathResult = evaluateArithmetic(trimmed) {
            return mathResult
        }

        return nil
    }

    // MARK: - Password Generator

    private static func generatePassword(length: Int) -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%^&*-_")
        var result = ""
        result.reserveCapacity(length)
        for _ in 0..<length {
            if let ch = chars.randomElement() {
                result.append(ch)
            }
        }
        return result
    }

    // MARK: - Timestamp Conversion

    private static let localDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        return f
    }()

    private static let isoDateFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func evaluateTimestamp(_ trimmed: String, lower: String) -> CalcResult? {
        if lower == "now" || lower == "ts" || lower == "timestamp" || lower == "unix" {
            let now = Date()
            let sec = Int64(now.timeIntervalSince1970)
            let localStr = localDateFormatter.string(from: now)
            return CalcResult(
                expression: trimmed,
                answer: "\(sec)",
                detail: "\(localStr) · \(L("当前 Unix 时间戳（秒）", "Current Unix timestamp (s)"))",
                copyValue: "\(sec)",
                symbol: "clock"
            )
        }

        // 10-digit (seconds) or 13-digit (milliseconds) Unix timestamp
        if trimmed.allSatisfy(\.isNumber), (trimmed.count == 10 || trimmed.count == 13), let rawVal = Int64(trimmed) {
            let seconds: TimeInterval = trimmed.count == 13 ? Double(rawVal) / 1000.0 : Double(rawVal)
            guard seconds >= 0 && seconds <= 4_102_444_800 else { return nil } // up to year 2100
            let date = Date(timeIntervalSince1970: seconds)
            let localStr = localDateFormatter.string(from: date)
            let isoStr = isoDateFormatter.string(from: date)
            let unitTag = trimmed.count == 13 ? L("毫秒时间戳", "ms epoch") : L("秒时间戳", "s epoch")
            return CalcResult(
                expression: trimmed,
                answer: localStr,
                detail: "\(unitTag) · UTC \(isoStr)",
                copyValue: localStr,
                symbol: "calendar.badge.clock"
            )
        }

        // Date string YYYY-MM-DD or YYYY-MM-DD HH:mm:ss -> Unix timestamp
        let dateFormats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"]
        if trimmed.count >= 10, trimmed.count <= 19, trimmed.contains("-") {
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.timeZone = .current
            for fmt in dateFormats {
                parser.dateFormat = fmt
                if let date = parser.date(from: trimmed) {
                    let sec = Int64(date.timeIntervalSince1970)
                    return CalcResult(
                        expression: trimmed,
                        answer: "\(sec)",
                        detail: L("Unix 时间戳（秒）· 毫秒 \(sec * 1000)", "Unix timestamp (s) · ms \(sec * 1000)"),
                        copyValue: "\(sec)",
                        symbol: "clock"
                    )
                }
            }
        }

        return nil
    }

    // MARK: - Base Conversion

    private static func evaluateBaseConversion(_ trimmed: String, lower: String) -> CalcResult? {
        // 0x... / 0b... / 0o...
        if lower.hasPrefix("0x"), lower.count > 2, let val = UInt64(lower.dropFirst(2), radix: 16) {
            let binStr = val <= 0xFFFF ? " · 0b" + String(val, radix: 2) : ""
            return CalcResult(
                expression: trimmed,
                answer: "\(val)",
                detail: L("十六进制 → 十进制\(binStr)", "Hex → Decimal\(binStr)"),
                copyValue: "\(val)",
                symbol: "number"
            )
        }
        if lower.hasPrefix("0b"), lower.count > 2, let val = UInt64(lower.dropFirst(2), radix: 2) {
            let hexStr = "0x" + String(val, radix: 16, uppercase: true)
            return CalcResult(
                expression: trimmed,
                answer: "\(val)",
                detail: L("二进制 → 十进制 · \(hexStr)", "Binary → Decimal · \(hexStr)"),
                copyValue: "\(val)",
                symbol: "number"
            )
        }
        if lower.hasPrefix("0o"), lower.count > 2, let val = UInt64(lower.dropFirst(2), radix: 8) {
            let hexStr = "0x" + String(val, radix: 16, uppercase: true)
            return CalcResult(
                expression: trimmed,
                answer: "\(val)",
                detail: L("八进制 → 十进制 · \(hexStr)", "Octal → Decimal · \(hexStr)"),
                copyValue: "\(val)",
                symbol: "number"
            )
        }

        // "<num> to/in hex|bin|oct|dec"
        let pattern = #"^\s*(0x[0-9a-f]+|0b[01]+|0o[0-7]+|\d+)\s+(?:to|in)\s+(hex|bin|oct|dec)\s*$"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let numRange = Range(match.range(at: 1), in: trimmed),
           let targetRange = Range(match.range(at: 2), in: trimmed) {
            let numStr = String(trimmed[numRange]).lowercased()
            let target = String(trimmed[targetRange]).lowercased()
            let value: UInt64?
            if numStr.hasPrefix("0x") { value = UInt64(numStr.dropFirst(2), radix: 16) }
            else if numStr.hasPrefix("0b") { value = UInt64(numStr.dropFirst(2), radix: 2) }
            else if numStr.hasPrefix("0o") { value = UInt64(numStr.dropFirst(2), radix: 8) }
            else { value = UInt64(numStr, radix: 10) }

            guard let value else { return nil }
            let answer: String
            let label: String
            switch target {
            case "hex":
                answer = "0x" + String(value, radix: 16, uppercase: true)
                label = L("进制转换 → 十六进制", "Base conversion → Hex")
            case "bin":
                answer = "0b" + String(value, radix: 2)
                label = L("进制转换 → 二进制", "Base conversion → Binary")
            case "oct":
                answer = "0o" + String(value, radix: 8)
                label = L("进制转换 → 八进制", "Base conversion → Octal")
            default:
                answer = "\(value)"
                label = L("进制转换 → 十进制", "Base conversion → Decimal")
            }
            return CalcResult(
                expression: trimmed,
                answer: answer,
                detail: "\(label) · Dec \(value)",
                copyValue: answer,
                symbol: "number"
            )
        }
        return nil
    }

    // MARK: - Unit Conversion

    private enum UnitCategory {
        case data
        case length
        case mass
        case time
        case temperature
    }

    private struct UnitDef {
        let category: UnitCategory
        let factorToBase: Double // unused for temperature
        let display: String
    }

    private static let unitTable: [String: UnitDef] = [
        // Data (base = bytes, binary 1024-based for developer familiarity)
        "bit": UnitDef(category: .data, factorToBase: 0.125, display: "bit"),
        "bits": UnitDef(category: .data, factorToBase: 0.125, display: "bit"),
        "b": UnitDef(category: .data, factorToBase: 1, display: "B"),
        "byte": UnitDef(category: .data, factorToBase: 1, display: "B"),
        "bytes": UnitDef(category: .data, factorToBase: 1, display: "B"),
        "kb": UnitDef(category: .data, factorToBase: 1024, display: "KB"),
        "kib": UnitDef(category: .data, factorToBase: 1024, display: "KiB"),
        "mb": UnitDef(category: .data, factorToBase: pow(1024, 2), display: "MB"),
        "mib": UnitDef(category: .data, factorToBase: pow(1024, 2), display: "MiB"),
        "gb": UnitDef(category: .data, factorToBase: pow(1024, 3), display: "GB"),
        "gib": UnitDef(category: .data, factorToBase: pow(1024, 3), display: "GiB"),
        "tb": UnitDef(category: .data, factorToBase: pow(1024, 4), display: "TB"),
        "tib": UnitDef(category: .data, factorToBase: pow(1024, 4), display: "TiB"),
        "pb": UnitDef(category: .data, factorToBase: pow(1024, 5), display: "PB"),
        // Length (base = meters)
        "mm": UnitDef(category: .length, factorToBase: 0.001, display: "mm"),
        "cm": UnitDef(category: .length, factorToBase: 0.01, display: "cm"),
        "m": UnitDef(category: .length, factorToBase: 1, display: "m"),
        "km": UnitDef(category: .length, factorToBase: 1000, display: "km"),
        "in": UnitDef(category: .length, factorToBase: 0.0254, display: "in"),
        "inch": UnitDef(category: .length, factorToBase: 0.0254, display: "in"),
        "ft": UnitDef(category: .length, factorToBase: 0.3048, display: "ft"),
        "yd": UnitDef(category: .length, factorToBase: 0.9144, display: "yd"),
        "mi": UnitDef(category: .length, factorToBase: 1609.344, display: "mi"),
        // Mass (base = grams)
        "mg": UnitDef(category: .mass, factorToBase: 0.001, display: "mg"),
        "g": UnitDef(category: .mass, factorToBase: 1, display: "g"),
        "kg": UnitDef(category: .mass, factorToBase: 1000, display: "kg"),
        "oz": UnitDef(category: .mass, factorToBase: 28.349523125, display: "oz"),
        "lb": UnitDef(category: .mass, factorToBase: 453.59237, display: "lb"),
        "lbs": UnitDef(category: .mass, factorToBase: 453.59237, display: "lb"),
        // Time (base = seconds)
        "ms": UnitDef(category: .time, factorToBase: 0.001, display: "ms"),
        "s": UnitDef(category: .time, factorToBase: 1, display: "s"),
        "sec": UnitDef(category: .time, factorToBase: 1, display: "s"),
        "min": UnitDef(category: .time, factorToBase: 60, display: "min"),
        "h": UnitDef(category: .time, factorToBase: 3600, display: "h"),
        "hr": UnitDef(category: .time, factorToBase: 3600, display: "h"),
        "d": UnitDef(category: .time, factorToBase: 86400, display: "d"),
        "day": UnitDef(category: .time, factorToBase: 86400, display: "d"),
        // Temperature
        "c": UnitDef(category: .temperature, factorToBase: 1, display: "°C"),
        "f": UnitDef(category: .temperature, factorToBase: 1, display: "°F"),
        "k": UnitDef(category: .temperature, factorToBase: 1, display: "K")
    ]

    private static func evaluateUnitConversion(_ trimmed: String) -> CalcResult? {
        let pattern = #"^\s*(-?\d+(?:\.\d+)?)\s*([a-zA-Z]+)\s+(?:in|to|->|=)\s+([a-zA-Z]+)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let valRange = Range(match.range(at: 1), in: trimmed),
              let fromRange = Range(match.range(at: 2), in: trimmed),
              let toRange = Range(match.range(at: 3), in: trimmed),
              let value = Double(trimmed[valRange]) else {
            return nil
        }

        let fromKey = String(trimmed[fromRange]).lowercased()
        let toKey = String(trimmed[toRange]).lowercased()
        guard let fromDef = unitTable[fromKey],
              let toDef = unitTable[toKey],
              fromDef.category == toDef.category else {
            return nil
        }

        let converted: Double
        if fromDef.category == .temperature {
            let celsius: Double
            switch fromKey {
            case "c": celsius = value
            case "f": celsius = (value - 32.0) * 5.0 / 9.0
            case "k": celsius = value - 273.15
            default: return nil
            }
            switch toKey {
            case "c": converted = celsius
            case "f": converted = celsius * 9.0 / 5.0 + 32.0
            case "k": converted = celsius + 273.15
            default: return nil
            }
        } else {
            converted = (value * fromDef.factorToBase) / toDef.factorToBase
        }

        guard converted.isFinite else { return nil }
        let formatted = formatNumber(converted)
        let answer = "\(formatted) \(toDef.display)"
        return CalcResult(
            expression: trimmed,
            answer: answer,
            detail: "\(formatNumber(value)) \(fromDef.display) = \(answer) · \(L("回车复制", "Enter to copy"))",
            copyValue: formatted,
            symbol: "arrow.left.arrow.right"
        )
    }

    // MARK: - Safe Recursive-Descent Arithmetic Evaluator

    private static func evaluateArithmetic(_ trimmed: String) -> CalcResult? {
        let normalized = trimmed
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: ",", with: "")

        // Require at least one operator or math function so plain words/numbers don't trigger calculator
        let hasOperator = normalized.contains(where: { "+-*/^%".contains($0) })
        let lower = normalized.lowercased()
        let hasFunc = ["sqrt(", "abs(", "sin(", "cos(", "tan(", "log(", "ln(", "round(", "floor(", "ceil("].contains { lower.contains($0) }
        guard hasOperator || hasFunc else { return nil }

        // Reject leading-minus single negative number like "-5" with no other operator
        if !hasFunc, normalized.hasPrefix("-"), Double(normalized) != nil { return nil }

        var parser = MathParser(normalized)
        guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else { return nil }
        let formatted = formatNumber(value)
        return CalcResult(
            expression: trimmed,
            answer: formatted,
            detail: "\(trimmed) = \(formatted) · \(L("回车复制结果", "Enter to copy result"))",
            copyValue: formatted,
            symbol: "equal.circle"
        )
    }

    private static func formatNumber(_ value: Double) -> String {
        if abs(value - value.rounded()) < 1e-9 && abs(value) < 1e15 {
            return String(Int64(value.rounded()))
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 6
        formatter.minimumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private struct MathParser {
        private let chars: [Character]
        private var index = 0

        init(_ input: String) {
            self.chars = Array(input)
        }

        var isAtEnd: Bool {
            var i = index
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            return i >= chars.count
        }

        private mutating func skipWhitespace() {
            while index < chars.count && chars[index].isWhitespace { index += 1 }
        }

        private mutating func peek() -> Character? {
            skipWhitespace()
            return index < chars.count ? chars[index] : nil
        }

        mutating func parseExpression() -> Double? {
            guard var lhs = parseTerm() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                guard let rhs = parseTerm() else { return nil }
                lhs = (op == "+") ? (lhs + rhs) : (lhs - rhs)
            }
            return lhs
        }

        private mutating func parseTerm() -> Double? {
            guard var lhs = parseUnary() else { return nil }
            while let op = peek(), op == "*" || op == "/" || op == "%" {
                index += 1
                guard let rhs = parseUnary() else { return nil }
                switch op {
                case "*": lhs *= rhs
                case "/":
                    guard rhs != 0 else { return nil }
                    lhs /= rhs
                case "%":
                    guard rhs != 0 else { return nil }
                    lhs = lhs.truncatingRemainder(dividingBy: rhs)
                default: break
                }
            }
            return lhs
        }

        private mutating func parsePower() -> Double? {
            // Exponentiation binds more tightly than a leading sign. The
            // exponent itself can be signed and powers associate to the right.
            guard let base = parsePrimary() else { return nil }
            if peek() == "^" {
                index += 1
                guard let exp = parseUnary() else { return nil }
                return pow(base, exp)
            }
            return base
        }

        private mutating func parseUnary() -> Double? {
            if peek() == "+" {
                index += 1
                return parseUnary()
            }
            if peek() == "-" {
                index += 1
                guard let v = parseUnary() else { return nil }
                return -v
            }
            return parsePower()
        }

        private mutating func parsePrimary() -> Double? {
            guard let ch = peek() else { return nil }
            if ch == "(" {
                index += 1
                guard let val = parseExpression(), peek() == ")" else { return nil }
                index += 1
                return val
            }
            if ch.isNumber || ch == "." {
                let start = index
                var hasDot = false
                while index < chars.count {
                    let c = chars[index]
                    if c.isNumber {
                        index += 1
                    } else if c == "." && !hasDot {
                        hasDot = true
                        index += 1
                    } else {
                        break
                    }
                }
                return Double(String(chars[start..<index]))
            }
            if ch.isLetter {
                let start = index
                while index < chars.count && chars[index].isLetter { index += 1 }
                let ident = String(chars[start..<index]).lowercased()
                if ident == "pi" { return .pi }
                if ident == "e" { return M_E }
                guard peek() == "(" else { return nil }
                index += 1
                guard let arg = parseExpression(), peek() == ")" else { return nil }
                index += 1
                switch ident {
                case "sqrt": return arg >= 0 ? sqrt(arg) : nil
                case "abs": return abs(arg)
                case "sin": return sin(arg)
                case "cos": return cos(arg)
                case "tan": return tan(arg)
                case "log": return arg > 0 ? log10(arg) : nil
                case "ln": return arg > 0 ? log(arg) : nil
                case "round": return arg.rounded()
                case "floor": return floor(arg)
                case "ceil": return ceil(arg)
                default: return nil
                }
            }
            return nil
        }
    }
}

// MARK: - Installed Applications Fast Index

struct InstalledAppEntry: Equatable {
    let url: URL
    let displayName: String
    let rawName: String
    let bundleID: String
    let searchKey: String
}

@MainActor
final class InstalledAppsIndex {
    static let shared = InstalledAppsIndex()

    private(set) var apps: [InstalledAppEntry] = []
    private var lastScanTime: Date?
    private var isScanning = false
    private var pendingCompletions: [@MainActor () -> Void] = []
    private let cacheTTL: TimeInterval = 300 // 5 minutes

    private init() {}

    func ensureLoaded(completion: (@MainActor () -> Void)? = nil) {
        if let last = lastScanTime, Date().timeIntervalSince(last) < cacheTTL, !apps.isEmpty {
            completion?()
            return
        }
        if let completion {
            pendingCompletions.append(completion)
        }
        guard !isScanning else { return }
        isScanning = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scanned = Self.scanInstalledApps()
            DispatchQueue.main.async {
                guard let self else { return }
                self.apps = scanned
                self.lastScanTime = Date()
                self.isScanning = false
                let callbacks = self.pendingCompletions
                self.pendingCompletions.removeAll()
                for cb in callbacks {
                    cb()
                }
            }
        }
    }

    func search(_ query: String, limit: Int? = 30) -> [InstalledAppEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            if let limit { return Array(apps.prefix(limit)) }
            return apps
        }
        var prefixMatches: [InstalledAppEntry] = []
        var containsMatches: [InstalledAppEntry] = []

        for app in apps {
            let disp = app.displayName.lowercased()
            let raw = app.rawName.lowercased()
            if disp.hasPrefix(q) || raw.hasPrefix(q) {
                prefixMatches.append(app)
            } else if app.searchKey.contains(q) {
                containsMatches.append(app)
            }
        }
        let merged = prefixMatches + containsMatches
        if let limit { return Array(merged.prefix(limit)) }
        return merged
    }

    private nonisolated static func scanInstalledApps() -> [InstalledAppEntry] {
        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            homeApps
        ]

        var seenPaths = Set<String>()
        var found: [InstalledAppEntry] = []

        func scanDir(_ dir: URL, depth: Int) {
            guard depth <= 2,
                  let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                  ) else { return }
            for url in items {
                let path = url.standardizedFileURL.path
                if url.pathExtension.lowercased() == "app" {
                    guard seenPaths.insert(path).inserted else { continue }
                    let rawName = url.deletingPathExtension().lastPathComponent
                    let localized = fm.displayName(atPath: path)
                    let displayName = localized.hasSuffix(".app")
                        ? String(localized.dropLast(4))
                        : localized
                    let bundleID = Bundle(url: url)?.bundleIdentifier ?? ""
                    let key = "\(displayName) \(rawName) \(bundleID)".lowercased()
                    found.append(InstalledAppEntry(
                        url: url,
                        displayName: displayName.isEmpty ? rawName : displayName,
                        rawName: rawName,
                        bundleID: bundleID,
                        searchKey: key
                    ))
                } else if depth < 2 {
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir && !url.pathExtension.isEmpty == false {
                        scanDir(url, depth: depth + 1)
                    }
                }
            }
        }

        for root in roots {
            scanDir(root, depth: 0)
        }

        found.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        return found
    }
}

// MARK: - Quick Process Scanner (for Global Kill Process)

struct QuickProcessEntry: Equatable {
    let pid: Int32
    let name: String
    let cpuPercent: Double
    let memoryBytes: UInt64
    let executablePath: String?
    let bundleURL: URL?
    var startIdentity: ProcessStartIdentity? = nil
}

enum QuickProcessScanner {
    static func fetchProcesses() async -> [QuickProcessEntry] {
        // Snapshot running GUI apps on main thread for localized names & icons
        let appMap: [pid_t: (name: String, bundleURL: URL?)] = await MainActor.run {
            var map: [pid_t: (String, URL?)] = [:]
            for app in NSWorkspace.shared.runningApplications {
                map[app.processIdentifier] = (app.localizedName ?? "", app.bundleURL)
            }
            return map
        }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/ps")
                proc.arguments = ["-axo", "pid=,pcpu=,rss=,comm="]
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice

                var entries: [QuickProcessEntry] = []
                do {
                    try proc.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    if let output = String(data: data, encoding: .utf8) {
                        let myPID = getpid()
                        for rawLine in output.split(separator: "\n") {
                            let line = rawLine.trimmingCharacters(in: .whitespaces)
                            guard !line.isEmpty else { continue }
                            let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
                            guard parts.count == 4,
                                  let pid = Int32(parts[0]),
                                  pid > 1, pid != myPID else { continue }
                            let cpu = Double(parts[1]) ?? 0
                            let rssKB = UInt64(parts[2]) ?? 0
                            let comm = String(parts[3])
                            let baseName = URL(fileURLWithPath: comm).lastPathComponent
                            let appInfo = appMap[pid]
                            let displayName = (appInfo?.name.isEmpty == false) ? appInfo!.name : baseName
                            entries.append(QuickProcessEntry(
                                pid: pid,
                                name: displayName,
                                cpuPercent: cpu,
                                memoryBytes: rssKB * 1024,
                                executablePath: comm,
                                bundleURL: appInfo?.bundleURL,
                                startIdentity: ProcessStartIdentity.read(pid: pid)
                            ))
                        }
                    }
                } catch {
                    // ignore
                }

                entries.sort {
                    if $0.memoryBytes != $1.memoryBytes { return $0.memoryBytes > $1.memoryBytes }
                    return $0.cpuPercent > $1.cpuPercent
                }
                continuation.resume(returning: entries)
            }
        }
    }
}

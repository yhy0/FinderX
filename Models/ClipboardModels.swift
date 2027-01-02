import AppKit
import Carbon
import Foundation
import ImageIO

// MARK: - Content Kind

enum ClipboardContentKind: String, CaseIterable, Codable, Sendable {
    case text
    case richText
    case image
    case file
    case link
    case color

    var title: String {
        switch self {
        case .text: return L("文本", "Text")
        case .richText: return L("富文本", "Rich Text")
        case .image: return L("图片", "Image")
        case .file: return L("文件", "File")
        case .link: return L("链接", "Link")
        case .color: return L("颜色", "Color")
        }
    }

    var symbol: String {
        switch self {
        case .text: return "doc.plaintext"
        case .richText: return "doc.richtext"
        case .image: return "photo"
        case .file: return "folder"
        case .link: return "link"
        case .color: return "paintpalette"
        }
    }

    var accentColor: NSColor {
        switch self {
        case .text: return .systemBlue
        case .richText: return .systemIndigo
        case .image: return .systemPink
        case .file: return .systemOrange
        case .link: return .systemTeal
        case .color: return .systemPurple
        }
    }
}

enum ClipboardStorageKind: String, Codable, Sendable {
    case inline
    case file
}

// MARK: - Clipboard Item Model

struct ClipboardItem: Identifiable, Equatable, Sendable {
    let eventID: String
    let contentID: String
    let uniqueHash: String
    let kind: ClipboardContentKind
    let pasteboardTypeRaw: String
    let storageKind: ClipboardStorageKind
    let inlineText: String?
    let filePath: String?
    let previewText: String
    let ocrText: String?
    let byteSize: Int
    let lineCount: Int
    let sourceAppName: String
    let sourceBundleID: String
    let sourceAppPath: String
    let createdAt: Date
    var isPinned: Bool
    var categoryTag: String
    var customTitle: String = ""

    var id: String { eventID }

    var pasteboardType: NSPasteboard.PasteboardType {
        NSPasteboard.PasteboardType(pasteboardTypeRaw)
    }

    var displayAppName: String {
        if !sourceAppName.isEmpty { return sourceAppName }
        if !sourceBundleID.isEmpty { return sourceBundleID }
        return L("未知应用", "Unknown App")
    }

    var hasCustomTitle: Bool {
        !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayTitle: String {
        let trimmed = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? displayAppName : trimmed
    }

    func resolvedData() -> Data? {
        if storageKind == .file, let filePath, !filePath.isEmpty {
            return try? Data(contentsOf: URL(fileURLWithPath: filePath))
        }
        if let inlineText {
            if kind == .richText && pasteboardType == .rtf {
                // Small RTF captures are stored as base64. Older captures in
                // the 48–64 KiB gap may contain only the plain fallback; do
                // not advertise those UTF-8 bytes as invalid RTF.
                guard let data = Data(base64Encoded: inlineText),
                      data.starts(with: Data("{\\rtf".utf8)) else { return nil }
                return data
            }
            return inlineText.data(using: .utf8)
        }
        return nil
    }

    func resolvedPlainText() -> String {
        if kind == .image {
            return ocrText ?? ""
        }
        if storageKind == .file, let data = resolvedData() {
            if pasteboardType == .rtf || pasteboardType == .rtfd {
                if let attr = NSAttributedString(rtf: data, documentAttributes: nil) {
                    return attr.string
                }
            }
            if let str = String(data: data, encoding: .utf8) {
                return str
            }
        }
        if let inlineText {
            if (pasteboardType == .rtf || pasteboardType == .rtfd),
               let data = Data(base64Encoded: inlineText),
               let attr = NSAttributedString(rtf: data, documentAttributes: nil) {
                return attr.string
            }
            return inlineText
        }
        return previewText
    }

    func resolvedFileURLs() -> [URL] {
        guard kind == .file else { return [] }
        let raw = inlineText ?? previewText
        return raw
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0) }
    }

    private static let shortDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM/dd HH:mm"
        return fmt
    }()

    func resolvedImage() -> NSImage? {
        guard kind == .image else { return nil }
        if let filePath, !filePath.isEmpty, FileManager.default.fileExists(atPath: filePath) {
            return NSImage(contentsOfFile: filePath)
        }
        if let data = resolvedData() {
            return NSImage(data: data)
        }
        return nil
    }

    static let imageFileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp"
    ]

    var singleExistingImageFileURL: URL? {
        guard kind == .file else { return nil }
        let urls = resolvedFileURLs()
        guard urls.count == 1, let first = urls.first else { return nil }
        guard Self.imageFileExtensions.contains(first.pathExtension.lowercased()),
              FileManager.default.fileExists(atPath: first.path) else {
            return nil
        }
        return first
    }

    /// 零磁盘 I/O 快速判断是否可能需要异步解码图片缩略图。
    var mayHaveImageThumbnail: Bool {
        if kind == .image { return true }
        guard kind == .file else { return false }
        let urls = resolvedFileURLs()
        guard urls.count == 1, let first = urls.first else { return false }
        return Self.imageFileExtensions.contains(first.pathExtension.lowercased())
    }

    fileprivate func thumbnailKey(maxPixelSize: Int) -> String {
        "\(contentID)|\(min(1024, max(1, maxPixelSize)))"
    }

    /// Memory-only cache lookup for visible card reuse; no disk I/O.
    func cachedThumbnailImage(maxPixelSize: Int = 260) -> NSImage? {
        ClipboardImageThumbnailCache.image(forKey: thumbnailKey(maxPixelSize: maxPixelSize))
    }

    /// The drawer explicitly cancels obsolete subscribers during reuse and dismissal.
    @MainActor @discardableResult
    func loadThumbnailImageAsync(maxPixelSize: Int = 260, completion: @escaping @MainActor (NSImage?) -> Void) -> ClipboardThumbnailRequest {
        ClipboardThumbnailLoader.shared.request(item: self, maxPixelSize: maxPixelSize, completion: completion)
    }

    func resolvedThumbnailImage(maxPixelSize: Int = 260) -> NSImage? {
        let cacheKey = thumbnailKey(maxPixelSize: maxPixelSize)
        if let cached = ClipboardImageThumbnailCache.image(forKey: cacheKey) { return cached }
        guard let cgThumb = decodeThumbnailCGImage(maxPixelSize: maxPixelSize) else { return nil }
        let thumb = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
        ClipboardImageThumbnailCache.store(thumb, forKey: cacheKey, cost: cgThumb.bytesPerRow * cgThumb.height)
        return thumb
    }

    fileprivate func decodeThumbnailCGImage(maxPixelSize: Int) -> CGImage? {
        let imageFileURL: URL?
        if kind == .image {
            imageFileURL = (filePath != nil && !filePath!.isEmpty && FileManager.default.fileExists(atPath: filePath!))
                ? URL(fileURLWithPath: filePath!) : nil
        } else if let fileURL = singleExistingImageFileURL {
            imageFileURL = fileURL
        } else {
            return nil
        }
        let source: CGImageSource?
        if let imageFileURL {
            source = CGImageSourceCreateWithURL(imageFileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        } else if kind == .image, let data = resolvedData() {
            source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        } else {
            source = nil
        }
        guard let source else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(1024, max(1, maxPixelSize))
        ]
        // Do not fall back to full-resolution image on a thumbnail failure.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func parsedColor() -> NSColor? {
        guard kind == .color else { return nil }
        return Self.parseColor(from: previewText)
    }

    func relativeTimeString(now: Date = Date()) -> String {
        let diff = max(0, Int(now.timeIntervalSince(createdAt)))
        if diff < 60 { return L("刚刚", "Just now") }
        if diff < 3600 { return L("\(diff / 60) 分钟前", "\(diff / 60)m ago") }
        if diff < 86400 { return L("\(diff / 3600) 小时前", "\(diff / 3600)h ago") }
        if diff < 86400 * 7 { return L("\(diff / 86400) 天前", "\(diff / 86400)d ago") }
        return Self.shortDateFormatter.string(from: createdAt)
    }

    func footerSummary() -> String {
        switch kind {
        case .image:
            let sizeStr = FileItem.formattedSize(Int64(byteSize))
            if let ocr = ocrText, !ocr.isEmpty {
                return "\(sizeStr) · OCR"
            }
            return sizeStr
        case .file:
            let urls = resolvedFileURLs()
            if urls.count > 1 {
                return L("\(urls.count) 个文件", "\(urls.count) files")
            }
            return urls.first?.pathExtension.uppercased().isEmpty == false
                ? urls.first!.pathExtension.uppercased()
                : L("文件", "File")
        case .color:
            return previewText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        case .link:
            if let url = URL(string: previewText.trimmingCharacters(in: .whitespacesAndNewlines)),
               let host = url.host, !host.isEmpty {
                return host
            }
            return L("网页链接", "Web Link")
        case .text, .richText:
            let chars = previewText.count
            if lineCount > 1 {
                return L("\(chars) 字 · \(lineCount) 行", "\(chars) chars · \(lineCount) lines")
            }
            return L("\(chars) 字符", "\(chars) chars")
        }
    }

    // MARK: - Color & Link Heuristics

    static func parseColor(from raw: String) -> NSColor? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 48 else { return nil }

        // HEX: #RGB, #RRGGBB, #RRGGBBAA
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            guard hex.allSatisfy({ $0.isHexDigit }) else { return nil }
            var value: UInt64 = 0
            guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
            switch hex.count {
            case 3:
                let r = CGFloat((value & 0xF00) >> 8) / 15.0
                let g = CGFloat((value & 0x0F0) >> 4) / 15.0
                let b = CGFloat(value & 0x00F) / 15.0
                return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            case 6:
                let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
                let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
                let b = CGFloat(value & 0x0000FF) / 255.0
                return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            case 8:
                let r = CGFloat((value & 0xFF00_0000) >> 24) / 255.0
                let g = CGFloat((value & 0x00FF_0000) >> 16) / 255.0
                let b = CGFloat((value & 0x0000_FF00) >> 8) / 255.0
                let a = CGFloat(value & 0x0000_00FF) / 255.0
                return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
            default:
                return nil
            }
        }

        // rgb(r, g, b) / rgba(r, g, b, a)
        let lower = s.lowercased()
        if (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")) && lower.hasSuffix(")") {
            let inner = lower
                .replacingOccurrences(of: "rgba(", with: "")
                .replacingOccurrences(of: "rgb(", with: "")
                .dropLast()
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 3 || parts.count == 4,
               let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]),
               (0...255).contains(r), (0...255).contains(g), (0...255).contains(b) {
                let a = parts.count == 4 ? (Double(parts[3]) ?? 1.0) : 1.0
                return NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: max(0, min(1, a)))
            }
        }
        return nil
    }

    static func isWebLink(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains("\n"), !s.contains(" "), s.count <= 2048 else { return false }
        let lower = s.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        guard let url = URL(string: s), let host = url.host, host.contains(".") else { return false }
        return true
    }
}

// MARK: - Shortcut & Settings Models

struct ClipboardShortcut: Codable, Equatable, Hashable {
    var modifiersRawValue: UInt
    var keyCode: UInt16
    var displayKey: String

    static let defaultDrawerShortcut = ClipboardShortcut(
        modifiersRawValue: NSEvent.ModifierFlags([.command, .shift]).rawValue,
        keyCode: UInt16(kVK_ANSI_V),
        displayKey: "V"
    )

    static let defaultSpotlightShortcut = ClipboardShortcut(
        modifiersRawValue: NSEvent.ModifierFlags([.option]).rawValue,
        keyCode: UInt16(kVK_Space),
        displayKey: "Space"
    )

    /// Open/Save panel jump to the folder Finder X is currently browsing. Default ⌥⌘G.
    static let defaultFileDialogJumpShortcut = ClipboardShortcut(
        modifiersRawValue: NSEvent.ModifierFlags([.option, .command]).rawValue,
        keyCode: UInt16(kVK_ANSI_G),
        displayKey: "G"
    )

    var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiersRawValue).intersection([.command, .option, .control, .shift])
    }

    var carbonModifiers: UInt32 {
        var flags: UInt32 = 0
        if modifiers.contains(.command) { flags |= UInt32(cmdKey) }
        if modifiers.contains(.option) { flags |= UInt32(optionKey) }
        if modifiers.contains(.control) { flags |= UInt32(controlKey) }
        if modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }

    var displayString: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + displayKey
    }

    static func keyDisplayName(for keyCode: UInt16, characters: String?) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            return (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
    }
}

struct ClipboardIgnoredApp: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let bundleIdentifier: String?
    let path: String

    init(name: String, bundleIdentifier: String?, path: String) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.path = path
        self.id = bundleIdentifier ?? path
    }

    /// 内置主流密码管理器 Bundle ID 集合，默认配合「忽略敏感内容」策略拦截，不依赖首次启动时是否刚好装在 /Applications。
    static let builtInPasswordManagerBundleIDs: Set<String> = [
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "2BUA8C4S2C.com.agilebits.onepassword4-helper",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.strongboxsafe.strongbox",
        "com.strongboxsafe.strongbox.pro",
        "in.sinew.Enpass-Desktop",
        "io.enpass.Enpass",
        "ch.protonmail.pass",
        "me.proton.pass.electron",
        "com.dashlane.Dashlane",
        "com.dashlane.dashlanephonefinal",
        "com.keepersecurity.passwordkeeper",
        "com.lastpass.LastPass"
    ]

    static var defaultApps: [ClipboardIgnoredApp] {
        var list: [ClipboardIgnoredApp] = [
            ClipboardIgnoredApp(
                name: L("钥匙串访问", "Keychain Access"),
                bundleIdentifier: "com.apple.keychainaccess",
                path: "/System/Applications/Utilities/Keychain Access.app"
            ),
            ClipboardIgnoredApp(
                name: L("密码", "Passwords"),
                bundleIdentifier: "com.apple.Passwords",
                path: "/System/Applications/Passwords.app"
            )
        ]
        let optionalManagers: [(String, String, String)] = [
            ("1Password", "com.1password.1password", "/Applications/1Password.app"),
            ("1Password 7", "com.agilebits.onepassword7", "/Applications/1Password 7.app"),
            ("Bitwarden", "com.bitwarden.desktop", "/Applications/Bitwarden.app"),
            ("KeePassXC", "org.keepassxc.keepassxc", "/Applications/KeePassXC.app"),
            ("Strongbox", "com.strongboxsafe.strongbox", "/Applications/Strongbox.app"),
            ("Enpass", "in.sinew.Enpass-Desktop", "/Applications/Enpass.app"),
            ("Proton Pass", "me.proton.pass.electron", "/Applications/Proton Pass.app"),
            ("Dashlane", "com.dashlane.Dashlane", "/Applications/Dashlane.app")
        ]
        for (name, bid, path) in optionalManagers where FileManager.default.fileExists(atPath: path) {
            list.append(ClipboardIgnoredApp(name: name, bundleIdentifier: bid, path: path))
        }
        return list
    }
}

enum ClipboardRetentionOption: Int, CaseIterable {
    case oneDay = 1
    case sevenDays = 7
    case thirtyDays = 30
    case ninetyDays = 90
    case forever = 0

    var title: String {
        switch self {
        case .oneDay: return L("1 天", "1 Day")
        case .sevenDays: return L("7 天", "7 Days")
        case .thirtyDays: return L("30 天", "30 Days")
        case .ninetyDays: return L("90 天", "90 Days")
        case .forever: return L("永久保留", "Forever")
        }
    }
}

enum ClipboardQuickPasteModifier: Int, CaseIterable {
    case command = 0
    case option = 1
    case control = 2

    var title: String {
        switch self {
        case .command: return "⌘ Command (⌘1–⌘9)"
        case .option: return "⌥ Option (⌥1–⌥9)"
        case .control: return "⌃ Control (⌃1–⌃9)"
        }
    }

    var symbol: String {
        switch self {
        case .command: return "⌘"
        case .option: return "⌥"
        case .control: return "⌃"
        }
    }

    var eventFlag: NSEvent.ModifierFlags {
        switch self {
        case .command: return .command
        case .option: return .option
        case .control: return .control
        }
    }
}

/// Explicit cancellation avoids a recycled card retaining a callback or obsolete image.
@MainActor
final class ClipboardThumbnailRequest {
    private var cancelHandler: (() -> Void)?
    fileprivate init(_ cancelHandler: (() -> Void)? = nil) { self.cancelHandler = cancelHandler }
    func cancel() {
        cancelHandler?()
        cancelHandler = nil
    }
}

/// At most two decodes run concurrently; all subscribers to one content/size key
/// share that decode. A dismissed drawer never repopulates the decoded-image cache.
@MainActor
final class ClipboardThumbnailLoader {
    static let shared = ClipboardThumbnailLoader()
    private struct Flight {
        let generation: UUID
        let operation: BlockOperation
        var callbacks: [UUID: @MainActor (NSImage?) -> Void]
    }
    private var flights: [String: Flight] = [:]
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.local.FinderX.clipboard.thumb"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private(set) var decodeStarts = 0
    var inFlightCount: Int { flights.count }

    @discardableResult
    func request(item: ClipboardItem, maxPixelSize: Int = 260, completion: @escaping @MainActor (NSImage?) -> Void) -> ClipboardThumbnailRequest {
        let key = item.thumbnailKey(maxPixelSize: maxPixelSize)
        if let cached = ClipboardImageThumbnailCache.image(forKey: key) {
            completion(cached)
            return ClipboardThumbnailRequest()
        }
        let subscriber = UUID()
        if var flight = flights[key] {
            flight.callbacks[subscriber] = completion
            flights[key] = flight
        } else {
            let generation = UUID()
            let operation = BlockOperation { [weak self] in
                let decoded = item.decodeThumbnailCGImage(maxPixelSize: maxPixelSize)
                Task { @MainActor [weak self] in
                    self?.finish(key: key, generation: generation, image: decoded)
                }
            }
            flights[key] = Flight(generation: generation, operation: operation, callbacks: [subscriber: completion])
            decodeStarts += 1
            queue.addOperation(operation)
        }
        return ClipboardThumbnailRequest { [weak self] in self?.cancel(key: key, subscriber: subscriber) }
    }

    private func cancel(key: String, subscriber: UUID) {
        guard var flight = flights[key], flight.callbacks.removeValue(forKey: subscriber) != nil else { return }
        // A running decode can serve a new subscriber if its card reappears, but no
        // obsolete callback survives. Cancel queued work that no longer has demand.
        if flight.callbacks.isEmpty && !flight.operation.isExecuting {
            flight.operation.cancel()
            flights.removeValue(forKey: key)
        } else {
            flights[key] = flight
        }
    }

    private func finish(key: String, generation: UUID, image: CGImage?) {
        guard let flight = flights[key], flight.generation == generation else { return }
        flights.removeValue(forKey: key)
        guard !flight.callbacks.isEmpty else { return }
        let thumbnail = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        if let image, let thumbnail {
            ClipboardImageThumbnailCache.store(thumbnail, forKey: key, cost: image.bytesPerRow * image.height)
        }
        for callback in flight.callbacks.values { callback(thumbnail) }
    }

    func cancelAll() {
        for flight in flights.values { flight.operation.cancel() }
        flights.removeAll()
    }
}

/// 有界内存缩略图缓存（抽屉关闭时主动清空）。
enum ClipboardImageThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 64
        c.totalCostLimit = 12 * 1024 * 1024
        return c
    }()

    static func image(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    static func store(_ image: NSImage, forKey key: String, cost: Int) {
        cache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }

    static func clear() {
        cache.removeAllObjects()
    }
}

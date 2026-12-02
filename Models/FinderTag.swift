import AppKit
import Foundation

struct FinderTag: Equatable, Hashable {
    let name: String
    let colorIndex: Int // 0=none, 1=gray, 2=green, 3=purple, 4=blue, 5=yellow, 6=red, 7=orange

    var nsColor: NSColor {
        switch colorIndex {
        case 1: return .systemGray
        case 2: return .systemGreen
        case 3: return .systemPurple
        case 4: return .systemBlue
        case 5: return .systemYellow
        case 6: return .systemRed
        case 7: return .systemOrange
        default: return .secondaryLabelColor
        }
    }

    var isColored: Bool {
        colorIndex >= 1 && colorIndex <= 7
    }

    func dotImage(size: CGFloat = 11) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: size - 2, height: size - 2)
        let path = NSBezierPath(ovalIn: rect)
        if isColored {
            nsColor.setFill()
            path.fill()
        } else {
            NSColor.secondaryLabelColor.setStroke()
            path.lineWidth = 1.4
            path.stroke()
        }
        img.unlockFocus()
        return img
    }
}

enum FinderTagStore {
    static let standardTags: [FinderTag] = [
        FinderTag(name: "红色", colorIndex: 6),
        FinderTag(name: "橙色", colorIndex: 7),
        FinderTag(name: "黄色", colorIndex: 5),
        FinderTag(name: "绿色", colorIndex: 2),
        FinderTag(name: "蓝色", colorIndex: 4),
        FinderTag(name: "紫色", colorIndex: 3),
        FinderTag(name: "灰色", colorIndex: 1)
    ]

    static let catalogChanged = Notification.Name("FinderX.TagCatalogChanged")
    private static let customTagsKey = "FinderX.KnownCustomTags"
    private static var cachedTags: [FinderTag]?

    static func allTags(forceReload: Bool = false) -> [FinderTag] {
        if !forceReload, let cached = cachedTags {
            return cached
        }
        let loaded = loadSystemFinderTags()
        let systemTags = loaded.isEmpty ? standardTags : loaded
        let systemNames = Set(systemTags.map(\.name))
        let custom = (UserDefaults.standard.stringArray(forKey: customTagsKey) ?? [])
            .filter { !systemNames.contains($0) }.map { FinderTag(name: $0, colorIndex: 0) }
        let result = systemTags + custom
        cachedTags = result
        return result
    }

    static func color(forTagName name: String) -> NSColor? {
        if let match = allTags().first(where: { $0.name == name }) {
            return match.isColored ? match.nsColor : nil
        }
        switch name.lowercased() {
        case "red", "红色": return .systemRed
        case "orange", "橙色": return .systemOrange
        case "yellow", "黄色": return .systemYellow
        case "green", "绿色": return .systemGreen
        case "blue", "蓝色": return .systemBlue
        case "purple", "紫色": return .systemPurple
        case "gray", "grey", "灰色": return .systemGray
        default: return nil
        }
    }

    static func primaryColor(for tagNames: [String]) -> NSColor? {
        for name in tagNames {
            if let c = color(forTagName: name) {
                return c
            }
        }
        return nil
    }

    private static var tintedFolderCache: [String: NSImage] = [:]

    /// Renders a native-style tinted folder icon matching macOS colored tag folders.
    static func tintedFolderIcon(color: NSColor, size: CGFloat = 16) -> NSImage {
        let key = "\(color.description)_\(Int(size))"
        if let cached = tintedFolderCache[key] {
            return cached
        }
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let config = NSImage.SymbolConfiguration(pointSize: size * 0.88, weight: .regular)
            if let symbol = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let s = symbol.size
                let drawRect = NSRect(
                    x: (rect.width - s.width) / 2,
                    y: (rect.height - s.height) / 2,
                    width: s.width,
                    height: s.height
                )
                // Draw base tinted folder
                let tinted = NSImage(size: s, flipped: false) { symRect in
                    symbol.draw(in: symRect)
                    color.setFill()
                    symRect.fill(using: .sourceAtop)
                    // Subtle top highlight for native macOS depth
                    if let grad = NSGradient(
                        starting: NSColor.white.withAlphaComponent(0.28),
                        ending: NSColor.black.withAlphaComponent(0.10)
                    ) {
                        NSGraphicsContext.current?.compositingOperation = .sourceAtop
                        grad.draw(in: symRect, angle: -90)
                    }
                    return true
                }
                tinted.draw(in: drawRect)
            }
            return true
        }
        tintedFolderCache[key] = img
        return img
    }

    static func tags(for url: URL) -> [String] {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
    }

    static func toggleTag(_ tagName: String, on urls: [URL]) throws {
        guard !urls.isEmpty else { return }
        let allHaveTag = urls.allSatisfy { tags(for: $0).contains(tagName) }

        for url in urls {
            var current = tags(for: url)
            if allHaveTag {
                current.removeAll { $0 == tagName }
            } else if !current.contains(tagName) {
                current.append(tagName)
            }
            try setTags(current, on: url)
        }
    }

    static func applyEdits(added: [String], removed: Set<String>, to urls: [URL]) throws {
        for url in urls {
            var tags = tags(for: url).filter { !removed.contains($0) }
            tags.append(contentsOf: added.filter { !tags.contains($0) })
            try setTags(tags, on: url)
        }
        let known = Set(allTags().map(\.name))
        let newTags = added.filter { !known.contains($0) }
        guard !newTags.isEmpty else { return }
        let previous = UserDefaults.standard.stringArray(forKey: customTagsKey) ?? []
        UserDefaults.standard.set(previous + newTags, forKey: customTagsKey)
        cachedTags = nil
        NotificationCenter.default.post(name: catalogChanged, object: nil)
    }

    private static func setTags(_ tags: [String], on url: URL) throws {
        let cleanURL = URL(fileURLWithPath: url.path)
        try (cleanURL as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
        FileOperations.notifyChange(in: url.deletingLastPathComponent())
    }

    private static func loadSystemFinderTags() -> [FinderTag] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let plistURL = home.appendingPathComponent("Library/SyncedPreferences/com.apple.finder.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let values = plist["values"] as? [String: Any],
              let tagDict = values["FinderTagDict"] as? [String: Any],
              let valueDict = tagDict["value"] as? [String: Any],
              let rawTags = valueDict["FinderTags"] as? [[String: Any]] else {
            return []
        }

        var result: [FinderTag] = []
        var seen = Set<String>()
        for entry in rawTags {
            guard let name = entry["n"] as? String, !name.isEmpty, !seen.contains(name) else { continue }
            let visible = (entry["v"] as? Bool) ?? true
            if !visible { continue }
            let colorIdx = (entry["l"] as? Int) ?? 0
            seen.insert(name)
            result.append(FinderTag(name: name, colorIndex: colorIdx))
        }
        return result
    }
}

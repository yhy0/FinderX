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

    private static var cachedTags: [FinderTag]?

    static func allTags(forceReload: Bool = false) -> [FinderTag] {
        if !forceReload, let cached = cachedTags {
            return cached
        }
        let loaded = loadSystemFinderTags()
        let result = loaded.isEmpty ? standardTags : loaded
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

    static func tags(for url: URL) -> [String] {
        (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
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
            try (url as NSURL).setResourceValue(current, forKey: .tagNamesKey)
            FileOperations.notifyChange(in: url.deletingLastPathComponent())
        }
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

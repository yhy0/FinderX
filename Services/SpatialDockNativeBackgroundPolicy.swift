import AppKit

/// Native Dock can represent an app with a LaunchServices-recognized
/// background activity even when its normal application PID is absent.
/// Mirror that positive exact app-URL evidence for presentation only;
/// never guess a helper PID or assign an ordinary Space/window.
enum SpatialDockNativeBackgroundPolicy {
    struct Application: Equatable, Sendable {
        let path: String
        let bundleID: String?
        var pinCandidate: SpatialDockPin? {
            SpatialDockPin.make(url: URL(fileURLWithPath: path), kind: .application,
                                bundleID: bundleID)
        }
    }

    static func candidates(applications: [SpatialDockAppDescriptor],
                           nativeSnapshot: SpatialDockNativeTileSnapshot) -> [Application] {
        let regularPaths = Set(applications.compactMap { $0.path.map(SpatialDockNativeTileSnapshot.pathKey) })
        // A regular descriptor with unknown URL cannot disprove that it
        // represents a native tile using the same bundle ID. Stay conservative
        // without conflating two positive, distinct installation URLs.
        let unknownPaths = Set(applications.filter { $0.path?.isEmpty != false }
            .compactMap { $0.bundleID?.lowercased() })
        let grouped = Dictionary(grouping: nativeSnapshot.records, by: {
            SpatialDockNativeTileSnapshot.pathKey($0.path)
        })
        return grouped.keys.sorted().compactMap { path in
            guard let records = grouped[path], let first = records.first,
                  first.path.hasPrefix("/"),
                  !regularPaths.contains(path),
                  first.bundleID.map({ !unknownPaths.contains($0.lowercased()) }) ?? true,
                  first.bundleID?.lowercased() != "com.apple.finder",
                  path != "/System/Library/CoreServices/Finder.app",
                  URL(fileURLWithPath: path).pathExtension.lowercased() == "app",
                  records.allSatisfy({ $0.isRunning == true && $0.bundleID == first.bundleID }) else { return nil }
            // Contradictory duplicate native tiles cannot prove background
            // state. Exact URL, not a display title or bundle-ID alias.
            return Application(path: path, bundleID: first.bundleID)
        }
    }

    static func project(_ original: [SpatialDockRailItem], applications: [SpatialDockAppDescriptor],
                        nativeSnapshot: SpatialDockNativeTileSnapshot) -> [SpatialDockRailItem] {
        let active = candidates(applications: applications, nativeSnapshot: nativeSnapshot)
        guard !active.isEmpty else { return original }
        var result = original
        for app in active {
            if let index = result.firstIndex(where: {
                ($0.pin ?? $0.pinCandidate)?.path == app.path
            }) {
                // A regular view already owns this tile (including the
                // composer's unambiguous relocated-app fallback). Do not
                // replace its positive PID/group evidence with background.
                if SpatialDockHoverStatusPolicy.matchedRegularPIDs(result[index], applications: applications).isEmpty {
                    result[index].nativeBackgroundRunning = true
                }
                continue
            }
            guard let candidate = app.pinCandidate else { continue }
            let tile = SpatialDockRailItem(id: .nativeBackground(app.path), section: .windows,
                                           title: candidate.title, pinCandidate: candidate,
                                           nativeBackgroundRunning: true)
            let insertion = result.firstIndex { $0.section.rawValue > SpatialDockRailSection.windows.rawValue }
                ?? result.endIndex
            result.insert(tile, at: insertion)
        }
        return result
    }

    /// Fresh regular-app inventory plus current exact native record gates
    /// a background launcher click. An app that meanwhile became regular
    /// is handled by the next normal scoped rail, never by a stale tile.
    static func permitsOpen(_ entry: SpatialDockRailItem, applications: [SpatialDockAppDescriptor],
                            nativeSnapshot: SpatialDockNativeTileSnapshot) -> Bool {
        guard entry.nativeBackgroundRunning,
              case let .nativeBackground(path) = entry.id,
              entry.pinCandidate?.path == path else { return false }
        return candidates(applications: applications, nativeSnapshot: nativeSnapshot).contains { $0.path == path }
    }
}

import AppKit
import ApplicationServices
import CoreGraphics

/// AppKit's native Window menu can enumerate remote/fullscreen windows even
/// when AXWindows is empty. Correlate its actual window action with a unique
/// live WindowServer title and ID when available. When macOS redacts titles,
/// retain the exact native AXMenuItem instead of guessing a CG window ID.
/// Never read browser profiles, tabs or account data, nor request capture
/// permission, open a menu, activate an app or switch Spaces during discovery.
enum SpatialDockNativeWindowMenu {
    struct Record {
        let window: SpatialDockWindow
        let title: String
    }
    struct Entry {
        let title: String
        let handle: AXUIElement
        let selected: Bool
    }

    /// Immutable retained native accessibility reference. Crosses the main
    /// actor only as an opaque row token; all AX IPC and comparison stay on
    /// the interaction worker. No title-only lookup may substitute a new row.
    final class Reference: @unchecked Sendable {
        fileprivate let entry: Entry
        fileprivate let candidateIDs: Set<CGWindowID>
        fileprivate init(entry: Entry, candidateIDs: Set<CGWindowID>) {
            self.entry = entry
            self.candidateIDs = candidateIDs
        }

        /// Cache association, never focus/move authority. Require the same
        /// native item, exact live title and unchanged target-process cohort.
        func matchesProfileEvidence(_ other: Reference) -> Bool {
            entry.title == other.entry.title && candidateIDs == other.candidateIDs &&
                CFEqual(entry.handle, other.entry.handle)
        }
    }

    #if DEBUG
    static func profileEvidenceFixture(pid: pid_t, title: String, ids: Set<CGWindowID>) -> Reference {
        Reference(entry: Entry(title: title, handle: AXUIElementCreateApplication(pid), selected: false), candidateIDs: ids)
    }
    #endif

    private struct Inventory {
        var records: [Record] = []
        var candidateIDs: Set<CGWindowID> = []
    }

    /// Exact title, unique in BOTH sources, never a fuzzy/geometry match or
    /// a guess based on native menu ordering. Duplicate titles remain in the
    /// AX-ID path; do not select an ambiguous sibling through this fallback.
    static func uniqueMatches(records: [Record], menuTitles: [String]) -> [CGWindowID: Int] {
        let counts = Dictionary(grouping: records, by: \.title)
        let menu = Dictionary(grouping: menuTitles.indices, by: { menuTitles[$0] })
        var matches: [CGWindowID: Int] = [:]
        for (title, group) in counts {
            guard !title.isEmpty, group.count == 1, let indices = menu[title], indices.count == 1,
                  group[0].window.id != 0 else { continue }
            matches[group[0].window.id] = indices[0]
        }
        return matches
    }

    static func inventory(pid: pid_t) -> [Record]? {
        windowInventory(pid: pid)?.records
    }

    private static func windowInventory(pid: pid_t, redactTitles: Bool = false) -> Inventory? {
        guard let raw = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) else { return nil }
        let rows = raw as NSArray
        var result = Inventory()
        for i in 0..<rows.count {
            guard let r = rows.object(at: i) as? NSDictionary,
                  r[kCGWindowOwnerPID as String] as? pid_t == pid,
                  r[kCGWindowLayer as String] as? Int == 0,
                  let id = r[kCGWindowNumber as String] as? CGWindowID, id != 0,
                  let dict = r[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  frame.width >= 64, frame.height >= 48 else { continue }
            result.candidateIDs.insert(id)
            // TCC may redact every foreign title even when the testing
            // shell can read it. IDs are still useful for stale-row proof.
            if !redactTitles, let title = r[kCGWindowName as String] as? String, !title.isEmpty {
                result.records.append(.init(window: .init(id: id, pid: pid, bounds: frame), title: title))
            }
        }
        return result
    }

    private static func prepare(_ e: AXUIElement, deadline: TimeInterval, shouldProceed: () -> Bool) -> Bool {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        return shouldProceed() && remaining > 0 &&
            AXUIElementSetMessagingTimeout(e, Float(min(remaining, 0.06))) == .success
    }

    private static func read(_ e: AXUIElement, _ attribute: String, deadline: TimeInterval,
                             shouldProceed: () -> Bool) -> CFTypeRef? {
        guard prepare(e, deadline: deadline, shouldProceed: shouldProceed) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    /// The system action identifier is language-independent. The Window menu
    /// is normally immediately before Help. Inspect only the last few menus
    /// and their direct items, not browsing history, profiles or submenus.
    /// A completed menu scan is required before claiming unique matches.
    static func entries(pid: pid_t, titles: Set<String>? = nil, deadline: TimeInterval,
                        shouldProceed: () -> Bool) -> [Entry]? {
        guard titles?.isEmpty != true, AXIsProcessTrusted(), shouldProceed() else { return nil }
        func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
            read(e, key, deadline: deadline, shouldProceed: shouldProceed)
        }
        let app = DockWindowActionExecutor.makeAXApp(pid)
        guard let raw = value(app, kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
              let top = value(raw as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
              top.count >= 3 else { return nil }
        // The Help menu is not a window selector. Prefer penultimate;
        // only nearby direct menus can reasonably contain NSWindow actions.
        for topItem in top.dropLast().suffix(3).reversed() {
            guard shouldProceed(), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            guard let menu = (value(topItem, kAXChildrenAttribute) as? [AXUIElement])?.first,
                  let items = value(menu, kAXChildrenAttribute) as? [AXUIElement],
                  items.count <= 1024 else { continue }
            var matches: [Entry] = []
            for item in items.reversed() {
                guard shouldProceed(), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                // Chrome exposes many empty native menu placeholders. Read
                // their title only; resolve the selector only for exact hits.
                guard prepare(item, deadline: deadline, shouldProceed: shouldProceed) else { return nil }
                var titleValue: CFTypeRef?
                let titleStatus = AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleValue)
                // Some AppKit providers use noValue for separator/placeholder
                // titles. That's not a failed query. Real IPC errors remain
                // incomplete, rather than silently authorizing a unique match.
                if titleStatus == .noValue || titleStatus == .attributeUnsupported { continue }
                guard titleStatus == .success, let title = titleValue as? String else { return nil }
                guard !title.isEmpty, titles?.contains(title) != false else { continue }
                guard value(item, kAXIdentifierAttribute) as? String == "makeKeyAndOrderFront:",
                      value(item, kAXRoleAttribute) as? String == kAXMenuItemRole else { continue }
                var owner: pid_t = 0
                guard AXUIElementGetPid(item, &owner) == .success, owner == pid else { continue }
                let check = value(item, "AXMenuItemMarkChar") as? String
                matches.append(.init(title: title, handle: item, selected: check == "✓"))
            }
            if !matches.isEmpty { return Array(matches.reversed()) }
        }
        return []
    }

    /// Only unique menu titles that have no represented AX counterpart can
    /// become unmapped rows. A duplicate title cannot reveal which AX/CG
    /// window it belongs to, so preserve exact-ID rows rather than guess.
    static func unmappedIndices(menuTitles: [String], axTitles: [String], knownCGTitles: [String],
                                matchedMenuIndices: Set<Int>) -> [Int] {
        let counts = Dictionary(grouping: menuTitles.indices, by: { menuTitles[$0] })
        let ax = Set(axTitles)
        let cg = Set(knownCGTitles)
        return menuTitles.indices.filter { index in
            let title = menuTitles[index]
            return !title.isEmpty && counts[title]?.count == 1 && !ax.contains(title) &&
                !cg.contains(title) && !matchedMenuIndices.contains(index)
        }
    }

    /// When CG titles are redacted and the native document menu covers at
    /// least the AX count, it is the authoritative enumeration. AXFocused
    /// titles can differ from the NSWindow menu title (e.g. Chrome profile
    /// suffixes); adding both creates a false extra window.
    static func retainedAXIndices(menuTitles: [String], axTitles: [String], namedCGCount: Int,
                                  exactMappedAXIndices: Set<Int>) -> Set<Int>? {
        guard !menuTitles.isEmpty, menuTitles.count >= axTitles.count,
              namedCGCount < menuTitles.count, Set(menuTitles).count == menuTitles.count else { return nil }
        let axCounts = Dictionary(grouping: axTitles.indices, by: { axTitles[$0] })
        let titles = Set(menuTitles)
        return Set(axTitles.indices.filter { titles.contains(axTitles[$0]) && axCounts[axTitles[$0]]?.count == 1 })
            .union(exactMappedAXIndices)
    }

    static func supplement(pid: pid_t, existing: [SpatialDockWindowChoice], deadline: TimeInterval,
                           shouldProceed: () -> Bool, redactTitles: Bool = false,
                           chromePresentation: Bool = false, chromeProfilesEnabled: Bool = false)
        -> (rows: [SpatialDockWindowChoice], partial: Bool, retainedAX: Set<Int>?, axPresentation: [Int: SpatialDockWindowChoice]) {
        guard shouldProceed(), ProcessInfo.processInfo.systemUptime < deadline,
              let inventory = windowInventory(pid: pid, redactTitles: redactTitles) else { return ([], true, nil, [:]) }
        let records = inventory.records
        let known = Set(existing.map { $0.window.id }.filter { $0 != 0 })
        let missing = inventory.candidateIDs.subtracting(known)
        // Even with a complete AX window set, an opt-in Chrome label
        // needs a unique native title to establish the suffix's provenance.
        guard !missing.isEmpty || (chromePresentation && chromeProfilesEnabled) else { return ([], false, nil, [:]) }
        // Native NSWindow menu actions are authoritative even when CGWindowName
        // is unavailable. Never restrict enumeration to named CG surfaces.
        guard let entries = entries(pid: pid, deadline: deadline, shouldProceed: shouldProceed) else {
            return ([], !missing.isEmpty, nil, [:])
        }
        let menuTitles = entries.map(\.title)
        let profileMatches = chromePresentation ? SpatialDockChromeProfile.matches(axTitles: existing.map(\.title), menuTitles: menuTitles, includeLabel: chromeProfilesEnabled) : [:]
        let showProfiles = chromePresentation && chromeProfilesEnabled
        let titleCounts = Dictionary(grouping: menuTitles.indices, by: { menuTitles[$0] })
        func proof(_ index: Int) -> Reference? {
            guard showProfiles, titleCounts[menuTitles[index]]?.count == 1 else { return nil }
            return Reference(entry: entries[index], candidateIDs: inventory.candidateIDs)
        }
        let byMenu = Dictionary(uniqueKeysWithValues: profileMatches.values.map { ($0.menuIndex, $0) })
        var axPresentation: [Int: SpatialDockWindowChoice] = [:]
        for (index, match) in profileMatches {
            axPresentation[index] = existing[index].withProfilePresentation(title: match.title,
                label: showProfiles ? match.label : nil, reference: match.label != nil ? proof(match.menuIndex) : nil)
        }
        let matches = uniqueMatches(records: records, menuTitles: menuTitles)
        let mappedAX = Set(existing.indices.filter { matches[existing[$0].window.id] != nil })
        let retained = retainedAXIndices(menuTitles: menuTitles,
            axTitles: existing.indices.map { axPresentation[$0]?.displayTitle ?? existing[$0].title },
            namedCGCount: records.count, exactMappedAXIndices: mappedAX)
        let represented = existing.indices.filter { retained?.contains($0) != false }.map { axPresentation[$0] ?? existing[$0] }
        let hasAXSelection = represented.contains(where: \.isFocused)
        let selectedMenu = entries.indices.filter { entries[$0].selected }
        var rows: [SpatialDockWindowChoice] = []
        var usedMenuIndices = Set<Int>()
        for record in records {
            guard shouldProceed(), ProcessInfo.processInfo.systemUptime < deadline else { return (rows, true, retained, axPresentation) }
            guard let menuIndex = matches[record.window.id] else { continue }
            usedMenuIndices.insert(menuIndex)
            guard !known.contains(record.window.id),
                  let spaces = SpatialDockSpaceScope.spaces(for: [record.window.id]), !spaces.isEmpty,
                  !represented.contains(where: { $0.window.id == 0 && $0.displayTitle == record.title }) else { continue }
            rows.append(.init(window: record.window, title: record.title, nativeMenuOnly: true,
                              profileName: showProfiles ? byMenu[menuIndex]?.label : nil, profileReference: byMenu[menuIndex] == nil || byMenu[menuIndex]?.label != nil ? proof(menuIndex) : nil))
        }
        // The redacted path never fabricates a CG ID or permits a drag. The
        // user's explicit click is the same action as choosing that exact
        // item in the app's native Window menu. Revalidate reference and
        // whole candidate inventory before sending a single AXPress.
        let unmapped = unmappedIndices(menuTitles: menuTitles, axTitles: represented.map(\.displayTitle),
                                      knownCGTitles: records.map(\.title), matchedMenuIndices: usedMenuIndices)
        for i in unmapped {
            guard shouldProceed(), ProcessInfo.processInfo.systemUptime < deadline else { return (rows, true, retained, axPresentation) }
            let ref = Reference(entry: entries[i], candidateIDs: inventory.candidateIDs)
            rows.append(.init(window: .init(id: 0, pid: pid, bounds: .zero), title: entries[i].title,
                              isFocused: !hasAXSelection && selectedMenu == [i], nativeMenuOnly: true, nativeMenuReference: ref,
                              profileName: showProfiles ? byMenu[i]?.label : nil, profileReference: showProfiles && (byMenu[i] == nil || byMenu[i]?.label != nil) ? ref : nil))
        }
        let suspectMissing = represented.count + rows.count < 2 && existing.count + missing.count >= 2 &&
            missing.contains {
                guard shouldProceed(), ProcessInfo.processInfo.systemUptime < deadline else { return true }
                return !(SpatialDockSpaceScope.spaces(for: [$0]) ?? []).isEmpty
            }
        return (rows, suspectMissing, retained, axPresentation)
    }

    /// Explicit user selection only. Reacquire the exact current menu action,
    /// verify the process, title, ID and positive membership again, and send
    /// exactly one AXPress. Never activate an arbitrary sibling as a fallback.
    static func activate(window: SpatialDockWindow, title: String, expected: SpatialDockProcessIdentity,
                         reference: Reference? = nil, shouldProceed: () -> Bool) -> Bool {
        if window.id == 0, let reference {
            return activateUnmapped(window: window, title: title, expected: expected, reference: reference, shouldProceed: shouldProceed)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.60
        guard window.id != 0, shouldProceed(),
              let running = NSRunningApplication(processIdentifier: window.pid),
              SpatialDockProcessIdentity.read(running) == expected,
              let records = inventory(pid: window.pid),
              records.contains(where: { $0.window.id == window.id && $0.title == title }),
              let entries = entries(pid: window.pid, titles: [title], deadline: deadline, shouldProceed: shouldProceed),
              let index = uniqueMatches(records: records, menuTitles: entries.map(\.title))[window.id],
              let spaces = SpatialDockSpaceScope.spaces(for: [window.id]), !spaces.isEmpty,
              window.scopeSpaceID == nil || spaces == Set([window.scopeSpaceID!]) else { return false }
        let item = entries[index].handle
        guard (read(item, kAXEnabledAttribute, deadline: deadline, shouldProceed: shouldProceed) as? NSNumber)?.boolValue == true,
              read(item, kAXIdentifierAttribute, deadline: deadline, shouldProceed: shouldProceed) as? String == "makeKeyAndOrderFront:",
              read(item, kAXTitleAttribute, deadline: deadline, shouldProceed: shouldProceed) as? String == title,
              // Recheck after the menu IPC: closing/replacing a window or
              // changing its title cannot authorize pressing another row.
              let latest = inventory(pid: window.pid),
              uniqueMatches(records: latest, menuTitles: [title])[window.id] != nil,
              SpatialDockSpaceScope.spaces(for: [window.id]) == spaces,
              SpatialDockProcessIdentity.read(running) == expected,
              prepare(item, deadline: deadline, shouldProceed: shouldProceed),
              AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { return false }
        // NSWindow's native menu action can select a key window while its app
        // remains behind the current app. Activate only after readback proves
        // that this exact ID is key/main; never activate an arbitrary sibling.
        // A legitimate Space change may itself invalidate the original rail.
        let confirmUntil = ProcessInfo.processInfo.systemUptime + 0.85
        let app = DockWindowActionExecutor.makeAXApp(window.pid)
        func id(_ attribute: String) -> CGWindowID? {
            guard let raw = read(app, attribute, deadline: confirmUntil, shouldProceed: { true }),
                  CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            return SpatialDockAXWindowID.read(raw as! AXUIElement)
        }
        var activated = false
        repeat {
            guard SpatialDockProcessIdentity.read(running) == expected else { return false }
            let focused = id(kAXFocusedWindowAttribute)
            let active = NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid
            if focused == window.id && active { return true }
            if !activated, !active, shouldProceed(), focused == window.id || (focused == nil && id(kAXMainWindowAttribute) == window.id) {
                activated = true
                _ = running.activate(options: [])
            }
            usleep(25_000)
        } while ProcessInfo.processInfo.systemUptime < confirmUntil
        return false
    }

    private static func activateUnmapped(window: SpatialDockWindow, title: String, expected: SpatialDockProcessIdentity,
                                         reference: Reference, shouldProceed: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65
        func fail(_ stage: String) -> Bool {
            DebugLog.info("SpatialDock", "nativeMenuActionUnavailable pid=\(window.pid) stage=\(stage)")
            if ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_ACTION_FIXTURE_PID"] != nil {
                print("NATIVE_MENU_ACTION_UNAVAILABLE stage=\(stage)")
            }
            return false
        }
        guard window.id == 0, window.scopeSpaceID == nil, title == reference.entry.title, shouldProceed(),
              let running = NSRunningApplication(processIdentifier: window.pid),
              SpatialDockProcessIdentity.read(running) == expected else { return fail("identityOrCancellation") }
        guard let before = windowInventory(pid: window.pid),
              !reference.candidateIDs.isEmpty, before.candidateIDs == reference.candidateIDs else { return fail("inventoryChanged") }
        func exactCurrentMenuReference() -> Entry? {
            guard let current = entries(pid: window.pid, titles: [title], deadline: deadline, shouldProceed: shouldProceed),
                  current.count == 1, CFEqual(current[0].handle, reference.entry.handle) else { return nil }
            return current[0]
        }
        // An incomplete native menu IPC can be transient. Retry the read
        // once, never retry AXPress or replace a stale item by its title.
        let current = exactCurrentMenuReference() ?? (shouldProceed() &&
            ProcessInfo.processInfo.systemUptime < deadline ? exactCurrentMenuReference() : nil)
        guard let current else { return fail("menuReferenceChanged") }
        let item = current.handle
        var owner: pid_t = 0
        guard AXUIElementGetPid(item, &owner) == .success, owner == window.pid,
              (read(item, kAXEnabledAttribute, deadline: deadline, shouldProceed: shouldProceed) as? NSNumber)?.boolValue == true,
              read(item, kAXTitleAttribute, deadline: deadline, shouldProceed: shouldProceed) as? String == title,
              read(item, kAXIdentifierAttribute, deadline: deadline, shouldProceed: shouldProceed) as? String == "makeKeyAndOrderFront:" else { return fail("menuActionInvalid") }
        guard windowInventory(pid: window.pid)?.candidateIDs == reference.candidateIDs,
              SpatialDockProcessIdentity.read(running) == expected,
              prepare(item, deadline: deadline, shouldProceed: shouldProceed) else { return fail("finalRevalidation") }
        guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { return fail("menuPressFailed") }
        // The exact native menu action has been delivered. A new focused
        // CG ID may be exposed after the Space change; use the title only for
        // confirmation of this already-verified unique native action.
        let until = ProcessInfo.processInfo.systemUptime + 0.85
        let app = DockWindowActionExecutor.makeAXApp(window.pid)
        func focusedTitle(_ attribute: String) -> String? {
            guard let value = read(app, attribute, deadline: until, shouldProceed: { true }),
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            let target = value as! AXUIElement
            return read(target, kAXTitleAttribute, deadline: until, shouldProceed: { true }) as? String
        }
        func nativeSelected() -> Bool {
            // The retained native action is the exact evidence when AX uses
            // a different title for the selected document/profile.
            read(item, kAXTitleAttribute, deadline: until, shouldProceed: { true }) as? String == title &&
                read(item, "AXMenuItemMarkChar", deadline: until, shouldProceed: { true }) as? String == "✓"
        }
        var activated = false
        repeat {
            guard SpatialDockProcessIdentity.read(running) == expected else { return false }
            let focused = focusedTitle(kAXFocusedWindowAttribute)
            let active = NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid
            let selected = focused == title || nativeSelected()
            if selected && active { return true }
            if !activated, !active, shouldProceed(),
               selected || (focused == nil && focusedTitle(kAXMainWindowAttribute) == title) {
                activated = true
                _ = running.activate(options: [])
            }
            usleep(25_000)
        } while ProcessInfo.processInfo.systemUptime < until
        return fail("selectionNotConfirmed")
    }

}

//
//  MenuBarLayoutModel.swift
//  Orbit
//
//  A single source of truth for the menu bar layout. Sections are derived
//  from the real divider-window positions, not from `isOnScreen`: hidden
//  items are intentionally off-screen, and both hidden sections would be
//  indistinguishable if visibility were used as the section identity.
//

import ApplicationServices
import AppKit

@MainActor
final class MenuBarLayoutModel {
    enum RefreshIssue: Equatable {
        case missingHiddenDivider
        case noItemsFound
        case needsAccessibility

        var message: String {
            switch self {
            case .missingHiddenDivider:
                "菜单栏分隔项尚未就绪。已列出当前能读到的图标；隐藏分区要等分隔项挂上才能拖放。"
            case .noItemsFound:
                "未读取到任何菜单栏项。请点刷新重试；若始终为空，请检查“屏幕录制”权限"
            case .needsAccessibility:
                "当前系统把菜单栏图标托管在控制中心。请开启「辅助功能」权限后刷新，才能列出其他 App 的图标"
            }
        }
    }

    private(set) var itemsBySection: [MenuBarSection.Name: [MenuBarItem]] = [:]
    private(set) var controlItemsBySection: [MenuBarSection.Name: MenuBarItem] = [:]
    private(set) var allItems: [MenuBarItem] = []
    private(set) var refreshIssue: RefreshIssue?
    private(set) var revision = 0

    /// Compact, human-readable record of what the last refresh actually saw.
    /// Rendered as small print in the layout editor: when the bars are empty,
    /// this is the difference between "your permission is missing" and "the
    /// divider window never reached the Window Server".
    private(set) var diagnosticSummary = ""
    private var lastMembership: [[CGWindowID]] = []
    private var lastIssue: RefreshIssue?

    func items(in section: MenuBarSection.Name) -> [MenuBarItem] {
        itemsBySection[section, default: []]
    }

    func section(containing item: MenuBarItem) -> MenuBarSection.Name? {
        MenuBarSection.Name.allCases.first { section in
            items(in: section).contains { $0.windowID == item.windowID }
        }
    }

    /// Returns the real Window Server item that delimits a section. On macOS
    /// 26 this is not necessarily the same window as the `NSStatusItem`
    /// backing window because Control Center reparents menu bar items.
    func controlItem(for section: MenuBarSection.Name) -> MenuBarItem? {
        controlItemsBySection[section]
    }

    func reset() {
        itemsBySection.removeAll()
        controlItemsBySection.removeAll()
        allItems.removeAll()
        refreshIssue = nil
        diagnosticSummary = ""
        lastMembership = []
        lastIssue = nil
        revision += 1
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
    }

    /// Rebuilds the layout from the two divider windows. The Window Server
    /// reports menu bar frames in left-to-right order even when a divider has
    /// expanded and pushed its section far off-screen, so the boundaries stay
    /// authoritative in both collapsed and expanded states.
    func refresh(
        sections: [MenuBarSection],
        on displayID: CGDirectDisplayID?
    ) {
        guard let hiddenSection = sections.first(where: { $0.name == .hidden }) else {
            refreshIssue = .missingHiddenDivider
            revision += 1
            return
        }

        // 展开后的分隔项在屏幕外，不能按 activeSpace / onScreen 过滤，
        // 否则 HItem 会从列表里消失，拖到「隐藏」就没有落点。
        let queriedItems = MenuBarItem.getMenuBarItems(
            onScreenOnly: false,
            activeSpaceOnly: false
        )
        let targetDisplayBounds = displayID.map(CGDisplayBounds)

        func resolvedControlItem(_ control: ControlItem) -> MenuBarItem? {
            control.resolvedMenuBarItem(
                from: queriedItems,
                on: targetDisplayBounds
            )
        }

        diagnosticSummary = [
            "读到菜单栏窗口 \(queriedItems.count) 个",
            "显示器 \(NSScreen.screens.count) 块",
            hiddenSection.controlItem.diagnosticSummary,
            PermissionManager.isGranted(.accessibility) ? "辅助功能=已授权" : "辅助功能=未授权",
        ].joined(separator: "；")

        let currentPID = ProcessInfo.processInfo.processIdentifier
        func compactCandidates(menuBarY: CGFloat?, visibleControl: MenuBarItem?) -> [MenuBarItem] {
            uniqued(
                queriedItems.filter { item in
                    if let menuBarY {
                        return abs(item.frame.minY - menuBarY) <= 8
                    }
                    return true
                }
                .filter(\.isCompactStatusItem)
                .filter(\.canBeHidden)
                .filter { item in
                    item.window.ownerPID != currentPID
                        || item.windowID == visibleControl?.windowID
                },
                preferring: targetDisplayBounds
            )
        }

        guard let hiddenDivider = resolvedControlItem(hiddenSection.controlItem) else {
            // 分隔项窗口号经常是 0（控制中心托管），但不能因此把已经读到
            // 的 extras 图标全部丢掉，否则布局永远空着、用户没法管理。
            let visibleControl = sections.first(where: { $0.name == .visible })
                .flatMap { resolvedControlItem($0.controlItem) }
            let candidates = compactCandidates(menuBarY: nil, visibleControl: visibleControl)
            if candidates.isEmpty {
                publish(
                    itemsBySection: [:],
                    controlItems: [:],
                    allItems: [],
                    issue: PermissionManager.isGranted(.accessibility) ? .missingHiddenDivider : .needsAccessibility
                )
                return
            }
            // Ice 在找不到分隔项时也不会把屏外图标算进「可见」。
            // 展开隐藏后，被推出去的项 maxX 会落到当前屏左缘之外。
            let displayBounds = targetDisplayBounds
                ?? NSScreen.menuBarScreenContainingMouse().map { CGDisplayBounds($0.displayID) }
                ?? CGDisplayBounds(CGMainDisplayID())
            var visible: [MenuBarItem] = []
            var hidden: [MenuBarItem] = []
            for item in candidates {
                if item.frame.maxX < displayBounds.minX + 8 {
                    hidden.append(item)
                } else {
                    visible.append(item)
                }
            }
            let rowY = (visible.first ?? hidden.first)?.frame.minY ?? displayBounds.minY
            let maxX = visible.map(\.frame.minX).min()
                ?? hidden.map(\.frame.maxX).max()
                ?? displayBounds.midX
            let expanded = ControlItem.Lengths.expanded
            let syntheticDivider = MenuBarItem.synthetic(
                windowID: ControlItem.Identifier.hidden.stableWindowID,
                frame: CGRect(
                    x: maxX - expanded,
                    y: rowY,
                    width: expanded,
                    height: 24
                ),
                title: ControlItem.Identifier.hidden.rawValue,
                ownerPID: currentPID
            )
            publish(
                itemsBySection: [
                    .visible: visible,
                    .hidden: hidden,
                ],
                controlItems: [
                    .visible: visibleControl,
                    .hidden: syntheticDivider,
                ].compactMapValues { $0 },
                allItems: visible + hidden,
                issue: .missingHiddenDivider
            )
            MenuBarItemNaming.refreshAccessibilityTitles()
            return
        }

        let visibleSection = sections.first(where: { $0.name == .visible })
        let visibleControlItem = visibleSection.flatMap {
            resolvedControlItem($0.controlItem)
        }

        let alwaysHiddenControlItem: MenuBarItem? = if
            MenuBarSettings.enableAlwaysHidden,
            let section = sections.first(where: { $0.name == .alwaysHidden }),
            section.controlItem.isAddedToMenuBar
        {
            resolvedControlItem(section.controlItem)
        } else {
            nil
        }

        let dividerWindowIDs = Set([
            hiddenDivider.windowID,
            alwaysHiddenControlItem?.windowID,
        ].compactMap { $0 })
        let dividerTitles = Set([
            ControlItem.Identifier.hidden.rawValue,
            ControlItem.Identifier.alwaysHidden.rawValue,
        ])
        let menuBarY = hiddenDivider.frame.minY
        // 用右边缘锚点（maxX - 4）确定分隔项所在显示器，避免展开态超宽分隔项的 midX 漂移到左侧副屏
        let dividerAnchor = CGPoint(x: max(hiddenDivider.frame.minX, hiddenDivider.frame.maxX - 4), y: hiddenDivider.frame.midY)
        let dividerDisplayID = MenuBarGeometry.screen(containingPoint: dividerAnchor)?.displayID
            ?? visibleControlItem.flatMap { MenuBarGeometry.displayID(containing: $0.frame) }
            ?? MenuBarGeometry.displayID(containing: hiddenDivider.frame)
            ?? displayID
            ?? CGMainDisplayID()
        let dividerBounds = CGDisplayBounds(dividerDisplayID)
        let otherDisplayBounds = NSScreen.screens
            .filter { $0.displayID != dividerDisplayID }
            .map { CGDisplayBounds($0.displayID) }

        let rawCandidates = queriedItems.filter { item in
            // 排除右侧其他显示器上的图标
            if item.frame.minX >= dividerBounds.maxX - 2 { return false }
            let onSameDisplay = item.frame.intersects(dividerBounds)
            if onSameDisplay {
                return abs(item.frame.minY - menuBarY) <= 14
            }
            // 被展开分隔项推到左侧屏外的隐藏项：必须位于当前分隔项左侧，
            // 且若正好落在左侧副屏范围内，仅在它位于 hiddenDivider 左侧（而非副屏右上角自己的可见区）时纳入。
            let pushedLeftOfDivider = item.frame.maxX <= hiddenDivider.frame.minX + 16
            guard pushedLeftOfDivider else { return false }
            // 若该项位于另一块左侧副屏的可见菜单栏右半区，很可能是副屏自身图标而非主屏推过去的隐藏项
            let isOnOtherScreen = otherDisplayBounds.contains { $0.intersects(item.frame) }
            if isOnOtherScreen && item.frame.maxX > dividerBounds.minX - 40 {
                return false
            }
            return abs(item.frame.minY - menuBarY) <= 24
        }
        .filter {
            !dividerWindowIDs.contains($0.windowID)
                && !dividerTitles.contains($0.title ?? "")
        }
        .filter { item in
            // Match Ice's behavior: Orbit's visible control icon participates
            // in layout, while its internal status items do not.
            item.window.ownerPID != currentPID
                || item.windowID == visibleControlItem?.windowID
        }
        .filter(\.isCompactStatusItem)
        .filter(\.canBeHidden)

        let candidates = uniqued(rawCandidates, preferring: dividerBounds)

        var next: [MenuBarSection.Name: [MenuBarItem]] = [:]
        for item in candidates {
            if item.frame.minX >= hiddenDivider.frame.maxX {
                next[.visible, default: []].append(item)
            } else if let alwaysHiddenControlItem {
                if item.frame.maxX <= alwaysHiddenControlItem.frame.minX {
                    next[.alwaysHidden, default: []].append(item)
                } else if
                    item.frame.maxX <= hiddenDivider.frame.minX,
                    item.frame.minX >= alwaysHiddenControlItem.frame.maxX
                {
                    next[.hidden, default: []].append(item)
                }
            } else if item.frame.maxX <= hiddenDivider.frame.minX {
                next[.hidden, default: []].append(item)
            }
        }

        if candidates.isEmpty {
            publish(
                itemsBySection: [:],
                controlItems: [:],
                allItems: [],
                issue: PermissionManager.isGranted(.accessibility) ? .noItemsFound : .needsAccessibility
            )
            return
        }

        // 分隔项坐标对不上 extras 时，左右切分会把所有图标丢掉。
        // 先全部放进可见区，至少还能看见、能拖。
        if next.values.allSatisfy(\.isEmpty) {
            next[.visible] = candidates
        }

        publish(
            itemsBySection: next,
            controlItems: [
                .visible: visibleControlItem,
                .hidden: hiddenDivider,
                .alwaysHidden: alwaysHiddenControlItem,
            ].compactMapValues { $0 },
            allItems: MenuBarSection.Name.allCases.flatMap { next[$0, default: []] },
            issue: nil
        )
        MenuBarItemNaming.refreshAccessibilityTitles()
    }

    /// Ice 的布局条只在项身份变化时重排。心跳刷新如果每次都 bump revision，
    /// SwiftUI 会重建滚动位置，用户滑到前面又被弹回末尾。
    private func publish(
        itemsBySection next: [MenuBarSection.Name: [MenuBarItem]],
        controlItems: [MenuBarSection.Name: MenuBarItem],
        allItems nextAll: [MenuBarItem],
        issue: RefreshIssue?
    ) {
        itemsBySection = next
        controlItemsBySection = controlItems
        allItems = nextAll
        refreshIssue = issue

        let membership = MenuBarSection.Name.allCases.map {
            next[$0, default: []].map(\.windowID)
        }
        guard membership != lastMembership || issue != lastIssue else { return }
        lastMembership = membership
        lastIssue = issue
        revision += 1
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
    }

    /// 多屏时同一图标会各出现一次。优先保留分隔项所在屏上的那份。
    private func uniqued(
        _ items: [MenuBarItem],
        preferring displayBounds: CGRect?
    ) -> [MenuBarItem] {
        let sorted = items.sorted { a, b in
            let aOn = displayBounds?.intersects(a.frame) ?? false
            let bOn = displayBounds?.intersects(b.frame) ?? false
            if aOn != bOn { return aOn && !bOn }
            return a.frame.minX < b.frame.minX
        }
        var seen = Set<String>()
        var unique: [MenuBarItem] = []
        unique.reserveCapacity(sorted.count)
        for item in sorted where seen.insert(item.identityKey).inserted {
            unique.append(item)
        }
        return unique.sorted { $0.frame.minX < $1.frame.minX }
    }
}

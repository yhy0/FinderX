//
//  MenuBarLayoutModel.swift
//  FinderX
//
//  菜单栏分区布局的单一事实源。
//  严格区分分隔项的「隐藏工作态（width = 10000）」与「收起展示态（width ≈ 20）」：
//  - 隐藏工作态下，macOS 26+ MenuBarAgent 会将 HItem 锚定在溢出点且上报 width = 10000（maxX 远超屏幕右缘），
//    此时绝不能用 `midX >= hiddenDivider.maxX` 切分（否则会把所有在屏显示的图标反判进隐藏区！），
//    而应将在任意真实显示器菜单栏内可见的项归入「始终显示」，被挤入折叠/屏外的项归入「隐藏区」。
//  - 收起展示态下，HItem 为 ~20pt 真实小图标，严格按其真实 X 中心切分左右分区并记忆顺序。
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
                "菜单栏分隔项正在初始化，请稍候或点击刷新重试。"
            case .noItemsFound:
                "未读取到任何菜单栏项。请点击刷新重试，并检查「辅助功能」权限。"
            case .needsAccessibility:
                "当前系统由菜单栏服务托管图标，请先开启「辅助功能」权限，才能完整列出与拖拽整理菜单栏图标。"
            }
        }
    }

    private(set) var itemsBySection: [MenuBarSection.Name: [MenuBarItem]] = [:]
    private(set) var controlItemsBySection: [MenuBarSection.Name: MenuBarItem] = [:]
    private(set) var allItems: [MenuBarItem] = []
    private(set) var refreshIssue: RefreshIssue?
    private(set) var revision = 0

    private(set) var diagnosticSummary = ""
    private var lastMembership: [[String]] = []
    private var lastIssue: RefreshIssue?

    private var knownSectionByIdentity: [String: MenuBarSection.Name] = [:]
    private var knownOrderByIdentity: [String: Int] = [:]

    func items(in section: MenuBarSection.Name) -> [MenuBarItem] {
        itemsBySection[section, default: []]
    }

    func section(containing item: MenuBarItem) -> MenuBarSection.Name? {
        let key = item.identityKey
        return MenuBarSection.Name.allCases.first { section in
            items(in: section).contains { $0.windowID == item.windowID || $0.identityKey == key }
        }
    }

    func controlItem(for section: MenuBarSection.Name) -> MenuBarItem? {
        controlItemsBySection[section]
    }

    func recordMovedItem(_ item: MenuBarItem, to section: MenuBarSection.Name) {
        knownSectionByIdentity[item.identityKey] = section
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

    func refresh(
        sections: [MenuBarSection],
        on displayID: CGDirectDisplayID?
    ) {
        guard let hiddenSection = sections.first(where: { $0.name == .hidden }) else {
            refreshIssue = .missingHiddenDivider
            revision += 1
            return
        }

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
            "读到菜单栏项 \(queriedItems.count) 个",
            "显示器 \(NSScreen.screens.count) 块",
            hiddenSection.controlItem.diagnosticSummary,
            PermissionManager.isGranted(.accessibility) ? "辅助功能=已授权" : "辅助功能=未授权",
        ].joined(separator: "；")

        let dividerTitles: Set<String> = [
            ControlItem.Identifier.hidden.rawValue,
            ControlItem.Identifier.alwaysHidden.rawValue,
        ]
        let dividerStableIDs: Set<CGWindowID> = [
            ControlItem.Identifier.hidden.stableWindowID,
            ControlItem.Identifier.alwaysHidden.stableWindowID,
        ]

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

        let resolvedHiddenDivider = resolvedControlItem(hiddenSection.controlItem)
        let allDividerIDs = dividerStableIDs.union(
            [
                resolvedHiddenDivider?.windowID,
                alwaysHiddenControlItem?.windowID,
            ].compactMap { $0 }
        )

        // 构建所有真实显示器的 CG 边界与顶部菜单栏带（支持左副屏负 X 坐标、上下排多屏等任意拓扑）
        let allDisplayBands: [(displayID: CGDirectDisplayID, bounds: CGRect, barMaxY: CGFloat)] = NSScreen.screens.map { screen in
            let b = CGDisplayBounds(screen.displayID)
            return (screen.displayID, b, b.minY + max(screen.menuBarHeight, 38) + 14)
        }

        func isVisibleOnAnyScreenMenuBar(_ item: MenuBarItem) -> Bool {
            guard !item.isOccluded else { return false }
            let center = CGPoint(x: item.frame.midX, y: item.frame.midY)
            return allDisplayBands.contains { band in
                band.bounds.insetBy(dx: -2, dy: -8).contains(center)
                    && item.frame.minY >= band.bounds.minY - 12
                    && item.frame.minY <= band.barMaxY
            }
        }

        func isPlausibleMenuBarCandidate(_ item: MenuBarItem) -> Bool {
            if item.isOccluded { return true }
            return allDisplayBands.contains { band in
                item.frame.minY >= band.bounds.minY - 14 && item.frame.minY <= band.barMaxY
            }
        }

        let rawFiltered = queriedItems
            .filter(isPlausibleMenuBarCandidate)
            .filter { !allDividerIDs.contains($0.windowID) && !dividerTitles.contains($0.title ?? "") }
            .filter(\.isCompactStatusItem)
            .filter(\.canBeHidden)

        // 自动探测当前上报最多可见图标的那块活跃菜单栏屏幕作为首选去重参考屏（解决左副屏负坐标被主屏 0 误杀问题）
        let activeItemsScreenBounds: CGRect = {
            if let targetDisplayBounds { return targetDisplayBounds }
            if let visCtrl = visibleControlItem, isVisibleOnAnyScreenMenuBar(visCtrl),
               let band = allDisplayBands.first(where: { $0.bounds.insetBy(dx: -2, dy: -8).contains(CGPoint(x: visCtrl.frame.midX, y: visCtrl.frame.midY)) })
            {
                return band.bounds
            }
            var bestBounds: CGRect?
            var bestCount = 0
            for band in allDisplayBands {
                let count = rawFiltered.filter {
                    !$0.isOccluded && band.bounds.insetBy(dx: -2, dy: -8).contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                }.count
                if count > bestCount {
                    bestCount = count
                    bestBounds = band.bounds
                }
            }
            return bestBounds ?? CGDisplayBounds(CGMainDisplayID())
        }()

        let candidates = uniqued(rawFiltered, preferring: activeItemsScreenBounds)

        if candidates.isEmpty {
            publish(
                itemsBySection: [:],
                controlItems: [
                    .visible: visibleControlItem,
                    .hidden: resolvedHiddenDivider,
                    .alwaysHidden: alwaysHiddenControlItem,
                ].compactMapValues { $0 },
                allItems: [],
                issue: PermissionManager.isGranted(.accessibility) ? .noItemsFound : .needsAccessibility
            )
            return
        }

        let isDividerInExpandedHideMode =
            hiddenSection.controlItem.state == .hideItems
            && !hiddenSection.controlItem.isTemporaryMoveAnchor

        // MARK: 模式 A — 隐藏区当前处于「已隐藏」状态（HItem 宽度为 10000）
        // 在此状态下：屏幕上可见显示的图标就是「始终显示」，被折叠遮挡或推出屏幕左缘之外的图标就是「隐藏区」！
        if isDividerInExpandedHideMode || resolvedHiddenDivider == nil || resolvedHiddenDivider?.isOccluded == true {
            // 检查是否为旧版 macOS CGS 向左展开（此时 HItem 的 maxX 精确落在 activeItemsScreenBounds 内部）
            let legacyRightEdgeX: CGFloat? = {
                guard let div = resolvedHiddenDivider,
                      !div.isOccluded,
                      div.frame.maxX > activeItemsScreenBounds.minX + 16,
                      div.frame.maxX < activeItemsScreenBounds.maxX - 8
                else {
                    return nil
                }
                return div.frame.maxX
            }()

            var next: [MenuBarSection.Name: [MenuBarItem]] = [:]
            for item in candidates {
                let onScreenVisible = isVisibleOnAnyScreenMenuBar(item)
                let isInVisibleSection: Bool
                if !onScreenVisible {
                    isInVisibleSection = false
                } else if let legacyEdge = legacyRightEdgeX {
                    isInVisibleSection = item.frame.midX >= legacyEdge - 2
                } else {
                    // macOS 26+ 下，HItem 右侧的图标留在屏幕菜单栏可见，HItem 左侧的图标全部进入溢出隐藏
                    isInVisibleSection = true
                }

                if isInVisibleSection {
                    next[.visible, default: []].append(item)
                    knownSectionByIdentity[item.identityKey] = .visible
                } else if MenuBarSettings.enableAlwaysHidden,
                          knownSectionByIdentity[item.identityKey] == .alwaysHidden
                {
                    next[.alwaysHidden, default: []].append(item)
                } else {
                    next[.hidden, default: []].append(item)
                }
            }

            next[.visible] = (next[.visible] ?? []).sorted { $0.frame.minX < $1.frame.minX }
            next[.hidden] = sortHiddenItems(next[.hidden] ?? [])
            if MenuBarSettings.enableAlwaysHidden {
                next[.alwaysHidden] = sortHiddenItems(next[.alwaysHidden] ?? [])
            }

            let rowY = next[.visible]?.first?.frame.minY ?? activeItemsScreenBounds.minY
            let visibleLeftX = next[.visible]?.first?.frame.minX ?? (activeItemsScreenBounds.maxX - 32)
            let effectiveHiddenDivider = resolvedHiddenDivider ?? MenuBarItem.synthetic(
                windowID: ControlItem.Identifier.hidden.stableWindowID,
                frame: CGRect(
                    x: visibleLeftX - ControlItem.Lengths.expanded,
                    y: rowY,
                    width: ControlItem.Lengths.expanded,
                    height: 24
                ),
                title: ControlItem.Identifier.hidden.rawValue,
                ownerPID: ProcessInfo.processInfo.processIdentifier,
                isOnScreen: false,
                isOccluded: true
            )

            publish(
                itemsBySection: next,
                controlItems: [
                    .visible: visibleControlItem,
                    .hidden: effectiveHiddenDivider,
                    .alwaysHidden: alwaysHiddenControlItem,
                ].compactMapValues { $0 },
                allItems: MenuBarSection.Name.allCases.flatMap { next[$0, default: []] },
                issue: resolvedHiddenDivider == nil && !PermissionManager.isGranted(.accessibility) ? .needsAccessibility : nil
            )
            MenuBarItemNaming.refreshAccessibilityTitles()
            return
        }

        // MARK: 模式 B — 隐藏区当前处于「收起展示」或「临时拖拽锚点」状态（HItem 为 ~20pt 真实窄分隔符）
        guard let hiddenDivider = resolvedHiddenDivider else { return }

        var next: [MenuBarSection.Name: [MenuBarItem]] = [:]
        var nonOccludedOrdered: [MenuBarItem] = []

        for item in candidates {
            if !isVisibleOnAnyScreenMenuBar(item) {
                if MenuBarSettings.enableAlwaysHidden,
                   knownSectionByIdentity[item.identityKey] == .alwaysHidden
                {
                    next[.alwaysHidden, default: []].append(item)
                } else {
                    next[.hidden, default: []].append(item)
                }
                continue
            }

            nonOccludedOrdered.append(item)

            if item.frame.midX > hiddenDivider.frame.midX {
                next[.visible, default: []].append(item)
                knownSectionByIdentity[item.identityKey] = .visible
            } else if let alwaysHiddenControlItem, !alwaysHiddenControlItem.isOccluded {
                if item.frame.midX < alwaysHiddenControlItem.frame.midX {
                    next[.alwaysHidden, default: []].append(item)
                    knownSectionByIdentity[item.identityKey] = .alwaysHidden
                } else {
                    next[.hidden, default: []].append(item)
                    knownSectionByIdentity[item.identityKey] = .hidden
                }
            } else {
                next[.hidden, default: []].append(item)
                knownSectionByIdentity[item.identityKey] = .hidden
            }
        }

        let sortedReal = nonOccludedOrdered.sorted { $0.frame.minX < $1.frame.minX }
        for (idx, realItem) in sortedReal.enumerated() {
            knownOrderByIdentity[realItem.identityKey] = idx
        }

        next[.visible] = (next[.visible] ?? []).sorted { $0.frame.minX < $1.frame.minX }
        next[.hidden] = sortHiddenItems(next[.hidden] ?? [])
        if MenuBarSettings.enableAlwaysHidden {
            next[.alwaysHidden] = sortHiddenItems(next[.alwaysHidden] ?? [])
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

    private func sortHiddenItems(_ items: [MenuBarItem]) -> [MenuBarItem] {
        items.enumerated().sorted { lhs, rhs in
            let a = lhs.element
            let b = rhs.element
            if !a.isOccluded && !b.isOccluded {
                return a.frame.minX < b.frame.minX
            }
            let orderA = knownOrderByIdentity[a.identityKey] ?? (10_000 + lhs.offset)
            let orderB = knownOrderByIdentity[b.identityKey] ?? (10_000 + rhs.offset)
            return orderA < orderB
        }.map(\.element)
    }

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
            next[$0, default: []].map(\.identityKey)
        }
        guard membership != lastMembership || issue != lastIssue else { return }
        lastMembership = membership
        lastIssue = issue
        revision += 1
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
    }

    private func uniqued(
        _ items: [MenuBarItem],
        preferring displayBounds: CGRect?
    ) -> [MenuBarItem] {
        let sorted = items.sorted { a, b in
            if a.isOccluded != b.isOccluded {
                return !a.isOccluded && b.isOccluded
            }
            let aOn = !a.isOccluded && (displayBounds?.insetBy(dx: -2, dy: -8).contains(CGPoint(x: a.frame.midX, y: a.frame.midY)) ?? false)
            let bOn = !b.isOccluded && (displayBounds?.insetBy(dx: -2, dy: -8).contains(CGPoint(x: b.frame.midX, y: b.frame.midY)) ?? false)
            if aOn != bOn { return aOn && !bOn }
            return a.frame.minX < b.frame.minX
        }
        var seen = Set<String>()
        var unique: [MenuBarItem] = []
        unique.reserveCapacity(sorted.count)
        for item in sorted where seen.insert(item.identityKey).inserted {
            unique.append(item)
        }
        return unique.sorted { a, b in
            if a.isOccluded != b.isOccluded {
                return a.isOccluded && !b.isOccluded
            }
            return a.frame.minX < b.frame.minX
        }
    }
}

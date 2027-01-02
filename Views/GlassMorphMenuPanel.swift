import AppKit

private enum GlassMorphMenuGeometry {
    static let menu = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.menu,
        inset: LiquidGlassTokens.Spacing.menuInset,
        contentInset: 10
    )
    static var outerRadius: CGFloat { menu.outerRadius }         // 14
    static var rowInset: CGFloat { menu.inset }                  // 6
    static var highlightRadius: CGFloat { menu.innerRadius }     // 8
    static var contentSpine: CGFloat { menu.contentSpine }       // 16
    static var rowContentInset: CGFloat { menu.contentInset }    // 10 (6 + 10 = 16 from panel edge)
    static let iconSlotWidth: CGFloat = 16
    static let iconTextGap: CGFloat = LiquidGlassTokens.Spacing.control // 8
}
import QuartzCore

/// 液态玻璃按钮展开菜单条目模型
struct GlassMorphMenuItem {
    enum Kind {
        case action(
            title: String,
            subtitle: String?,
            symbol: String?,
            image: NSImage?,
            tint: NSColor?,
            isSelected: Bool,
            isEnabled: Bool,
            handler: @MainActor () -> Void
        )
        case sectionHeader(String)
        case separator
    }

    let kind: Kind
    /// 行尾结果提示，与标题下方的 subtitle 相互独立。
    var trailingHint: String? = nil
    /// Keep hint columns aligned across selected and unselected rows.
    var reservesCheckmarkSpace: Bool = false

    static func action(
        title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        image: NSImage? = nil,
        tint: NSColor? = nil,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        trailingHint: String? = nil,
        handler: @escaping @MainActor () -> Void
    ) -> GlassMorphMenuItem {
        var item = GlassMorphMenuItem(
            kind: .action(
                title: title,
                subtitle: subtitle,
                symbol: symbol,
                image: image,
                tint: tint,
                isSelected: isSelected,
                isEnabled: isEnabled,
                handler: handler
            )
        )
        item.trailingHint = trailingHint
        return item
    }

    static func sectionHeader(_ title: String) -> GlassMorphMenuItem {
        GlassMorphMenuItem(kind: .sectionHeader(title))
    }

    static func separator() -> GlassMorphMenuItem {
        GlassMorphMenuItem(kind: .separator)
    }
}

/// 从触发按钮原地弹簧 Morph 展开的液态玻璃浮层菜单。
/// 支持鼠标悬停胶囊高亮、键盘上下/回车/Esc、点击外部平滑收回。
@MainActor
final class GlassMorphMenu: NSObject, NSWindowDelegate {
    enum Alignment {
        case leading
        case trailing
        case center
    }

    private static var activeMenu: GlassMorphMenu?
    /// 持有正在播放收起动画的菜单实例，避免在动画完成前提前释放导致面板残留在 NSApp.windows 中。
    private static var dismissingMenus: [ObjectIdentifier: GlassMorphMenu] = [:]

    static var isActive: Bool {
        activeMenu != nil
    }

    private let panel: GlassMorphMenuKeyPanel
    private let glassView: GlassSurfaceView
    private var scrollView: NSScrollView?
    private let anchorScreenRect: NSRect
    private var rowViews: [GlassMorphMenuRowView] = []
    private var highlightedIndex: Int?
    private var isDismissing = false
    private var didFinalizeDismissal = false
    private var onDismiss: (@MainActor () -> Void)?

    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    @discardableResult
    static func present(
        items: [GlassMorphMenuItem],
        from anchorView: NSView,
        preferredWidth: CGFloat = 220,
        alignment: Alignment = .leading,
        showKeyboardHints: Bool = true,
        onDismiss: (@MainActor () -> Void)? = nil
    ) -> GlassMorphMenu? {
        activeMenu?.dismiss(animated: false)

        guard let anchorWindow = anchorView.window else { return nil }
        let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
        let anchorScreenRect = anchorWindow.convertToScreen(anchorInWindow)

        let menu = GlassMorphMenu(
            items: items,
            anchorScreenRect: anchorScreenRect,
            preferredWidth: preferredWidth,
            alignment: alignment,
            showKeyboardHints: showKeyboardHints,
            onDismiss: onDismiss
        )
        activeMenu = menu
        menu.show()
        return menu
    }

    @discardableResult
    static func present(
        items: [GlassMorphMenuItem],
        anchorScreenRect: NSRect,
        preferredWidth: CGFloat = 220,
        alignment: Alignment = .leading,
        showKeyboardHints: Bool = true,
        onDismiss: (@MainActor () -> Void)? = nil
    ) -> GlassMorphMenu? {
        activeMenu?.dismiss(animated: false)
        let menu = GlassMorphMenu(
            items: items,
            anchorScreenRect: anchorScreenRect,
            preferredWidth: preferredWidth,
            alignment: alignment,
            showKeyboardHints: showKeyboardHints,
            onDismiss: onDismiss
        )
        activeMenu = menu
        menu.show()
        return menu
    }

    static func dismissActive() {
        activeMenu?.dismiss(animated: true)
    }

    private init(
        items: [GlassMorphMenuItem],
        anchorScreenRect: NSRect,
        preferredWidth: CGFloat,
        alignment: Alignment,
        showKeyboardHints: Bool = true,
        onDismiss: (@MainActor () -> Void)?
    ) {
        self.anchorScreenRect = anchorScreenRect
        self.onDismiss = onDismiss

        let paddingV: CGFloat = 7
        let rowSpacing: CGFloat = 2
        let contentHeight = Self.measureHeight(items: items, paddingV: paddingV, rowSpacing: rowSpacing)
        let maxMenuHeight = Self.maxVisibleMenuHeight(for: anchorScreenRect)
        let showsFooter = showKeyboardHints && !items.isEmpty
        let footerHeight: CGFloat = showsFooter ? GlassMorphMenuKeyboardFooter.height : 0
        let availableContentHeight = maxMenuHeight - footerHeight
        let needsScroll = contentHeight > availableContentHeight
        let menuSize = NSSize(width: preferredWidth, height: min(contentHeight, availableContentHeight) + footerHeight)
        let targetFrame = Self.computeFrame(
            size: menuSize,
            anchorScreenRect: anchorScreenRect,
            alignment: alignment
        )

        let p = GlassMorphMenuKeyPanel(
            contentRect: targetFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none

        let root = NSView(frame: NSRect(origin: .zero, size: menuSize))
        root.wantsLayer = true
        p.contentView = root

        let glass = GlassSurfaceView(
            role: .popoverCard,
            cornerRadius: GlassMorphMenuGeometry.outerRadius,
            enablesRimGlint: true,
            allowsNonKeyGlint: true
        )
        glass.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(glass)

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            glass.topAnchor.constraint(equalTo: root.topAnchor),
            glass.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        self.panel = p
        self.glassView = glass

        super.init()

        p.delegate = self
        p.onKeyCommand = { [weak self] key in
            self?.handleKeyCommand(key)
        }

        var footer: GlassMorphMenuKeyboardFooter?
        if showsFooter {
            let hasEnabledAction = items.contains { item in
                if case .action(_, _, _, _, _, _, let enabled, _) = item.kind { return enabled }
                return false
            }
            let f = GlassMorphMenuKeyboardFooter(hasEnabledAction: hasEnabledAction)
            f.translatesAutoresizingMaskIntoConstraints = false
            glass.contentContainer.addSubview(f)
            NSLayoutConstraint.activate([
                f.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor),
                f.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor),
                f.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor),
                f.heightAnchor.constraint(equalToConstant: footerHeight)
            ])
            footer = f
        }
        buildRows(items: items, in: glass.contentContainer, paddingV: paddingV, rowSpacing: rowSpacing,
                  scrollable: needsScroll, footer: footer)
    }

    #if DEBUG
    static func accessibilityFixture(items: [GlassMorphMenuItem], width: CGFloat = 220,
                                     showKeyboardHints: Bool = true) -> GlassMorphMenu {
        // Production row routing with an unpresented fixture panel; never
        // set activeMenu or install actual input monitors.
        GlassMorphMenu(items: items, anchorScreenRect: NSRect(x: 0, y: 0, width: 100, height: 30),
                       preferredWidth: width, alignment: .leading, showKeyboardHints: showKeyboardHints, onDismiss: nil)
    }
    var fixtureWindow: NSWindow { panel }
    var accessibilityFixtureRows: [GlassMorphMenuRowView] { rowViews }
    #endif

    private static func maxVisibleMenuHeight(for anchorScreenRect: NSRect) -> CGFloat {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorScreenRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleHeight = screen?.visibleFrame.height ?? 800
        return min(380, max(160, visibleHeight - 40))
    }

    private static func measureHeight(items: [GlassMorphMenuItem], paddingV: CGFloat, rowSpacing: CGFloat) -> CGFloat {
        var total = paddingV * 2
        for (idx, item) in items.enumerated() {
            switch item.kind {
            case .action(_, let subtitle, _, _, _, _, _, _):
                total += (subtitle?.isEmpty == false) ? 38 : 30
            case .sectionHeader:
                total += 22
            case .separator:
                total += 9
            }
            if idx < items.count - 1 {
                total += rowSpacing
            }
        }
        return max(44, total)
    }

    private static func computeFrame(size: NSSize, anchorScreenRect: NSRect, alignment: Alignment) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorScreenRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame.insetBy(dx: 8, dy: 8) ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x: CGFloat
        switch alignment {
        case .leading:
            x = anchorScreenRect.minX
        case .trailing:
            x = anchorScreenRect.maxX - size.width
        case .center:
            x = anchorScreenRect.midX - size.width / 2
        }
        x = max(visible.minX, min(visible.maxX - size.width, x))

        let gap: CGFloat = 6
        var y = anchorScreenRect.minY - size.height - gap
        if y < visible.minY {
            // 底部空间不足时向上优雅展开
            y = min(visible.maxY - size.height, anchorScreenRect.maxY + gap)
        }

        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func buildRows(items: [GlassMorphMenuItem], in container: NSView, paddingV: CGFloat, rowSpacing: CGFloat, scrollable: Bool, footer: NSView? = nil) {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = rowSpacing
        stack.setAccessibilityElement(true)
        stack.setAccessibilityRole(.menu)
        stack.setAccessibilityLabel(L("操作菜单", "Actions Menu"))
        stack.translatesAutoresizingMaskIntoConstraints = false

        if scrollable {
            let sv = GlassScrollView()
            sv.drawsBackground = false
            sv.hasVerticalScroller = true
            sv.hasHorizontalScroller = false
            sv.autohidesScrollers = true
            sv.scrollerStyle = .overlay
            sv.borderType = .noBorder
            sv.translatesAutoresizingMaskIntoConstraints = false

            let docView = GlassMorphFlippedView()
            docView.translatesAutoresizingMaskIntoConstraints = false
            docView.addSubview(stack)
            sv.documentView = docView
            container.addSubview(sv)
            self.scrollView = sv

            NSLayoutConstraint.activate([
                footer.map { sv.bottomAnchor.constraint(equalTo: $0.topAnchor) }
                    ?? sv.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                sv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                sv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                sv.topAnchor.constraint(equalTo: container.topAnchor),

                docView.leadingAnchor.constraint(equalTo: sv.contentView.leadingAnchor),
                docView.trailingAnchor.constraint(equalTo: sv.contentView.trailingAnchor),
                docView.topAnchor.constraint(equalTo: sv.contentView.topAnchor),

                stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: GlassMorphMenuGeometry.rowInset),
                stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -GlassMorphMenuGeometry.rowInset),
                stack.topAnchor.constraint(equalTo: docView.topAnchor, constant: paddingV),
                stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -paddingV)
            ])
        } else {
            container.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: GlassMorphMenuGeometry.rowInset),
                stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -GlassMorphMenuGeometry.rowInset),
                stack.topAnchor.constraint(equalTo: container.topAnchor, constant: paddingV),
                footer.map { stack.bottomAnchor.constraint(equalTo: $0.topAnchor, constant: -paddingV) }
                    ?? stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -paddingV)
            ])
        }

        let menuHasIcons = items.contains { item in
            if case .action(_, _, let symbol, let image, _, _, _, _) = item.kind {
                return image != nil || (symbol?.isEmpty == false)
            }
            return false
        }

        for item in items {
            switch item.kind {
            case .action(let title, let subtitle, let symbol, let image, let tint, let isSelected, let isEnabled, let handler):
                let rowIndex = rowViews.count
                let row = GlassMorphMenuRowView(
                    title: title,
                    subtitle: subtitle,
                    symbol: symbol,
                    image: image,
                    tint: tint,
                    isSelected: isSelected,
                    isEnabled: isEnabled,
                    trailingHint: item.trailingHint,
                    reservesCheckmarkSpace: item.reservesCheckmarkSpace,
                    reservesIconSpace: menuHasIcons
                )
                row.onHoverChanged = { [weak self] hovering in
                    guard let self else { return }
                    if hovering {
                        self.setHighlightedIndex(rowIndex)
                    } else if self.highlightedIndex == rowIndex {
                        self.setHighlightedIndex(nil)
                    }
                }
                row.onActivate = { [weak self] in
                    self?.activateRow(at: rowIndex, handler: handler)
                }
                row.actionHandler = handler
                stack.addArrangedSubview(row)
                rowViews.append(row)

            case .sectionHeader(let text):
                let wrapper = NSView()
                wrapper.translatesAutoresizingMaskIntoConstraints = false
                let lbl = NSTextField(labelWithString: text)
                lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
                lbl.textColor = LiquidGlassTokens.readableSecondaryText
                lbl.translatesAutoresizingMaskIntoConstraints = false
                wrapper.addSubview(lbl)
                NSLayoutConstraint.activate([
                    wrapper.heightAnchor.constraint(equalToConstant: 22),
                    lbl.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 10),
                    lbl.trailingAnchor.constraint(lessThanOrEqualTo: wrapper.trailingAnchor, constant: -10),
                    lbl.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor, constant: 1)
                ])
                stack.addArrangedSubview(wrapper)

            case .separator:
                let wrapper = NSView()
                wrapper.translatesAutoresizingMaskIntoConstraints = false
                let line = NSView()
                line.wantsLayer = true
                line.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
                line.translatesAutoresizingMaskIntoConstraints = false
                wrapper.addSubview(line)
                NSLayoutConstraint.activate([
                    wrapper.heightAnchor.constraint(equalToConstant: 9),
                    line.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: GlassMorphMenuGeometry.rowContentInset),
                    line.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -GlassMorphMenuGeometry.rowContentInset),
                    line.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
                    line.heightAnchor.constraint(equalToConstant: 0.5)
                ])
                stack.addArrangedSubview(wrapper)
            }
        }
    }

    // MARK: - Morph Show & Dismiss

    private func centeredMorphTransform(
        scaleX: CGFloat,
        scaleY: CGFloat,
        rawDX: CGFloat,
        rawDY: CGFloat,
        bounds: CGRect
    ) -> CATransform3D {
        let maxShiftX = max(0, bounds.width * (1.0 - scaleX) * 0.5)
        let maxShiftY = max(0, bounds.height * (1.0 - scaleY) * 0.5)
        let tx = min(max(rawDX, -maxShiftX), maxShiftX)
        let ty = min(max(rawDY, -maxShiftY), maxShiftY)

        var t = CATransform3DMakeTranslation(bounds.midX + tx, bounds.midY + ty, 0)
        t = CATransform3DScale(t, scaleX, scaleY, 1.0)
        t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)
        return t
    }

    private func show() {
        installDismissMonitors()
        glassView.applyCurrentSettings()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)

        if FinderMotion.shouldReduceMotion {
            panel.alphaValue = 1
            return
        }

        let menuFrame = panel.frame
        let startScaleX = max(0.56, min(0.94, anchorScreenRect.width / max(1, menuFrame.width)))
        let startScaleY = max(0.42, min(0.92, anchorScreenRect.height / max(1, menuFrame.height)))
        let dx = anchorScreenRect.midX - menuFrame.midX
        let dy = anchorScreenRect.midY - menuFrame.midY

        panel.alphaValue = 0
        if let layer = glassView.layer {
            let startTransform = centeredMorphTransform(
                scaleX: startScaleX,
                scaleY: startScaleY,
                rawDX: dx,
                rawDY: dy,
                bounds: layer.bounds
            )
            FinderMotion.presentTransformSpring(
                layer: layer,
                from: startTransform,
                key: "finderx.morphMenu.open",
                removeKey: "finderx.morphMenu.close",
                stiffness: 440,
                damping: 30,
                mass: 0.88,
                initialVelocity: 2.5
            )
        }

        FinderMotion.fadeWindow(panel, to: 1, duration: FinderMotion.Duration.fast, timing: FinderMotion.Timing.easeOut)

        for (idx, row) in rowViews.enumerated() {
            if idx >= 14 {
                row.alphaValue = 1
                continue
            }
            row.alphaValue = 0
            let delay = min(0.10, Double(idx) * 0.012)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak row] in
                guard let row else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = FinderMotion.Duration.fast
                    ctx.timingFunction = FinderMotion.Timing.easeOut
                    row.animator().alphaValue = 1
                }
            }
        }
    }

    func dismiss(animated: Bool) {
        guard !isDismissing else { return }
        isDismissing = true
        // Reject a second late AXPress or pointer activation while the menu
        // is fading away; commands, including destructive ones, run once.
        for row in rowViews { row.onActivate = nil }
        removeDismissMonitors()

        let key = ObjectIdentifier(self)
        Self.dismissingMenus[key] = self
        if Self.activeMenu === self {
            Self.activeMenu = nil
        }

        let callback = onDismiss
        onDismiss = nil

        if !animated || FinderMotion.shouldReduceMotion {
            finalizeDismissal(key: key, callback: callback)
            return
        }

        let menuFrame = panel.frame
        let endScaleX = max(0.68, min(0.95, anchorScreenRect.width / max(1, menuFrame.width)))
        let endScaleY = max(0.56, min(0.92, anchorScreenRect.height / max(1, menuFrame.height)))
        let dx = (anchorScreenRect.midX - menuFrame.midX) * 0.55
        let dy = (anchorScreenRect.midY - menuFrame.midY) * 0.55

        if let layer = glassView.layer {
            let endTransform = centeredMorphTransform(
                scaleX: endScaleX,
                scaleY: endScaleY,
                rawDX: dx,
                rawDY: dy,
                bounds: layer.bounds
            )
            FinderMotion.dismissTransform(
                layer: layer,
                to: endTransform,
                key: "finderx.morphMenu.close",
                removeKey: "finderx.morphMenu.open",
                duration: FinderMotion.Duration.fast
            )
        }

        FinderMotion.fadeWindow(panel, to: 0, duration: FinderMotion.Duration.fast, timing: FinderMotion.Timing.easeIn) { [weak self] in
            Task { @MainActor [weak self] in
                self?.finalizeDismissal(key: key, callback: callback)
            }
        }
        // Window alpha animations are driven by the display; while the display
        // sleeps the fade completion may never arrive, which would leave the
        // panel on screen and never deliver onDismiss. Finalize on a timer too.
        DispatchQueue.main.asyncAfter(deadline: .now() + FinderMotion.Duration.fast + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                self?.finalizeDismissal(key: key, callback: callback)
            }
        }
    }

    private func finalizeDismissal(key: ObjectIdentifier, callback: (@MainActor () -> Void)?) {
        guard !didFinalizeDismissal else { return }
        didFinalizeDismissal = true
        glassView.layer?.removeAllAnimations()
        panel.delegate = nil
        panel.onKeyCommand = nil
        for row in rowViews {
            row.onHoverChanged = nil
            row.onActivate = nil
            row.actionHandler = nil
        }
        panel.orderOut(nil)
        panel.close()
        Self.dismissingMenus.removeValue(forKey: key)
        callback?()
    }

    // MARK: - Interaction

    private func setHighlightedIndex(_ index: Int?) {
        highlightedIndex = index
        for (idx, row) in rowViews.enumerated() {
            row.setHighlighted(idx == index)
        }
    }

    private func activateRow(at index: Int, handler: @escaping @MainActor () -> Void) {
        guard !isDismissing, rowViews.indices.contains(index), rowViews[index].isEnabled else { return }
        dismiss(animated: panel.isVisible)
        DispatchQueue.main.async {
            handler()
        }
    }

    /// 异步加载结果提示；菜单已关闭时忽略迟到的结果。
    func updateTrailingHints(_ hints: [Int: String]) {
        guard !isDismissing else { return }
        for (index, hint) in hints where rowViews.indices.contains(index) {
            rowViews[index].setTrailingHint(hint)
        }
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private func handleKeyCommand(_ key: GlassMorphMenuKeyPanel.KeyCommand) {
        guard !isDismissing else { return }
        let enabledIndices = rowViews.enumerated().compactMap { $0.element.isEnabled ? $0.offset : nil }
        switch key {
        case .escape:
            dismiss(animated: true)
        case .moveDown:
            guard !enabledIndices.isEmpty else { return }
            let next: Int
            if let current = highlightedIndex, let pos = enabledIndices.firstIndex(of: current) {
                next = enabledIndices[(pos + 1) % enabledIndices.count]
            } else {
                next = enabledIndices[0]
            }
            setHighlightedIndex(next)
            scrollRowIntoView(at: next)
        case .moveUp:
            guard !enabledIndices.isEmpty else { return }
            let prev: Int
            if let current = highlightedIndex, let pos = enabledIndices.firstIndex(of: current) {
                prev = enabledIndices[(pos - 1 + enabledIndices.count) % enabledIndices.count]
            } else {
                prev = enabledIndices[enabledIndices.count - 1]
            }
            setHighlightedIndex(prev)
            scrollRowIntoView(at: prev)
        case .confirm:
            if let current = highlightedIndex,
               rowViews.indices.contains(current),
               let handler = rowViews[current].actionHandler {
                activateRow(at: current, handler: handler)
            }
        }
    }

    private func scrollRowIntoView(at index: Int) {
        guard scrollView != nil, rowViews.indices.contains(index) else { return }
        let row = rowViews[index]
        row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -6))
    }

    private func installDismissMonitors() {
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.panel {
                let screenPoint = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                self.dismiss(animated: true)
                if self.anchorScreenRect.contains(screenPoint) {
                    return nil
                }
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.dismiss(animated: true)
            }
        }
    }

    private func removeDismissMonitors() {
        if let m = localClickMonitor {
            NSEvent.removeMonitor(m)
            localClickMonitor = nil
        }
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss(animated: true)
    }
}

// MARK: - Flipped Scroll Document View

private final class GlassMorphFlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Key-Capable Panel

private final class GlassMorphMenuKeyPanel: NSPanel {
    enum KeyCommand {
        case moveUp
        case moveDown
        case confirm
        case escape
    }

    var onKeyCommand: ((KeyCommand) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            onKeyCommand?(.escape)
        case 126: // Up
            onKeyCommand?(.moveUp)
        case 125: // Down
            onKeyCommand?(.moveDown)
        case 36, 76: // Return / Enter
            onKeyCommand?(.confirm)
        default:
            super.keyDown(with: event)
        }
    }
}

// MARK: - Interactive Row View

final class GlassMorphMenuRowView: NSView {
    let isEnabled: Bool
    var onHoverChanged: ((Bool) -> Void)?
    var onActivate: (() -> Void)?
    var actionHandler: (@MainActor () -> Void)?

    private let highlightLayer = CALayer()
    private let titleLabel = NSTextField(labelWithString: "")
    private var subtitleLabel: NSTextField?
    private var iconView: NSImageView?
    private var checkView: NSImageView?
    private var trackingAreaRef: NSTrackingArea?
    private var isHighlighted = false
    private(set) var trailingHintLabel: NSTextField?
    private var baseTrailingAnchor: NSLayoutXAxisAnchor?
    private var baseTrailingPadding: CGFloat = -10
    private var textTrailingConstraints: [NSLayoutConstraint] = []

    init(
        title: String,
        subtitle: String?,
        symbol: String?,
        image: NSImage?,
        tint: NSColor?,
        isSelected: Bool,
        isEnabled: Bool,
        trailingHint: String? = nil,
        reservesCheckmarkSpace: Bool = false,
        reservesIconSpace: Bool = false
    ) {
        self.isEnabled = isEnabled
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
        setAccessibilityHelp(subtitle)
        setAccessibilityEnabled(isEnabled)
        setAccessibilitySelected(isSelected)
        setAccessibilityValue(NSNumber(value: isSelected))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        highlightLayer.cornerRadius = GlassMorphMenuGeometry.highlightRadius
        highlightLayer.cornerCurve = .continuous
        highlightLayer.opacity = 0
        layer?.addSublayer(highlightLayer)

        let rowHeight: CGFloat = (subtitle?.isEmpty == false) ? 38 : 30
        heightAnchor.constraint(equalToConstant: rowHeight).isActive = true

        var leadingAnchorTarget: NSLayoutXAxisAnchor = leadingAnchor
        var leadingPadding: CGFloat = reservesIconSpace
            ? (GlassMorphMenuGeometry.rowContentInset + GlassMorphMenuGeometry.iconSlotWidth + GlassMorphMenuGeometry.iconTextGap)
            : GlassMorphMenuGeometry.rowContentInset

        if let image {
            let iv = NSImageView()
            iv.image = image
            iv.imageScaling = .scaleProportionallyDown
            iv.alphaValue = isEnabled ? 1.0 : 0.45
            if image.isTemplate {
                iv.contentTintColor = isEnabled
                    ? (tint ?? (isSelected ? .controlAccentColor : .secondaryLabelColor))
                    : .tertiaryLabelColor
                iv.alphaValue = 1.0
            }
            iv.translatesAutoresizingMaskIntoConstraints = false
            addSubview(iv)
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                iv.centerYAnchor.constraint(equalTo: centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16)
            ])
            iconView = iv
            leadingAnchorTarget = iv.trailingAnchor
            leadingPadding = 8
        } else if let symbol, !symbol.isEmpty {
            let iv = NSImageView()
            let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            iv.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(cfg)
            iv.contentTintColor = isEnabled
                ? (tint ?? (isSelected ? .controlAccentColor : .secondaryLabelColor))
                : .tertiaryLabelColor
            iv.translatesAutoresizingMaskIntoConstraints = false
            addSubview(iv)
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                iv.centerYAnchor.constraint(equalTo: centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16)
            ])
            iconView = iv
            leadingAnchorTarget = iv.trailingAnchor
            leadingPadding = 8
        }

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .regular)
        titleLabel.textColor = isEnabled ? .labelColor : .tertiaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        var trailingLimitAnchor: NSLayoutXAxisAnchor = trailingAnchor
        var trailingPadding: CGFloat = -10

        if isSelected {
            let cv = NSImageView()
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
            cv.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            cv.contentTintColor = .controlAccentColor
            cv.translatesAutoresizingMaskIntoConstraints = false
            addSubview(cv)
            NSLayoutConstraint.activate([
                cv.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                cv.centerYAnchor.constraint(equalTo: centerYAnchor),
                cv.widthAnchor.constraint(equalToConstant: 14),
                cv.heightAnchor.constraint(equalToConstant: 14)
            ])
            checkView = cv
            trailingLimitAnchor = cv.leadingAnchor
            trailingPadding = -6
        }

        baseTrailingAnchor = trailingLimitAnchor
        baseTrailingPadding = trailingPadding
        if reservesCheckmarkSpace && checkView == nil {
            // Equivalent to the 14pt checkmark, 10pt edge inset and 6pt gap.
            baseTrailingPadding = -30
        }

        if let subtitle, !subtitle.isEmpty {
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            sub.textColor = .secondaryLabelColor
            sub.lineBreakMode = .byTruncatingTail
            sub.translatesAutoresizingMaskIntoConstraints = false
            addSubview(sub)
            subtitleLabel = sub

            textTrailingConstraints = [
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingLimitAnchor, constant: trailingPadding),
                sub.trailingAnchor.constraint(lessThanOrEqualTo: trailingLimitAnchor, constant: trailingPadding)
            ]
            NSLayoutConstraint.activate(textTrailingConstraints + [
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchorTarget, constant: leadingPadding),
                titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),

                sub.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
                sub.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1)
            ])
        } else {
            textTrailingConstraints = [
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingLimitAnchor, constant: trailingPadding)
            ]
            NSLayoutConstraint.activate(textTrailingConstraints + [
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchorTarget, constant: leadingPadding),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        if let trailingHint { setTrailingHint(trailingHint) }
    }

    func setTrailingHint(_ hint: String) {
        let singleLine = hint.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return }
        if trailingHintLabel == nil, let baseTrailingAnchor {
            let label = NSTextField(labelWithString: singleLine)
            label.identifier = NSUserInterfaceItemIdentifier("glassMenu.trailingHint")
            label.font = NSFont.monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
            label.alignment = userInterfaceLayoutDirection == .rightToLeft ? .left : .right
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.usesSingleLineMode = true
            label.cell?.wraps = false
            label.setAccessibilityElement(false)
            label.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(760), for: .horizontal)
            label.setContentHuggingPriority(NSLayoutConstraint.Priority(760), for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            trailingHintLabel = label

            NSLayoutConstraint.deactivate(textTrailingConstraints)
            textTrailingConstraints = [titleLabel, subtitleLabel].compactMap { $0 }.map {
                $0.trailingAnchor.constraint(lessThanOrEqualTo: label.leadingAnchor, constant: -LiquidGlassTokens.Spacing.control)
            }
            for field in [titleLabel, subtitleLabel].compactMap({ $0 }) {
                field.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(740), for: .horizontal)
            }
            NSLayoutConstraint.activate(textTrailingConstraints + [
                label.trailingAnchor.constraint(equalTo: baseTrailingAnchor, constant: baseTrailingPadding),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.38)
            ])
        }
        trailingHintLabel?.stringValue = singleLine
        let fullText = [titleLabel.stringValue, subtitleLabel?.stringValue, singleLine]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        toolTip = fullText
        titleLabel.toolTip = fullText
        subtitleLabel?.toolTip = fullText
        trailingHintLabel?.toolTip = fullText
        setAccessibilityLabel(titleLabel.stringValue + ", " + singleLine)
        refreshTrailingHintColor()
        needsLayout = true
    }

    private func refreshTrailingHintColor() {
        guard let label = trailingHintLabel else { return }
        // 现有高亮是浅色强调色底，而非实心蓝底；使用主文本色保证深浅外观下都清晰。
        if isHighlighted && isEnabled {
            label.textColor = .labelColor
            label.font = NSFont.monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        } else {
            label.textColor = LiquidGlassTokens.readableSecondaryText
            label.font = NSFont.monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTrailingHintColor()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightLayer.frame = bounds
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) {
            onActivate?()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let activate = onActivate else { return false }
        activate()
        return true
    }

    func setHighlighted(_ highlighted: Bool) {
        guard isEnabled, isHighlighted != highlighted else { return }
        isHighlighted = highlighted
        refreshTrailingHintColor()
        highlightLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
        CATransaction.begin()
        CATransaction.setAnimationDuration(FinderMotion.shouldReduceMotion ? 0 : 0.10)
        highlightLayer.opacity = highlighted ? 1 : 0
        CATransaction.commit()
    }
}

// MARK: - Keyboard Hint Footer

final class GlassMorphMenuKeyboardFooter: NSView {
    static let height: CGFloat = 27
    let label = NSTextField(labelWithString: "")
    private let separator = CALayer()
    private let hasEnabledAction: Bool
    private var observer: NSObjectProtocol?

    init(hasEnabledAction: Bool) {
        self.hasEnabledAction = hasEnabledAction
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("glassMenu.keyboardFooter")
        wantsLayer = true
        layer?.addSublayer(separator)
        label.font = NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.cell?.wraps = false
        label.setAccessibilityElement(false)
        addSubview(label)
        // 仅提示真实实现的按键；菜单没有输入筛选功能。
        let full = candidates[0]
        label.stringValue = full
        label.toolTip = full
        toolTip = full
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(full)
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private var candidates: [String] {
        guard hasEnabledAction else { return [L("Esc 关闭", "Esc Close"), "Esc"] }
        return [
            L("↑↓ 选择 · ⏎ 执行 · Esc 关闭", "↑↓ Pick · ⏎ Do it · Esc Close"),
            L("↑↓ 选择  ⏎ 执行  Esc 关闭", "↑↓ Select  ⏎ Run  Esc Close"),
            L("↑↓ 选 · ⏎ 执行 · Esc", "↑↓  ⏎ Run  Esc"),
            "↑↓ · ⏎ · Esc"
        ]
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
        if window != nil {
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshAppearance() }
            }
        }
        refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        applyAppearance(
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
    }

    func applyAppearance(reduceTransparency: Bool, increaseContrast: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if reduceTransparency {
                layer?.backgroundColor = (dark
                    ? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.15, alpha: 1)
                    : NSColor.white).cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
            separator.backgroundColor = (increaseContrast ? LiquidGlassTokens.readableSecondaryText : NSColor.separatorColor).cgColor
            CATransaction.commit()
            label.textColor = (reduceTransparency || increaseContrast)
                ? .labelColor : LiquidGlassTokens.readableSecondaryText
        }
    }

    override func layout() {
        super.layout()
        let inset = GlassMorphMenuGeometry.contentSpine
        let available = max(0, bounds.width - inset * 2)
        let font = label.font ?? NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        let options = candidates
        let chosen = options.first { text in
            ceil((text as NSString).size(withAttributes: [.font: font]).width) + 6 <= available
        } ?? options[options.count - 1]
        label.stringValue = chosen
        let textHeight = ceil(font.ascender - font.descender + font.leading) + 1
        label.frame = NSRect(x: inset, y: floor((bounds.height - textHeight) / 2),
                             width: available, height: textHeight)
        let scale = max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        let hairline = 1 / scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        separator.frame = NSRect(x: inset, y: bounds.height - hairline,
                                 width: max(0, bounds.width - inset * 2),
                                 height: hairline)
        CATransaction.commit()
    }
}

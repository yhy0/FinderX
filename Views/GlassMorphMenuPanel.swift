import AppKit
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

    static func action(
        title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        image: NSImage? = nil,
        tint: NSColor? = nil,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        handler: @escaping @MainActor () -> Void
    ) -> GlassMorphMenuItem {
        GlassMorphMenuItem(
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
    private var onDismiss: (@MainActor () -> Void)?

    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    @discardableResult
    static func present(
        items: [GlassMorphMenuItem],
        from anchorView: NSView,
        preferredWidth: CGFloat = 220,
        alignment: Alignment = .leading,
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
        onDismiss: (@MainActor () -> Void)? = nil
    ) -> GlassMorphMenu? {
        activeMenu?.dismiss(animated: false)
        let menu = GlassMorphMenu(
            items: items,
            anchorScreenRect: anchorScreenRect,
            preferredWidth: preferredWidth,
            alignment: alignment,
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
        onDismiss: (@MainActor () -> Void)?
    ) {
        self.anchorScreenRect = anchorScreenRect
        self.onDismiss = onDismiss

        let paddingV: CGFloat = 7
        let rowSpacing: CGFloat = 2
        let contentHeight = Self.measureHeight(items: items, paddingV: paddingV, rowSpacing: rowSpacing)
        let maxMenuHeight = Self.maxVisibleMenuHeight(for: anchorScreenRect)
        let needsScroll = contentHeight > maxMenuHeight
        let menuSize = NSSize(width: preferredWidth, height: min(contentHeight, maxMenuHeight))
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
            cornerRadius: 14,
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

        buildRows(items: items, in: glass.contentContainer, paddingV: paddingV, rowSpacing: rowSpacing, scrollable: needsScroll)
    }

    #if DEBUG
    static func accessibilityFixture(items: [GlassMorphMenuItem]) -> GlassMorphMenu {
        // Production row routing with an unpresented fixture panel; never
        // set activeMenu or install actual input monitors.
        GlassMorphMenu(items: items, anchorScreenRect: NSRect(x: 0, y: 0, width: 100, height: 30),
                       preferredWidth: 220, alignment: .leading, onDismiss: nil)
    }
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

    private func buildRows(items: [GlassMorphMenuItem], in container: NSView, paddingV: CGFloat, rowSpacing: CGFloat, scrollable: Bool) {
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
                sv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                sv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                sv.topAnchor.constraint(equalTo: container.topAnchor),
                sv.bottomAnchor.constraint(equalTo: container.bottomAnchor),

                docView.leadingAnchor.constraint(equalTo: sv.contentView.leadingAnchor),
                docView.trailingAnchor.constraint(equalTo: sv.contentView.trailingAnchor),
                docView.topAnchor.constraint(equalTo: sv.contentView.topAnchor),

                stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 6),
                stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -6),
                stack.topAnchor.constraint(equalTo: docView.topAnchor, constant: paddingV),
                stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -paddingV)
            ])
        } else {
            container.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
                stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
                stack.topAnchor.constraint(equalTo: container.topAnchor, constant: paddingV),
                stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -paddingV)
            ])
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
                    isEnabled: isEnabled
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
                lbl.textColor = .tertiaryLabelColor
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
                    line.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 8),
                    line.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -8),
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
    }

    private func finalizeDismissal(key: ObjectIdentifier, callback: (@MainActor () -> Void)?) {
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

    private func handleKeyCommand(_ key: GlassMorphMenuKeyPanel.KeyCommand) {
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

    init(
        title: String,
        subtitle: String?,
        symbol: String?,
        image: NSImage?,
        tint: NSColor?,
        isSelected: Bool,
        isEnabled: Bool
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

        highlightLayer.cornerRadius = 8
        highlightLayer.opacity = 0
        layer?.addSublayer(highlightLayer)

        let rowHeight: CGFloat = (subtitle?.isEmpty == false) ? 38 : 30
        heightAnchor.constraint(equalToConstant: rowHeight).isActive = true

        var leadingAnchorTarget: NSLayoutXAxisAnchor = leadingAnchor
        var leadingPadding: CGFloat = 10

        if let image {
            let iv = NSImageView()
            iv.image = image
            iv.imageScaling = .scaleProportionallyDown
            iv.alphaValue = isEnabled ? 1.0 : 0.45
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

        if let subtitle, !subtitle.isEmpty {
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            sub.textColor = .secondaryLabelColor
            sub.lineBreakMode = .byTruncatingTail
            sub.translatesAutoresizingMaskIntoConstraints = false
            addSubview(sub)
            subtitleLabel = sub

            NSLayoutConstraint.activate([
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchorTarget, constant: leadingPadding),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingLimitAnchor, constant: trailingPadding),
                titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),

                sub.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
                sub.trailingAnchor.constraint(lessThanOrEqualTo: trailingLimitAnchor, constant: trailingPadding),
                sub.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1)
            ])
        } else {
            NSLayoutConstraint.activate([
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchorTarget, constant: leadingPadding),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingLimitAnchor, constant: trailingPadding),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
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
        highlightLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
        CATransaction.begin()
        CATransaction.setAnimationDuration(FinderMotion.shouldReduceMotion ? 0 : 0.10)
        highlightLayer.opacity = highlighted ? 1 : 0
        CATransaction.commit()
    }
}

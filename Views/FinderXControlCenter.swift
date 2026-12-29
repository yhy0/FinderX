import AppKit
import CoreGraphics

/// The notch is measured in AppKit screen coordinates, not guessed from
/// menu-bar height. External displays use the clicked status-button anchor.
enum ControlCenterHoverPolicy {
    static let dwell: TimeInterval = 0.20
    static let leaveGrace: TimeInterval = 0.24
    static func mayOpen(enabled: Bool, inactive: Bool, blocked: Bool, buttons: Int, target: CGRect?, point: CGPoint) -> Bool {
        enabled && !inactive && !blocked && buttons == 0 && target?.contains(point) == true
    }
    static func keepsOpen(pinned: Bool, card: CGRect, notch: CGRect?, point: CGPoint) -> Bool {
        pinned || card.insetBy(dx:-2,dy:-3).contains(point) || notch?.contains(point) == true
    }
}

enum ControlCenterPlacement {
    static func notchRect(screen: CGRect, notch: IslandNotchGeometry) -> CGRect {
        CGRect(x: notch.center - notch.gap / 2, y: screen.maxY - notch.height,
               width: notch.gap, height: notch.height)
    }
    static func frame(screen: CGRect, visible: CGRect, size: CGSize, notch: IslandNotchGeometry?, anchor: CGRect?) -> CGRect {
        let width = min(size.width, visible.width - 16)
        let height = min(size.height, visible.height - 12)
        let center = notch?.center ?? anchor?.midX ?? visible.midX
        let top = notch.map { screen.maxY - $0.height } ?? min(visible.maxY, anchor?.minY ?? visible.maxY)
        return CGRect(x: max(visible.minX+8, min(center-width/2, visible.maxX-width-8)),
                      y: max(visible.minY+6, top-height), width: width, height: height)
    }
}

@MainActor
final class FinderXControlCenter: NSObject {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    private final class ActionButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    private final class DeepDimmingSwitch: NSSwitch {
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    }
    private final class BrightnessSlider: NSSlider {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    struct Actions {
        let main: () -> Void
        let search: () -> Void
        let clipboard: () -> Void
        let settings: () -> Void
        let menu: () -> NSMenu
    }
    private var actions: Actions?
    private weak var statusButton: NSStatusBarButton?
    private var panel: Panel?
    private var content: NSStackView?
    private var surface: ReadableLiquidGlassCapsuleView?
    private var rings: SpatialDockResourceRingsView?
    private var battery: NSTextField?
    private var brightnessRows: NSStackView?
    private var mediaRow: NSStackView?
    private var mediaCard: SpatialDockMediaPill?
    private var transferButton: NSButton?
    private var shelfButton: NSButton?
    private var track: SpatialMediaTrack?
    private var pressureToken: UUID?
    private var mediaToken: UUID?
    private var batteryToken: NSObjectProtocol?
    private var provider: SpatialDockTransferShelfProvider?
    private var eventMonitors: [Any] = []
    private var observerTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var hoverTarget: (NSScreen, IslandNotchGeometry, CGRect)?
    private var presentationScreen: NSScreen?
    private var presentationNotch: IslandNotchGeometry?
    private var anchor: CGRect?
    private var pinned = false
    private var blockedUntilExit = false
    private var inactive = false
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var generation = 0
    private var usage = SpatialDockResourceUsage()
    private var lastIcon: SpatialDockResourceUsage?
    private var lastDark: Bool?
    private var ringDark: Bool?
    private var ringSolid: Bool?
    private var adjustments: [ObjectIdentifier: (DisplayBrightnessService.Display, NSTextField)] = [:]
    private var live = true
    private var brightnessGeneration = 0
    private var brightnessLease = DisplayBrightnessService.WriteLease()
    private let deepDimming = DisplayDeepDimmingService()
    private var dimmingButton: NSSwitch?
    private var lockObserver: NSObjectProtocol?
    private var deepEnabled: Bool { live && AppSettings.shared.externalDisplayDeepDimmingEnabled }

    func configure(button: NSStatusBarButton?, actions: Actions) {
        if statusButton != nil, button == nil, pinned { close() }
        statusButton = button
        self.actions = actions
        if observerTokens.isEmpty { installObservers() }
        sync()
        updateIcon(force: true)
    }
    func sync() {
        refreshNotch()
        if statusButton == nil && (!hoverEnabled || hoverTarget == nil) { deepDimming.clearAll() }
        if !hoverEnabled { DynamicIslandHUD.shared.cancelNotchPeek() }
        if !hoverEnabled, !pinned, panel != nil { close() }
        syncPressure()
        syncMonitors()
    }
    private var hoverEnabled: Bool { AppSettings.shared.dynamicIslandHUDEnabled && AppSettings.shared.notchControlCenterHoverEnabled }
    private func refreshNotch() {
        hoverTarget = nil
        guard AppSettings.shared.dynamicIslandHUDEnabled,
              !IslandPresentationPolicy.supportsNativeIsland(model: IslandPresentationPolicy.hardwareModel) else { return }
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  CGDisplayIsBuiltin(id) != 0,
                  let notch = IslandNotchGeometry(frame: screen.frame, safeTop: screen.safeAreaInsets.top,
                         left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea) else { continue }
            let rect = ControlCenterPlacement.notchRect(screen: screen.frame, notch: notch)
            hoverTarget = (screen, notch, CGRect(x:rect.minX,y:rect.minY-3,width:rect.width,height:rect.height+3))
            break
        }
    }
    private func installObservers() {
        observerTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.deepDimming.clearAll(); DynamicIslandHUD.shared.cancelNotchPeek(); self?.close(); self?.sync() }
        })
        observerTokens.append(NotificationCenter.default.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateIcon(force: true) }
        })
        lockObserver = DistributedNotificationCenter.default().addObserver(forName:Notification.Name("com.apple.screenIsLocked"),object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.deepDimming.clearAll();DynamicIslandHUD.shared.cancelNotchPeek();self?.close(restoreHUD:false) }
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspaceTokens.append(ws.addObserver(forName: name, object:nil, queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.inactive = true; self?.deepDimming.clearAll(); DynamicIslandHUD.shared.cancelNotchPeek(); self?.close(restoreHUD:false); self?.syncMonitors(); self?.syncPressure() }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceTokens.append(ws.addObserver(forName: name, object:nil, queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.inactive = false; self?.sync() }
            })
        }
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object:nil, queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { DynamicIslandHUD.shared.cancelNotchPeek(); self?.close() }
        })
    }
    private func syncPressure() {
        let wanted = !inactive && (statusButton != nil || panel != nil)
        if wanted, pressureToken == nil {
            pressureToken = SystemMonitorService.shared.subscribePressure(includeResourceUsage: true) { [weak self] s in
                guard let self else { return }
                self.usage = .init(cpu: s.cpuAvailable ? s.cpuPercent : nil, memory: s.memoryPercent,
                                   gpu: s.gpuPercent, memoryPressure: s.memoryPressure)
                DynamicIslandHUD.shared.updateNotchPeekUsage(self.usage)
                self.rings?.apply(self.usage, expanded: true)
                self.rings?.setAccessibilityLabel(self.usage.accessibilitySummary)
                self.updateIcon()
            }
        } else if !wanted, let token = pressureToken {
            pressureToken = nil
            SystemMonitorService.shared.unsubscribePressure(token)
        }
    }
    func updateIcon(force: Bool = false) {
        updateRingAppearance()
        guard let button = statusButton else { return }
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        guard force || lastIcon != usage || lastDark != dark else { return }
        lastIcon = usage; lastDark = dark
        let palette = SpatialDockResourceRingsView.Palette.make(dark: dark,
                 solid: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        let snapshot = usage
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            for i in 0..<3 {
                let radius = CGFloat(8.4) - CGFloat(i)*2.9
                let ring = NSBezierPath()
                ring.appendArc(withCenter: NSPoint(x:rect.midX,y:rect.midY), radius:radius, startAngle:0,endAngle:360)
                ring.lineWidth = 1.8
                if snapshot.values[i] == nil { ring.setLineDash([1.4, 1.7], count:2, phase:0) }
                (snapshot.values[i] == nil ? palette.unknown : palette.arcs[i].withAlphaComponent(0.25)).setStroke()
                ring.stroke()
                if let value = snapshot.values[i], value > 0 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter:NSPoint(x:rect.midX,y:rect.midY),radius:radius,startAngle:90,
                                  endAngle:90 - CGFloat(value)*3.6, clockwise:true)
                    arc.lineWidth = 1.8; arc.lineCapStyle = .round
                    palette.ink(index:i,tone:.forMetric(i,usage:snapshot),text:false).setStroke()
                    arc.stroke()
                }
            }
            return true
        }
        image.isTemplate = false
        button.image = image
        button.toolTip = "Finder X · " + snapshot.accessibilitySummary
        button.setAccessibilityTitle("Finder X · " + L("控制中心","Control Center"))
        button.setAccessibilityHelp(snapshot.accessibilitySummary)
    }
    private func syncMonitors() {
        let wanted = !inactive && ((hoverEnabled && hoverTarget != nil) || panel != nil)
        if !wanted {
            for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
            eventMonitors.removeAll()
            return
        }
        guard eventMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.event(e) }
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask.union(.keyDown), handler: { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown, e.keyCode == 53, self.panel?.isKeyWindow == true { self.close(); return nil }
            self.event(e); return e
        }) { eventMonitors.append(monitor) }
    }
    private func event(_ event: NSEvent) {
        guard !inactive else { return }
        let point = NSEvent.mouseLocation
        if event.type == .mouseMoved { DynamicIslandHUD.shared.updateNotchPeekPointer(point) }
        else if event.type != .keyDown { DynamicIslandHUD.shared.updateNotchPeekPointer(point,clicked:true) }
        if event.type != .mouseMoved {
            if event.type == .keyDown { return }
            openWork?.cancel(); openWork = nil
            if let panel, !panel.frame.contains(point), event.window !== statusButton?.window, !(statusRect()?.contains(point) ?? false) { close() }
            return
        }
        let inNotch = hoverEnabled && hoverTarget?.2.contains(point) == true
        if !inNotch { blockedUntilExit = false }
        if let panel {
            guard !pinned else { return }
            let connected = presentationNotch.flatMap { n in presentationScreen.map { ControlCenterPlacement.notchRect(screen:$0.frame,notch:n) } }
            let inside = ControlCenterHoverPolicy.keepsOpen(pinned:pinned,card:panel.frame,notch:connected,point:point)
            if inside { closeWork?.cancel(); closeWork = nil }
            else if closeWork == nil {
                let work = DispatchWorkItem { [weak self] in self?.closeWork = nil; self?.close() }
                closeWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+ControlCenterHoverPolicy.leaveGrace,execute:work)
            }
            return
        }
        guard ControlCenterHoverPolicy.mayOpen(enabled:hoverEnabled,inactive:inactive,blocked:blockedUntilExit,buttons:NSEvent.pressedMouseButtons,target:hoverTarget?.2,point:point) else { openWork?.cancel(); openWork = nil; return }
        guard openWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.openWork = nil
            guard let (screen, notch, rect) = self.hoverTarget,
                  ControlCenterHoverPolicy.mayOpen(enabled:self.hoverEnabled,inactive:self.inactive,blocked:self.blockedUntilExit,buttons:NSEvent.pressedMouseButtons,target:rect,point:NSEvent.mouseLocation) else { return }
            self.blockedUntilExit=true
            DynamicIslandHUD.shared.beginNotchPeek(screen:screen,usage:self.usage) { [weak self] in
                self?.openFullFromNotch(screen:screen,notch:notch)
            }
        }
        openWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+ControlCenterHoverPolicy.dwell,execute:work)
    }
    private func statusRect() -> CGRect? {
        guard let b = statusButton, let window = b.window else { return nil }
        return window.convertToScreen(b.convert(b.bounds,to:nil))
    }
    func toggleFromStatus() {
        if panel != nil { close(); return }
        guard let buttonRect = statusRect() else { return }
        let point = NSEvent.mouseLocation
        let clickScreen = NSScreen.screens.first(where: { $0.frame.contains(point) })
        guard let screen = clickScreen ?? statusButton?.window?.screen else { return }
        let rect = screen.frame.contains(NSPoint(x:buttonRect.midX,y:buttonRect.midY)) ? buttonRect :
            CGRect(x:point.x-10,y:min(screen.visibleFrame.maxY,screen.frame.maxY-NSStatusBar.system.thickness),width:20,height:20)
        open(screen:screen,notch:nil,anchor:rect,pinned:true)
    }
    private func openFullFromNotch(screen:NSScreen,notch:IslandNotchGeometry) {
        guard panel==nil,!inactive else{return}
        let rect=statusRect().flatMap{ screen.frame.contains(CGPoint(x:$0.midX,y:$0.midY)) ? $0:nil }
            ?? CGRect(x:notch.center-10,y:screen.frame.maxY-notch.height,width:20,height:notch.height)
        open(screen:screen,notch:nil,anchor:rect,pinned:true)
    }
    func showLegacyMenu() {
        DynamicIslandHUD.shared.cancelNotchPeek()
        close()
        guard let button = statusButton, let menu = actions?.menu() else { return }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.minY),in:button)
    }

    private func open(screen: NSScreen, notch: IslandNotchGeometry?, anchor: CGRect?, pinned: Bool, live: Bool = true) {
        guard panel == nil, !inactive else { return }
        openWork?.cancel(); openWork = nil
        generation += 1
        brightnessLease = DisplayBrightnessService.WriteLease()
        self.live = live; self.pinned = pinned; presentationScreen = screen; presentationNotch = notch; self.anchor = anchor
        let p = Panel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.isReleasedWhenClosed = false
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.hidesOnDeactivate = false; p.level = .statusBar
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        p.animationBehavior = .none
        let glass = ReadableLiquidGlassCapsuleView(cornerRadius:19,readableControls:true)
        glass.frame = CGRect(x:0,y:0,width:380,height:300)
        p.contentView = glass; surface = glass
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:glass.contentContainer.leadingAnchor,constant:16),
            stack.trailingAnchor.constraint(equalTo:glass.contentContainer.trailingAnchor,constant:-16),
            stack.topAnchor.constraint(equalTo:glass.contentContainer.topAnchor,constant:notch == nil ? 12 : 16)])
        if let notch {
            let lip = NSView(); lip.wantsLayer = true
            lip.layer?.backgroundColor = NSColor.black.cgColor
            lip.layer?.cornerRadius = 4
            lip.layer?.maskedCorners = [.layerMinXMinYCorner,.layerMaxXMinYCorner]
            lip.translatesAutoresizingMaskIntoConstraints = false
            glass.contentContainer.addSubview(lip)
            NSLayoutConstraint.activate([lip.topAnchor.constraint(equalTo:glass.contentContainer.topAnchor),
                lip.centerXAnchor.constraint(equalTo:glass.contentContainer.centerXAnchor),
                lip.widthAnchor.constraint(equalToConstant:min(notch.gap,280)),
                lip.heightAnchor.constraint(equalToConstant:4)])
        }
        content = stack; panel = p
        if live { DynamicIslandHUD.shared.setControlCenterPresented(true) }
        makeContents(stack)
        if live { syncPressure(); syncMonitors() }
        resize()
        guard live else { return }
        if pinned { p.makeKeyAndOrderFront(nil) } else { p.orderFrontRegardless() }
        if !FinderMotion.shouldReduceMotion { p.alphaValue = 0; NSAnimationContext.runAnimationGroup { $0.duration = 0.15; p.animator().alphaValue = 1 } }
        mediaToken = SpatialDockMediaService.shared.subscribe(keepsPaused:true) { [weak self] track,_ in self?.updateMedia(track) }
        let provider = SpatialDockTransferShelfProvider()
        self.provider = provider
        provider.onChange = { [weak self] list in self?.updateActivities(list) }
        provider.start(showsShelfCountdown:false)
        batteryToken = NotificationCenter.default.addObserver(forName: BatteryGuardService.stateDidChangeNotification, object:nil, queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateBattery() }
        }
        refreshBrightness()
    }
    private func line(_ stack: NSStackView, _ view: NSView, height: CGFloat? = nil) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        if let height { view.heightAnchor.constraint(equalToConstant:height).isActive = true }
    }
    private func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views:views); stack.orientation = .horizontal; stack.spacing = spacing; stack.alignment = .centerY
        return stack
    }
    private func label(_ text: String, size: CGFloat = 12, bold: Bool = false, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString:text); label.font = .systemFont(ofSize:size,weight:bold ? .semibold : .regular)
        // Semantic dynamic ink; typography, not low opacity, establishes hierarchy.
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines = 1
        return label
    }
    private func button(_ title: String, symbol: String, selector: Selector) -> NSButton {
        let b = ActionButton(title:title,target:self,action:selector)
        b.bezelStyle = .rounded
        b.image = NSImage(systemSymbolName:symbol,accessibilityDescription:title)
        b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        b.font = .systemFont(ofSize:12,weight:.medium)
        if title.isEmpty {
            b.isBordered = false
            b.image = b.image?.withSymbolConfiguration(.init(pointSize:13,weight:.medium))
            b.widthAnchor.constraint(equalToConstant:26).isActive = true
            b.toolTip = symbol
        }
        b.setAccessibilityTitle(title.isEmpty ? symbol : title)
        return b
    }
    private func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow,for:.horizontal)
        v.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return v
    }
    private func makeContents(_ stack: NSStackView) {
        let heading = label(L("控制中心","Control Center"),size:15,bold:true)
        heading.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let settings = button("",symbol:"gearshape",selector:#selector(openSettings))
        settings.setAccessibilityTitle(L("设置","Settings"))
        let more = button("",symbol:"ellipsis",selector:#selector(moreActions))
        more.setAccessibilityTitle(L("更多操作","More Actions"))
        line(stack,row([heading,spacer(),settings,more],spacing:4),height:25)
        let ring = SpatialDockResourceRingsView(frame:.zero); rings = ring
        ring.setAccessibilityElement(true); ring.setAccessibilityLabel(usage.accessibilitySummary)
        ring.apply(usage,expanded:true)
        ring.widthAnchor.constraint(equalToConstant:220).isActive = true
        let batt = label("",secondary:true); battery = batt
        let batIcon = NSImageView(image:NSImage(systemSymbolName:"battery.75percent",accessibilityDescription:L("电池","Battery")) ?? NSImage())
        batIcon.contentTintColor = .secondaryLabelColor
        batIcon.widthAnchor.constraint(equalToConstant:22).isActive = true
        line(stack,row([ring,spacer(),batIcon,batt],spacing:5),height:44)
        if live { updateBattery() } else { batt.stringValue = "82%" }
        let sep = NSBox(); sep.boxType = .separator; line(stack,sep,height:1)
        let brightnessHeading = label(L("屏幕亮度","Display Brightness"),size:12,bold:true)
        brightnessHeading.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let refresh = button("",symbol:"arrow.clockwise",selector:#selector(refreshDisplays))
        refresh.setAccessibilityTitle(L("重新读取亮度","Refresh Brightness"))
        refresh.toolTip = L("重新读取所有屏幕亮度","Refresh brightness of all displays")
        let dim = DeepDimmingSwitch()
        dim.target=self;dim.action=#selector(toggleDeepDimming(_:))
        dim.controlSize = .small
        dim.setAccessibilityLabel(L("深度调光","Deep dimming"))
        dim.state = deepEnabled ? .on : .off
        dim.toolTip = L("支持 DDC/CI 的外接屏：硬件降至最低后继续软件调光，关闭后恢复正常画面。","For DDC/CI external displays: software dimming below hardware minimum. Turn off to restore.")
        dimmingButton = dim
        let dimLabel=label(L("深度调光","Deep dim"),size:11,secondary:true)
        dimLabel.toolTip=dim.toolTip
        line(stack,row([brightnessHeading,spacer(),dimLabel,dim,refresh],spacing:7),height:23)
        let brightness = NSStackView(); brightness.orientation = .vertical; brightness.alignment = .leading; brightness.spacing = 6
        brightnessRows = brightness; line(stack,brightness)
        line(brightness,label(L("正在读取显示器…","Reading displays…"),secondary:true))
        let media = NSStackView(); media.orientation = .horizontal; media.spacing = 6; media.alignment = .centerY
        mediaRow = media; line(stack,media); media.isHidden = true
        let shelf = button(L("暂存架","Shelf"),symbol:"tray",selector:#selector(openShelf)); shelfButton = shelf
        let transfer = button(L("传输","Transfers"),symbol:"arrow.left.arrow.right",selector:#selector(openTransfers)); transferButton = transfer
        transfer.isHidden = true
        line(stack,transfer); transfer.isHidden = true
        let tools = row([button(L("文件","Files"),symbol:"folder",selector:#selector(openFiles)),
                         button(L("搜索","Search"),symbol:"magnifyingglass",selector:#selector(openSearch)),
                         button(L("剪贴板","Clipboard"),symbol:"clipboard",selector:#selector(openClipboard)), shelf],spacing:5)
        tools.distribution = .fillEqually; line(stack,tools,height:26)
    }
    private func updateBattery() {
        let s = BatteryGuardService.shared.currentStatus
        battery?.stringValue = s.hasBattery ? (s.isCharging ? "⚡ " : "") + "\(s.capacity)%" : ""
        battery?.toolTip = L("电池","Battery")
    }
    private func updateActivities(_ list: [SpatialDockActivitySnapshot]) {
        guard panel != nil else { return }
        shelfButton?.title = L("暂存架","Shelf")
        shelfButton?.toolTip = list.first(where:{$0.kind == .shelf})?.compactTitle
        if let t = list.first(where:{$0.kind == .transfer && $0.active}) {
            transferButton?.title = L("传输","Transfers") + (t.progress.map { " · \(Int(($0*100).rounded()))%" } ?? "")
            transferButton?.toolTip = t.detail
            transferButton?.isHidden = false
        } else { transferButton?.isHidden = true }
        resize()
    }
    private func updateMedia(_ next: SpatialMediaTrack?) {
        guard let row = mediaRow else { return }
        track = next
        guard let next else {
            if let card = mediaCard { row.removeArrangedSubview(card); card.releaseResources() }
            mediaCard = nil
            row.isHidden = true
            resize()
            return
        }
        if let card = mediaCard {
            card.apply(next,expanded:true,pinned:true)
            return
        }
        let card = SpatialDockMediaPill(frame:.zero,presentation:.controlCenter)
        mediaCard = card
        card.onCommand = { [weak self] expected,command in
            guard let self, self.live,let current=self.track,current.matchesTransportTrack(expected),
                  current.canPerform(command) else { return }
            SpatialDockMediaService.shared.perform(command,source:current.source,expectedBundleID:current.resolvedBundleID) { success in
                if !success { NSSound.beep() }
            }
        }
        card.onOpen = { [weak self] in
            guard let self,self.live,let id=self.track?.resolvedBundleID,
                  let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else { return false }
            self.close()
            let config=NSWorkspace.OpenConfiguration(); config.activates=true
            NSWorkspace.shared.openApplication(at:url,configuration:config) { _,_ in }
            return true
        }
        row.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo:row.widthAnchor).isActive = true
        card.heightAnchor.constraint(equalToConstant:56).isActive = true
        card.apply(next,expanded:true,pinned:true)
        row.isHidden = false
        resize()
    }
    private func refreshBrightness() {
        brightnessGeneration += 1
        let g = generation, b = brightnessGeneration
        DisplayBrightnessService.shared.readDisplays { [weak self] displays in
            guard let self,self.generation == g,self.brightnessGeneration == b,let rows = self.brightnessRows else { return }
            self.populateBrightness(displays, rows: rows)
        }
    }
    private func populateBrightness(_ displays: [DisplayBrightnessService.Display], rows: NSStackView) {
            for v in rows.arrangedSubviews { rows.removeArrangedSubview(v); v.removeFromSuperview() }
            self.adjustments.removeAll()
            if live { deepDimming.reconcile(displays) }
            dimmingButton?.isEnabled = displays.contains(where:DisplayDeepDimmingPolicy.supports) || deepEnabled
            // More than four displays remain accessible via a scroll viewport.
            let inner = NSStackView(); inner.orientation = .vertical; inner.alignment = .leading; inner.spacing = 6
            var seenNames: [String:Int] = [:]
            let counts = Dictionary(grouping:displays,by:\.name).mapValues(\.count)
            for d in displays {
                seenNames[d.name,default:0] += 1
                let displayName = counts[d.name,default:1] > 1 ? "\(d.name) #\(seenNames[d.name,default:1])" : d.name
                let name = self.label(displayName,size:12)
                name.toolTip = displayName + "\n" + L("硬件亮度百分比与实际发光强度不同；最低背光由显示器决定。","Hardware brightness is not measured luminance; the display determines its minimum backlight."); name.widthAnchor.constraint(equalToConstant:125).isActive = true
                if let level = d.level, d.route != nil {
                    let combined = deepEnabled && DisplayDeepDimmingPolicy.supports(d)
                    let alpha = combined ? deepDimming.shade(for:d) : 0
                    let shown = DisplayDeepDimmingPolicy.slider(hardware:level,shade:alpha,enabled:combined)
                    let slider = BrightnessSlider(value:shown,minValue:DisplayBrightnessService.minimumLevel(d.route),maxValue:1,target:self,action:#selector(self.brightnessChanged(_:)))
                    slider.isContinuous = false; slider.controlSize = .small
                    slider.setContentHuggingPriority(.defaultLow,for:.horizontal)
                    slider.widthAnchor.constraint(greaterThanOrEqualToConstant:76).isActive = true
                    slider.setAccessibilityLabel(displayName + " " + (combined ? L("组合亮度","combined brightness") : L("硬件亮度","hardware brightness")))
                    slider.toolTip = brightnessDescription(hardware:level,shade:alpha,combined:combined)
                    let value = self.label("\(Int((shown*100).rounded()))%",size:11,secondary:true)
                    value.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
                    value.alignment = .right; value.widthAnchor.constraint(equalToConstant:35).isActive = true
                    self.adjustments[ObjectIdentifier(slider)] = (d,value)
                    self.line(inner,self.row([name,slider,value]),height:26)
                } else {
                    self.line(inner,self.row([name,self.label(L("硬件调节不可用","Hardware control unavailable"),size:11,secondary:true)]),height:26)
                }
            }
            if displays.isEmpty { self.line(inner,self.label(L("无可用屏幕","No displays"),secondary:true)) }
            if displays.count > 4 {
                let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true
                scroll.documentView = inner
                inner.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([inner.leadingAnchor.constraint(equalTo:scroll.contentView.leadingAnchor),
                    inner.topAnchor.constraint(equalTo:scroll.contentView.topAnchor),inner.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor)])
                self.line(rows,scroll,height:122)
            } else { self.line(rows,inner) }
            self.resize()
    }
    private func brightnessDescription(hardware:Double,shade:Double,combined:Bool) -> String {
        let h="\(Int((hardware*100).rounded()))%"
        guard combined else { return L("硬件亮度","Hardware brightness")+" "+h }
        return L("硬件","Hardware")+" "+h+" · "+L("软件画面保留","Software image level")+" \(Int(((1-shade)*100).rounded()))%"
    }
    @objc private func refreshDisplays() { if live { refreshBrightness() } }
    @objc private func toggleDeepDimming(_ sender:NSSwitch) {
        guard live else { return }
        AppSettings.shared.externalDisplayDeepDimmingEnabled = sender.state == .on
    }
    func syncDeepDimming() {
        guard live else { return }
        // Cancel pending commands using the old interpretation of the slider.
        brightnessLease.cancel();brightnessLease=DisplayBrightnessService.WriteLease()
        if !deepEnabled { deepDimming.clearAll() }
        dimmingButton?.state=deepEnabled ? .on : .off
        if panel != nil { refreshBrightness() }
    }
    @objc private func brightnessChanged(_ sender: NSSlider) {
        guard live, let (display, value) = adjustments[ObjectIdentifier(sender)], panel != nil else { return }
        let combined=deepEnabled && DisplayDeepDimmingPolicy.supports(display)
        guard let plan=DisplayDeepDimmingPolicy.plan(sender.doubleValue,enabled:combined) else { return }
        let g = generation, b = brightnessGeneration
        // Leaving the low segment restores the overlay immediately; a failed
        // hardware write can never strand the user behind an old shade.
        if plan.shade == 0 { deepDimming.clear(display.id) }
        sender.isEnabled = false
        DisplayBrightnessService.shared.set(display,level:plan.hardware,lease:brightnessLease) { [weak self,weak sender] actual in
            guard let self,self.generation == g,self.brightnessGeneration == b,let sender else { return }
            if let actual {
                let alpha = combined && self.deepEnabled ? self.deepDimming.apply(display,hardware:actual,shade:plan.shade) : 0
                let shown=DisplayDeepDimmingPolicy.slider(hardware:actual,shade:alpha,enabled:combined)
                sender.doubleValue=shown;sender.toolTip=self.brightnessDescription(hardware:actual,shade:alpha,combined:combined)
                value.stringValue="\(Int((shown*100).rounded()))%"
                sender.isEnabled=true
            } else {
                self.deepDimming.clear(display.id)
                self.refreshBrightness()
            }
        }
    }
    private func updateRingAppearance() {
        guard let rings, let panel else { return }
        let dark = panel.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        guard ringDark != dark || ringSolid != solid else { return }
        ringDark = dark; ringSolid = solid
        rings.refreshAppearance(dark:dark,solid:solid)
    }
    private func resize() {
        guard let p = panel,let screen = presentationScreen,let c = content else { return }
        let width: CGFloat = min(380,screen.visibleFrame.width-16)
        if abs(p.frame.width-width) > 0.5 { p.setContentSize(NSSize(width:width,height:max(180,p.frame.height))) }
        p.contentView?.layoutSubtreeIfNeeded()
        let size = CGSize(width:width,height:max(180,c.fittingSize.height+(presentationNotch == nil ? 24 : 28)))
        let frame = ControlCenterPlacement.frame(screen:screen.frame,visible:screen.visibleFrame,size:size,notch:presentationNotch,anchor:anchor)
        if p.frame != frame { p.setFrame(frame,display:true) }
        surface?.refreshAppearance(); updateRingAppearance()
    }
    func close(restoreHUD: Bool = true) {
        openWork?.cancel(); openWork = nil; closeWork?.cancel(); closeWork = nil
        guard let old = panel else { return }
        generation += 1
        brightnessLease.cancel()
        blockedUntilExit = hoverTarget?.2.contains(NSEvent.mouseLocation) == true
        mediaCard?.releaseResources(); mediaCard = nil
        panel = nil; old.orderOut(nil); old.close()
        if let token = mediaToken { SpatialDockMediaService.shared.unsubscribe(token) }; mediaToken = nil
        if let token = batteryToken { NotificationCenter.default.removeObserver(token) }; batteryToken = nil
        provider?.onChange = nil; provider?.stop(); provider = nil
        content = nil; surface = nil; rings = nil; ringDark = nil; ringSolid = nil; brightnessRows = nil; dimmingButton = nil; mediaRow = nil; shelfButton = nil; transferButton = nil
        battery = nil; track = nil; adjustments.removeAll()
        if live { DynamicIslandHUD.shared.setControlCenterPresented(false,restore:restoreHUD); syncPressure(); syncMonitors() }
    }
    // Isolated native layout QA: same panel and production views, synthetic
    // telemetry; no readers, listeners, hardware setters or user app actions.
    func presentFixture(screen: NSScreen, notch: IslandNotchGeometry?, appearance: NSAppearance?,
                        displays: [DisplayBrightnessService.Display]) -> NSPanel? {
        usage = .init(cpu: 35, memory: 62, gpu: 19, memoryPressure: .normal)
        open(screen:screen,notch:notch,anchor:nil,pinned:true,live:false)
        panel?.appearance = appearance
        if let rows = brightnessRows { populateBrightness(displays, rows:rows) }
        return panel
    }
    var fixtureContent: NSView? { content }
    var fixtureSurface: ReadableLiquidGlassCapsuleView? { surface }
    func fixtureMedia(_ track: SpatialMediaTrack?) { guard !live else { return }; updateMedia(track) }

    func stop() {
        DynamicIslandHUD.shared.cancelNotchPeek()
        deepDimming.clearAll()
        if let lockObserver { DistributedNotificationCenter.default().removeObserver(lockObserver);self.lockObserver=nil }
        inactive = true; close(restoreHUD:false)
        for t in observerTokens { NotificationCenter.default.removeObserver(t) }; observerTokens.removeAll()
        for t in workspaceTokens { NSWorkspace.shared.notificationCenter.removeObserver(t) }; workspaceTokens.removeAll()
        syncPressure(); syncMonitors()
    }
    @objc private func openSettings() { close(); actions?.settings() }
    @objc private func openFiles() { close(); actions?.main() }
    @objc private func openSearch() { close(); actions?.search() }
    @objc private func openClipboard() { close(); actions?.clipboard() }
    @objc private func openShelf() { let p = provider; close(); p?.open(.shelf) }
    @objc private func openTransfers() { let p = provider; close(); p?.open(.transfer) }
    @objc private func moreActions(_ sender: NSButton) {
        guard let window = sender.window, let menu = actions?.menu() else { return }
        let location = window.convertToScreen(sender.convert(sender.bounds,to:nil)).origin
        close()
        menu.popUp(positioning:nil,at:location,in:nil)
    }
}

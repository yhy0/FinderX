import AppKit
import CoreGraphics

/// The optional low segment is software shading, not a luminance sensor.
/// Hardware remains first: 15–100% spans the entire hardware 0–100% range.
/// The lowest 15% holds hardware at its minimum and gradually attenuates
/// output. A bounded floor always leaves some visual information available.
enum DisplayDeepDimmingPolicy {
    static let boundary = 0.15
    static let maximumShade = 0.88
    static let verifiedHardwareFloor = 0.01
    struct Plan: Equatable {
        let hardware: Double
        let shade: Double
    }
    static func supports(_ display: DisplayBrightnessService.Display) -> Bool {
        guard !display.builtIn,display.level != nil,case .ddc = display.route else { return false }
        return true
    }
    static func plan(_ level: Double, enabled: Bool) -> Plan? {
        guard level.isFinite else { return nil }
        let level = min(1,max(0,level))
        guard enabled else { return Plan(hardware:level,shade:0) }
        if level < boundary {
            return Plan(hardware:0,shade:maximumShade*(1-level/boundary))
        }
        return Plan(hardware:(level-boundary)/(1-boundary),shade:0)
    }
    static func validShade(_ requested: Double, hardware: Double) -> Double {
        guard requested.isFinite,hardware.isFinite,hardware >= 0,
              hardware <= verifiedHardwareFloor+0.000001 else { return 0 }
        return min(maximumShade,max(0,requested))
    }
    static func slider(hardware:Double, shade:Double, enabled:Bool) -> Double {
        let h = min(1,max(0,hardware.isFinite ? hardware : 0))
        guard enabled else { return h }
        let shade = validShade(shade,hardware:h)
        if shade > 0 { return boundary*(1-shade/maximumShade) }
        return boundary+(1-boundary)*h
    }
}

/// Process-owned, click-through shade. Unlike changing the system gamma
/// table, a crash or forced exit cannot leave a persistent altered profile.
/// Only external screens with a verified DDC readback are eligible.
@MainActor
final class DisplayDeepDimmingService {
    private final class ShadePanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private struct Entry {
        let identity: String
        let topology: UInt64
        let panel: NSPanel
        let alpha: Double
    }
    private var entries: [UInt32:Entry] = [:]

    func shade(for display: DisplayBrightnessService.Display) -> Double {
        guard let entry=entries[display.id] else { return 0 }
        guard entry.identity == display.identity,entry.topology == display.topology,
              DisplayDeepDimmingPolicy.supports(display),
              DisplayDeepDimmingPolicy.validShade(entry.alpha,hardware:display.level ?? 1) > 0,
              entry.panel.isVisible else {
            clear(display.id); return 0
        }
        return entry.alpha
    }

    /// A fresh hardware confirmation is mandatory. The panel must cover the
    /// exact physical display and must not cover the recovery control center.
    @discardableResult
    func apply(_ display: DisplayBrightnessService.Display, hardware:Double, shade:Double) -> Double {
        let alpha = DisplayDeepDimmingPolicy.validShade(shade,hardware:hardware)
        guard alpha > 0, DisplayDeepDimmingPolicy.supports(display),
              DisplayBrightnessService.identity(display.id) == display.identity,
              DisplayBrightnessService.shared.isCurrent(display),
              let screen=NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id
              }),!screen.frame.isEmpty else {
            clear(display.id); return 0
        }
        let panel: NSPanel
        if let existing=entries[display.id],existing.identity==display.identity,existing.topology==display.topology {
            panel=existing.panel
        } else {
            clear(display.id)
            panel=Self.makePanel(frame:screen.frame)
        }
        panel.setFrame(screen.frame,display:false)
        panel.alphaValue=alpha
        panel.orderFrontRegardless()
        guard panel.isVisible,panel.frame==screen.frame else {
            panel.orderOut(nil);panel.close();entries.removeValue(forKey:display.id);return 0
        }
        entries[display.id]=Entry(identity:display.identity,topology:display.topology,panel:panel,alpha:alpha)
        return alpha
    }

    /// The recovery UI stays above the shade, mouse/keyboard never go to it,
    /// and its lifetime is bound to this process. No gamma/profile/HDR writes.
    static func makePanel(frame:CGRect) -> NSPanel {
        let panel=ShadePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false
        panel.hidesOnDeactivate=false
        panel.isOpaque=true
        panel.backgroundColor = .black
        panel.hasShadow=false
        panel.ignoresMouseEvents=true
        panel.level=NSWindow.Level(rawValue:NSWindow.Level.mainMenu.rawValue-1)
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView?.setAccessibilityElement(false)
        return panel
    }

    func reconcile(_ displays:[DisplayBrightnessService.Display]) {
        let snapshot=Dictionary(displays.map{($0.id,$0)},uniquingKeysWith:{ first,_ in first })
        for id in Array(entries.keys) {
            guard let display=snapshot[id] else { clear(id);continue }
            _ = shade(for:display)
        }
    }
    func clear(_ id:UInt32) {
        guard let entry=entries.removeValue(forKey:id) else { return }
        entry.panel.orderOut(nil);entry.panel.close()
    }
    func clearAll() {
        for id in Array(entries.keys) { clear(id) }
    }
}

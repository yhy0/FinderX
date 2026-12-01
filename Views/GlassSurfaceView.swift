import AppKit
import Foundation

/// Shared glass surface component used by both the left sidebar and all 4 file panes.
/// Uses runtime lookup for macOS 26+ NSGlassEffectView so it compiles cleanly on macOS 15 SDKs (GitHub Actions)
/// while still rendering native Liquid Glass on macOS 26+ and falling back to NSVisualEffectView on macOS 13-15.
final class GlassSurfaceView: NSView {
    private var effectView: NSView?
    private let tintOverlay = NSView()
    private var currentCornerRadius: CGFloat
    private let isSidebar: Bool

    init(cornerRadius: CGFloat = 0, isSidebar: Bool = false) {
        self.currentCornerRadius = cornerRadius
        self.isSidebar = isSidebar
        super.init(frame: .zero)
        wantsLayer = true
        tintOverlay.wantsLayer = true
        tintOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tintOverlay)
        NSLayoutConstraint.activate([
            tintOverlay.topAnchor.constraint(equalTo: topAnchor),
            tintOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            tintOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintOverlay.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        applyCurrentSettings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyCurrentSettings() {
        let material = AppSettings.shared.backgroundMaterial
        let clarity = AppSettings.shared.glassTranslucency

        effectView?.removeFromSuperview()
        effectView = nil

        switch material {
        case .liquidGlass:
            if #available(macOS 26.0, *),
               let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
                let glass = glassClass.init(frame: .zero)
                if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                    glass.setValue(NSNumber(value: Double(currentCornerRadius)), forKey: "cornerRadius")
                }
                if glass.responds(to: NSSelectorFromString("setStyle:")) {
                    glass.setValue(NSNumber(value: clarity > 0.65 ? 1 : 0), forKey: "style")
                }
                effectView = glass
            } else {
                effectView = makeFrostedView()
            }
            let veilAlpha = max(0.0, min(0.75, (1.0 - clarity) * 0.72))
            tintOverlay.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(veilAlpha).cgColor

        case .frostedGlass:
            effectView = makeFrostedView()
            let veilAlpha = max(0.0, min(0.75, (1.0 - clarity) * 0.70))
            tintOverlay.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(veilAlpha).cgColor

        case .solid:
            tintOverlay.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }

        if let ev = effectView {
            ev.translatesAutoresizingMaskIntoConstraints = false
            addSubview(ev, positioned: .below, relativeTo: tintOverlay)
            NSLayoutConstraint.activate([
                ev.topAnchor.constraint(equalTo: topAnchor),
                ev.bottomAnchor.constraint(equalTo: bottomAnchor),
                ev.leadingAnchor.constraint(equalTo: leadingAnchor),
                ev.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        }
    }

    private func makeFrostedView() -> NSVisualEffectView {
        let vfx = NSVisualEffectView()
        vfx.material = isSidebar ? .sidebar : .hudWindow
        vfx.blendingMode = .behindWindow
        vfx.state = .followsWindowActiveState
        return vfx
    }
}

import AppKit
import Foundation

/// Shared glass surface component used by both the left sidebar and all 4 file panes.
/// Supports macOS 26+ native Liquid Glass (NSGlassEffectView), macOS 13+ Frosted Glass (NSVisualEffectView),
/// and Solid background, plus live translucency/tint intensity adjustment.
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
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView()
                glass.cornerRadius = currentCornerRadius
                glass.style = clarity > 0.65 ? .clear : .regular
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

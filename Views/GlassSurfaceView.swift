import AppKit
import Foundation

/// Continuous backdrop behind the workspace and window toolbar.
/// Uses runtime lookup for macOS 26+ NSGlassEffectView so it compiles cleanly on macOS 15 SDKs (GitHub Actions)
/// while still rendering native Liquid Glass on macOS 26+ and falling back to NSVisualEffectView on macOS 13-15.
final class GlassSurfaceView: NSView {
    private var effectView: NSView?
    private let tintOverlay = NSView()
    private var fullScreen = false
    private var appliedMaterial: AppBackgroundMaterial?
    private var appliedClarity: CGFloat?

    init() {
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
        guard material != appliedMaterial || clarity != appliedClarity else { return }
        if material != appliedMaterial {
            installEffect(for: material)
        }
        appliedMaterial = material
        appliedClarity = clarity
        updateBackdrop()
    }

    func setFullScreen(_ fullScreen: Bool) {
        guard self.fullScreen != fullScreen else { return }
        self.fullScreen = fullScreen
        updateBackdrop()
    }

    func setEffectHidden(_ hidden: Bool) {
        effectView?.isHidden = hidden
        tintOverlay.isHidden = hidden
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackdrop()
    }

    static func makeNativeEffect(
        cornerRadius: CGFloat, content: NSView? = nil, usesClearStyle: Bool = false
    ) -> NSView? {
        guard #available(macOS 26, *),
              let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type else { return nil }
        let glass = glassClass.init(frame: .zero)
        if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
            glass.setValue(NSNumber(value: Double(cornerRadius)), forKey: "cornerRadius")
        }
        if usesClearStyle, glass.responds(to: NSSelectorFromString("setStyle:")) {
            glass.setValue(NSNumber(value: 1), forKey: "style")
        }
        if let content {
            guard glass.responds(to: NSSelectorFromString("setContentView:")) else { return nil }
            glass.setValue(content, forKey: "contentView")
        }
        return glass
    }

    private func installEffect(for material: AppBackgroundMaterial) {
        effectView?.removeFromSuperview()
        effectView = nil

        switch material {
        case .liquidGlass:
            effectView = Self.makeNativeEffect(cornerRadius: 0) ?? NSVisualEffectView()
        case .frostedGlass:
            effectView = NSVisualEffectView()
        case .solid:
            break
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

    private func updateBackdrop() {
        guard let material = appliedMaterial, let clarity = appliedClarity else { return }
        if let frosted = effectView as? NSVisualEffectView {
            frosted.material = fullScreen ? .windowBackground : .underWindowBackground
            frosted.blendingMode = fullScreen ? .withinWindow : .behindWindow
            frosted.state = .followsWindowActiveState
        } else if let glass = effectView, glass.responds(to: NSSelectorFromString("setStyle:")) {
            glass.setValue(NSNumber(value: clarity > 0.65 ? 1 : 0), forKey: "style")
        }
        let opacity: CGFloat
        if material == .solid {
            opacity = 1
        } else if fullScreen {
            opacity = 0.84 + (1 - clarity) * 0.14
        } else {
            opacity = 0.52 + (1 - clarity) * 0.43
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tintOverlay.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(opacity).cgColor
        }
        effectView?.needsDisplay = true
    }
}

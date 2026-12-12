import AppKit
import Foundation
import ScreenSaver

// MARK: - Minimal Shared Shims for Standalone `.saver` Bundle

func L(_ zh: String, _ en: String) -> String {
    let preferred = Locale.preferredLanguages.first ?? "zh"
    return preferred.hasPrefix("zh") ? zh : en
}

// MARK: - Native macOS ScreenSaverView ("Finder X 桌宠世界")

@objc(FinderXPetWorldScreenSaverView)
@MainActor
final class FinderXPetWorldScreenSaverView: ScreenSaverView {
    private var worldView: PixelPetWorldCanvasView?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 20.0
        setupWorldView(isPreview: isPreview)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        animationTimeInterval = 1.0 / 20.0
        setupWorldView(isPreview: false)
    }

    private func setupWorldView(isPreview: Bool) {
        let themes: [PixelPetTheme] = isPreview
            ? Array(PixelPetTheme.allCases.prefix(8))
            : PixelPetTheme.allCases
        let view = PixelPetWorldCanvasView(
            frame: bounds,
            themes: themes,
            isPrimary: true,
            autoTriggered: true,
            isScreenSaverMode: true,
            isPreview: isPreview,
            onRequestClose: {}
        )
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        worldView = view
    }

    override func animateOneFrame() {
        super.animateOneFrame()
        worldView?.stepWorld()
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }
}

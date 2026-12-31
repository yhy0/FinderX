import AppKit
import Foundation

// MARK: - Appearance & Tracking Helpers

extension NSAppearanceCustomization {
    /// Unified light/dark appearance check across all views and windows.
    var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

extension NSView {
    /// Replaces an existing tracking area with a fresh bounds-sized tracking area.
    func refreshTrackingArea(
        _ storage: inout NSTrackingArea?,
        options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
        owner: Any? = nil
    ) {
        if let existing = storage {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: options,
            owner: owner ?? self,
            userInfo: nil
        )
        addTrackingArea(area)
        storage = area
    }
}

// MARK: - SDK-independent native control shape

/// AppKit's public Objective-C borderShape property arrived on different
/// control classes at different SDK versions. A runtime availability check
/// alone cannot compile an accessor missing from the selected SDK.
/// NSControlBorderShapeCapsule is 1 in the public SDK header. Keep the
/// existing AppKit bezel on systems where the selector is not exposed.
@MainActor
enum NativeControlShape {
    private static let setter = NSSelectorFromString("setBorderShape:")
    private static let getter = NSSelectorFromString("borderShape")
    private static let capsuleRawValue = 1

    @discardableResult
    static func applyCapsule(to control: NSControl) -> Bool {
        guard control.responds(to: setter), control.responds(to: getter) else { return false }
        control.setValue(NSNumber(value: capsuleRawValue), forKey: "borderShape")
        return true
    }
}

// MARK: - Design System Tokens

enum LiquidGlassTokens {
    /// Corner radius tokens and concentric derivation helpers across the app.
    enum Radius {
        static let small: CGFloat = 6
        static let card: CGFloat = 10

        static let largePanel: CGFloat = 26
        static let primaryPanel: CGFloat = 22
        static let popover: CGFloat = 20
        static let menu: CGFloat = 14
        static let sectionCard: CGFloat = 14

        /// Derives an inner corner radius concentric with `outer` when inset by `inset`.
        static func concentric(outer: CGFloat, inset: CGFloat, min minimum: CGFloat = 4) -> CGFloat {
            max(minimum, outer - inset)
        }

        /// Full capsule corner radius for a rectangle of `size`.
        static func capsule(_ size: CGSize) -> CGFloat {
            max(0, min(size.width, size.height) / 2)
        }
    }

    /// Semantic spacing scale: short label/icon relationships, controls in
    /// one group, adjacent rows/cards, panel internals and major sections.
    /// Preserve measured platform-native insets, dense list rhythm and
    /// intentional optical corrections rather than rounding them globally.
    enum Spacing {
        static let tight: CGFloat = 4
        static let menuInset: CGFloat = 6
        static let control: CGFloat = 8
        static let related: CGFloat = 12
        static let inset: CGFloat = 16
        static let section: CGFloat = 24
    }

    /// Concentric container geometry describing an outer surface, its inner
    /// padding/inset, derived inner corner radius, and optional content alignment spine.
    struct ContainerGeometry: Equatable {
        let outerRadius: CGFloat
        let inset: CGFloat
        let minimumInnerRadius: CGFloat
        let contentInset: CGFloat

        init(
            outerRadius: CGFloat,
            inset: CGFloat,
            minimumInnerRadius: CGFloat = 4,
            contentInset: CGFloat = 0
        ) {
            self.outerRadius = outerRadius
            self.inset = inset
            self.minimumInnerRadius = minimumInnerRadius
            self.contentInset = contentInset
        }

        var innerRadius: CGFloat {
            Radius.concentric(outer: outerRadius, inset: inset, min: minimumInnerRadius)
        }

        /// Distance from the container's leading/trailing edge to the shared content alignment spine.
        var contentSpine: CGFloat {
            inset + contentInset
        }

        /// Derives a nested child container geometry starting from this container's `innerRadius`.
        func nested(inset childInset: CGFloat, minimumInnerRadius: CGFloat = 4, contentInset: CGFloat = 0) -> ContainerGeometry {
            ContainerGeometry(
                outerRadius: innerRadius,
                inset: childInset,
                minimumInnerRadius: minimumInnerRadius,
                contentInset: contentInset
            )
        }
    }

    /// 3-tier typography scale (secondary, body, display title).
    enum FontSize {
        static let secondary: CGFloat = 11
        static let body: CGFloat = 13
        static let title: CGFloat = 22
    }

    /// Opaque secondary ink for essential small text on translucent cards.
    /// AppKit secondary/tertiaryLabelColor blends into the already-translucent
    /// backdrop; a composed low-contrast label is not a disabled control.
    /// Resolve lazily per view appearance so Light/Dark changes stay live.
    static let readableSecondaryText = NSColor(name: nil) { appearance in
        if let match = appearance.bestMatch(from:[.accessibilityHighContrastDarkAqua,.accessibilityHighContrastAqua,.darkAqua,.aqua]),
           match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua {
            return .labelColor
        }
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(srgbRed: dark ? 0.80 : 0.31, green: dark ? 0.80 : 0.31,
                       blue: dark ? 0.80 : 0.31, alpha: 1)
    }

    /// Semantic small-text ink. Raw system tint is excellent for icons and
    /// accents, but can be too light for text on pearl/frosted glass.
    /// Status text also carries an explicit word/symbol; hue is never the
    /// only indication. Keep the same tones across independent windows.
    enum SemanticTextTone { case destructive, success, warning }
    static func semanticText(_ tone: SemanticTextTone) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua
            switch (tone,dark) {
            case (.destructive,false): return NSColor(srgbRed:0.63,green:0.09,blue:0.09,alpha:1)
            case (.destructive,true):  return NSColor(srgbRed:1,green:0.62,blue:0.58,alpha:1)
            case (.success,false):     return NSColor(srgbRed:0.10,green:0.37,blue:0.19,alpha:1)
            case (.success,true):      return NSColor(srgbRed:0.46,green:0.87,blue:0.55,alpha:1)
            case (.warning,false):     return NSColor(srgbRed:0.57,green:0.26,blue:0.02,alpha:1)
            case (.warning,true):      return NSColor(srgbRed:1,green:0.68,blue:0.31,alpha:1)
            }
        }
    }

    /// Unified single accent color across progress bars, trend lines, and primary highlights.
    static var cyanAccent: NSColor { .controlAccentColor }

    static func cardFillColor(isDark: Bool, darkAlpha: CGFloat = 0.065, lightAlpha: CGFloat = 0.22) -> NSColor {
        let material = AppSettings.shared.backgroundMaterial
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if material == .solid || reduceTransparency {
            return isDark
                ? NSColor(srgbRed: 0.14, green: 0.15, blue: 0.18, alpha: 0.96)
                : NSColor.white
        }
        let clarity = AppSettings.shared.glassTranslucency
        if isDark {
            // Subtle luminous white glass veil (matches macOS dark Settings / Control Center grouped cards)
            // instead of a heavy charcoal slab that blocks the underlying Liquid Glass backdrop.
            let delta = (0.55 - clarity) * 0.05
            let effectiveAlpha = min(0.11, max(0.04, darkAlpha + delta))
            return NSColor.white.withAlphaComponent(effectiveAlpha)
        } else {
            // Keep light-mode cards airy and luminous over the Liquid Glass workspace backdrop
            // instead of stacking a heavy milky-white veil that reads as flat/grayish over wallpaper.
            let delta = (0.55 - clarity) * 0.36
            let effectiveAlpha = min(0.46, max(0.10, lightAlpha + delta))
            return NSColor.white.withAlphaComponent(effectiveAlpha)
        }
    }

    static func cardBorderColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(0.13)
            : NSColor.black.withAlphaComponent(0.065)
    }

    static func cardTopSpecularColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(0.16)
            : NSColor.white.withAlphaComponent(0.62)
    }

    static func progressTrackColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(0.12)
            : NSColor.black.withAlphaComponent(0.10)
    }

    /// Subordinate resource-status inset over the Dock's native glass. No second
    /// backdrop filter: a translucent pearl/slate tint lets the primary
    /// rail's optical material show through, with legible foreground ink.
    struct DockActivitySurface {
        let dark: Bool
        let solid: Bool
        var shell: NSColor {
            dark ? NSColor(srgbRed: 0.12, green: 0.14, blue: 0.17, alpha: solid ? 1 : 0.81)
                 : NSColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: solid ? 1 : 0.76)
        }
        var border: NSColor {
            dark ? NSColor.white.withAlphaComponent(solid ? 0.56 : 0.18)
                 : NSColor.white.withAlphaComponent(solid ? 0.75 : 0.52)
        }
        var primary: NSColor {
            dark ? NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1)
                 : NSColor(srgbRed: 0.10, green: 0.14, blue: 0.20, alpha: 1)
        }
        var secondary: NSColor {
            readable(primary.blended(withFraction: 0.16,of: dark ? .black : .white) ?? primary)
        }
        /// Worst-case black/white rail, including arbitrary wallpaper.
        var worstBackdrop: NSColor {
            let c = shell
            let a = c.alphaComponent
            let backdrop: CGFloat = dark ? 1 : 0
            return NSColor(srgbRed: c.redComponent*a+backdrop*(1-a),
                           green: c.greenComponent*a+backdrop*(1-a),
                           blue: c.blueComponent*a+backdrop*(1-a), alpha: 1)
        }
        func readable(_ color: NSColor, minimum: CGFloat = 5) -> NSColor {
            let bg = Self.luminance(worstBackdrop)
            // Fade chromatic ink toward the corresponding achromatic pole,
            // not slate blue: this preserves orange, red and green identity
            // when a bright glass surface demands darker ink.
            let pole: CGFloat = dark ? 1 : 0
            let goal = NSColor(srgbRed:pole,green:pole,blue:pole,alpha:1)
            let source = color.usingColorSpace(.sRGB) ?? primary
            func at(_ amount: CGFloat) -> NSColor {
                NSColor(srgbRed:source.redComponent+(goal.redComponent-source.redComponent)*amount,
                        green:source.greenComponent+(goal.greenComponent-source.greenComponent)*amount,
                        blue:source.blueComponent+(goal.blueComponent-source.blueComponent)*amount,alpha:1)
            }
            func passes(_ candidate: NSColor) -> Bool {
                let ink = Self.luminance(candidate)
                return dark ? (ink+0.05)/(bg+0.05) >= minimum : (bg+0.05)/(ink+0.05) >= minimum
            }
            if passes(at(0)) { return at(0) }
            // Keep as much of the source hue as this material permits.
            var low: CGFloat=0, high: CGFloat=1
            for _ in 0..<12 {
                let middle=(low+high)/2
                if passes(at(middle)) { high=middle } else { low=middle }
            }
            return at(high)
        }
        static func luminance(_ color: NSColor) -> CGFloat {
            guard let c = color.usingColorSpace(.sRGB) else { return 0 }
            func linear(_ x: CGFloat) -> CGFloat { x <= 0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4) }
            return 0.2126*linear(c.redComponent)+0.7152*linear(c.greenComponent)+0.0722*linear(c.blueComponent)
        }
    }

    /// Unified shadow / elevation tokens for floating Liquid Glass surfaces and cards.
    struct ShadowStyle {
        let opacity: Float
        let radius: CGFloat
        let offset: CGSize

        func apply(to layer: CALayer?, color: CGColor = NSColor.black.cgColor) {
            guard let layer else { return }
            layer.shadowColor = color
            layer.shadowOpacity = opacity
            layer.shadowRadius = radius
            layer.shadowOffset = offset
        }
    }

    enum Elevation {
        static func floatingPill(isDark: Bool) -> ShadowStyle {
            ShadowStyle(
                opacity: isDark ? 0.34 : 0.12,
                radius: isDark ? 8 : 6,
                offset: CGSize(width: 0, height: -2)
            )
        }

        static func cardIdle(isDark: Bool) -> ShadowStyle {
            ShadowStyle(
                opacity: isDark ? 0.18 : 0.09,
                radius: 5,
                offset: CGSize(width: 0, height: -2)
            )
        }

        static func cardHover(isDark: Bool) -> ShadowStyle {
            ShadowStyle(
                opacity: isDark ? 0.22 : 0.16,
                radius: 10,
                offset: CGSize(width: 0, height: -4)
            )
        }

        static let cardSelected = ShadowStyle(
            opacity: 0.24,
            radius: 8,
            offset: CGSize(width: 0, height: -2)
        )
    }

    /// Split-pane workspace: shared glass bed, rounded pane cards and the
    /// pill grab handle drawn inside the clean glass channel between cards.
    enum SplitPane {
        static let cornerRadius: CGFloat = 14
        static let channel: CGFloat = 8
        static let outerMargin: CGFloat = 8
        static let handleThickness: CGFloat = 4
        static let handleLength: CGFloat = 32
        static let handleDragLength: CGFloat = 40

        private static func isDark(_ appearance: NSAppearance) -> Bool {
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        private static func reduceTransparency() -> Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
        private static func increaseContrast() -> Bool {
            NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        }

        /// Subtle darkening laid over the single window glass so cards read as lifted.
        static let bedTint = NSColor(name: nil) { appearance in
            if reduceTransparency() { return .clear }
            return NSColor.black.withAlphaComponent(isDark(appearance) ? 0.18 : 0.045)
        }
        /// Airy translucent card veil (no nested live blur) so the window Liquid Glass stays visible.
        static let cardFill = NSColor(name: nil) { appearance in
            if reduceTransparency() { return .controlBackgroundColor }
            return NSColor.white.withAlphaComponent(isDark(appearance) ? 0.06 : 0.26)
        }
        /// One physical pixel top specular highlight.
        static let cardTopSpecular = NSColor(name: nil) { appearance in
            NSColor.white.withAlphaComponent(isDark(appearance) ? 0.20 : 0.80)
        }
        /// Whisper-thin perimeter outline; crisp 1pt when contrast is increased.
        static let cardOutline = NSColor(name: nil) { appearance in
            let dark = isDark(appearance)
            if increaseContrast() {
                return dark ? NSColor.white.withAlphaComponent(0.45) : NSColor.black.withAlphaComponent(0.40)
            }
            return dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.07)
        }
        static func cardOutlineWidth(pixelScale: CGFloat) -> CGFloat {
            increaseContrast() ? 1 : 1 / max(1, pixelScale)
        }
        static let handleResting = NSColor(name: nil) { appearance in
            isDark(appearance) ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.14)
        }
        static let handleHover = NSColor(name: nil) { appearance in
            isDark(appearance) ? NSColor.white.withAlphaComponent(0.40) : NSColor.black.withAlphaComponent(0.30)
        }
        /// Active pane rim: neutral specular blended with the accent at ~40%.
        static func activeRim(isDark: Bool, accent: NSColor = .controlAccentColor) -> NSColor {
            let neutral: NSColor = isDark ? .white : .black
            let blended = neutral.blended(withFraction: 0.40, of: accent) ?? accent
            return blended.withAlphaComponent(isDark ? 0.62 : 0.55)
        }
        static let inactiveKeyRim = NSColor(name: nil) { _ in .clear }
    }
}

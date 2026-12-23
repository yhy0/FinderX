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

// MARK: - Design System Tokens

enum LiquidGlassTokens {
    /// 2-tier corner radius tokens across the app.
    enum Radius {
        static let small: CGFloat = 6
        static let card: CGFloat = 10
    }

    /// 3-tier typography scale (secondary, body, display title).
    enum FontSize {
        static let secondary: CGFloat = 11
        static let body: CGFloat = 13
        static let title: CGFloat = 22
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
}

import AppKit

/// One semantic palette for the shelf's actual lifecycle state. The system
/// accent/orange remains the source hue; small foreground text is adjusted
/// to the surface instead of painting the same unreadable RGB on every glass.
enum ShelfCountdownPalette {
    static func nativeTint(for tone: FileShelfCountdownTone) -> NSColor {
        switch tone {
        case .neutral: return .secondaryLabelColor
        case .accent: return .controlAccentColor
        case .warning: return .systemOrange
        }
    }

    /// Preserve the shelf control's existing translucent accent fill/border.
    /// Check the stronger hover fill too so the ink need not flash on hover.
    static func headerInk(for tone: FileShelfCountdownTone, in appearance: NSAppearance) -> NSColor {
        nativeInk(for: tone, in: appearance, fillAlpha: 0.22)
    }

    /// Dynamic colors keep a collapsed/paused shelf correct if appearance or
    /// system accent changes before another countdown tick can arrive.
    static func collapsedInk(for tone: FileShelfCountdownTone) -> NSColor {
        guard tone != .neutral else { return nativeTint(for: .neutral) }
        return NSColor(name: nil) { appearance in
            nativeInk(for: tone, in: appearance, fillAlpha: 0)
        }
    }

    private static func nativeInk(for tone: FileShelfCountdownTone, in appearance: NSAppearance, fillAlpha: CGFloat) -> NSColor {
        guard tone != .neutral else { return nativeTint(for: .neutral) }
        var adjusted: NSColor = .labelColor
        appearance.performAsCurrentDrawingAppearance {
            guard let base = nativeTint(for: tone).usingColorSpace(.sRGB) else { return }
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // Reference envelope slightly beyond the normal light and dark
            // shelf glass backgrounds; arbitrary high-clarity wallpaper may
            // differ. Keep the native materials instead of replacing them.
            let surface: CGFloat = dark ? 0.26 : 0.84
            let rgb = (base.redComponent, base.greenComponent, base.blueComponent)
            let background = (rgb.0 * fillAlpha + surface * (1-fillAlpha),
                              rgb.1 * fillAlpha + surface * (1-fillAlpha),
                              rgb.2 * fillAlpha + surface * (1-fillAlpha))
            // A little headroom for small antialiased glyph rasterization.
            adjusted = contrastInk(rgb, against: background, brighten: dark, target: 5.2)
        }
        return adjusted
    }

    static func dockTint(for tone: FileShelfCountdownTone, over shell: NSColor) -> NSColor? {
        guard tone != .neutral else { return nil }
        guard let base = nativeTint(for: tone).usingColorSpace(.sRGB),
              let shell = shell.usingColorSpace(.sRGB) else { return .white }
        // White behind the translucent blackish capsule is the worst case
        // for contrast of bright text; this also covers its lighter glass.
        let alpha = shell.alphaComponent
        let background = (shell.redComponent * alpha + 1 - alpha,
                          shell.greenComponent * alpha + 1 - alpha,
                          shell.blueComponent * alpha + 1 - alpha)
        return contrastInk((base.redComponent, base.greenComponent, base.blueComponent),
                           against: background, brighten: true, target: 4.5)
    }

    private static func contrastInk(_ rgb: (CGFloat, CGFloat, CGFloat),
                                    against background: (CGFloat, CGFloat, CGFloat),
                                    brighten: Bool, target: CGFloat) -> NSColor {
        let backgroundLuminance = luminance(background)
        // Mix toward black or white by only the amount needed for contrast,
        // retaining the hue even when the native accent is user-customized.
        func mixed(_ fraction: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            let goal: CGFloat = brighten ? 1 : 0
            return (rgb.0 + (goal - rgb.0) * fraction,
                    rgb.1 + (goal - rgb.1) * fraction,
                    rgb.2 + (goal - rgb.2) * fraction)
        }
        func ratio(_ value: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
            let ink = luminance(value)
            // The dark surface requires lighter ink and the light surface
            // darker ink; avoid a false match on the wrong side of the color.
            return brighten ? (ink + 0.05) / (backgroundLuminance + 0.05)
                            : (backgroundLuminance + 0.05) / (ink + 0.05)
        }
        var low: CGFloat = 0
        var high: CGFloat = 1
        if ratio(rgb) >= target { high = 0 }
        else {
            for _ in 0..<10 {
                let fraction = (low + high) / 2
                if ratio(mixed(fraction)) >= target { high = fraction }
                else { low = fraction }
            }
        }
        let color = mixed(high)
        return NSColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1)
    }

    private static func luminance(_ rgb: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }
}

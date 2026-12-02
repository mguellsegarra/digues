import AppKit
import SwiftUI

/// The Mac's default look: the desktop reference's system palette in dark (system accent, grey surfaces) and its
/// classic day palette in light, both without a wallpaper. Used only while the Appearance settings are untouched for
/// the current appearance; any preset, accent, background or chat style the user picks draws its theme instead.
struct MacPalette: Equatable {
    let accent: NSColor
    /// List selection and, in dark, the outgoing bubble.
    let selection: NSColor
    let selectionText: NSColor
    let list: NSColor
    let chat: NSColor
    /// The floating date over the history.
    let datePill: NSColor
    let separator: NSColor
    let text: NSColor
    let secondary: NSColor
    let icon: NSColor
    /// A chat row's message and time: white in dark, grey in light.
    let rowText: NSColor
    /// The pinned chat's pin, lighter than the other row icons.
    let pin: NSColor
    let badge: NSColor
    let mutedBadge: NSColor
    let incoming: NSColor
    let outgoing: NSColor
    let bubbleBorder: NSColor?
    let incomingText: NSColor
    let outgoingText: NSColor
    let incomingMeta: NSColor
    let outgoingMeta: NSColor
    let outgoingCheck: NSColor
    let incomingAccent: NSColor
    let outgoingAccent: NSColor
    let failed: NSColor

    /// No wallpaper: the chat background alone.
    var wallpaper: DiguesTheme.WallpaperPalette {
        .init(kind: .solid, baseBackground: Color(nsColor: chat), meshColors: [], patternIntensity: 0)
    }

    static func reference(isDark: Bool) -> MacPalette {
        isDark ? night(accent: systemAccent) : day
    }

    /// Multicolor hands each app its own accent asset; the reference ships none, so there it draws the system blue.
    private static var systemAccent: NSColor {
        guard UserDefaults.standard.object(forKey: "AppleAccentColor") != nil else { return hex(0x007AFF) }
        return NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? hex(0x007AFF)
    }

    private static func night(accent: NSColor) -> MacPalette {
        let selection = accent.darker(0.2)
        // The chat colour is darker than the #252525 it should show: the window lifts it by about a third on screen.
        return MacPalette(
            accent: accent, selection: selection, selectionText: .white, list: hex(0x282828), chat: hex(0x1C1C1C),
            datePill: hex(0x292A2F),
            separator: hex(0x3D3D3D), text: hex(0xFFFFFF), secondary: hex(0xFFFFFF, 0.55),
            icon: hex(0xFFFFFF, 0.55), rowText: hex(0xF5F5F5), pin: hex(0xB7B7B7), badge: accent, mutedBadge: hex(0xB1C3D5),
            incoming: hex(0x323232),
            outgoing: selection, bubbleBorder: nil, incomingText: hex(0xFFFFFF), outgoingText: hex(0xFFFFFF),
            incomingMeta: hex(0xB1C3D5), outgoingMeta: hex(0xEFFAFF, 0.8), outgoingCheck: hex(0xEFFAFF, 0.8),
            incomingAccent: accent, outgoingAccent: hex(0xFFFFFF), failed: hex(0xFF453A))
    }

    private static let day = MacPalette(
        accent: hex(0x2481CC), selection: hex(0x4C91C7), selectionText: .white, list: hex(0xFFFFFF), chat: hex(0xFFFFFF),
        datePill: hex(0xFFFFFF),
        separator: hex(0xEAEAEA), text: hex(0x000000), secondary: hex(0x999999), icon: hex(0x9E9E9E), rowText: hex(0x999999),
        pin: hex(0x9E9E9E),
        badge: hex(0x4BA3E2), mutedBadge: hex(0xB7B6BD), incoming: hex(0xFFFFFF), outgoing: hex(0xEEFFDE),
        bubbleBorder: hex(0x86A9C9, 0.5), incomingText: hex(0x000000), outgoingText: hex(0x000000),
        incomingMeta: hex(0x999999), outgoingMeta: hex(0x008C09, 0.8), outgoingCheck: hex(0x008C09, 0.8),
        incomingAccent: hex(0x2481CC), outgoingAccent: hex(0x00A700), failed: hex(0xFF3B30))

    private static func hex(_ value: UInt32, _ alpha: Double = 1) -> NSColor { NSColor(Color(hex: value, alpha: alpha)) }
}

extension NSColor {
    /// HSB brightness scaled down by `amount`, the way the reference derives its selection from the accent.
    fileprivate func darker(_ amount: CGFloat) -> NSColor {
        let color = usingColorSpace(.sRGB) ?? self
        return NSColor(
            colorSpace: .sRGB, hue: color.hueComponent, saturation: color.saturationComponent,
            brightness: color.brightnessComponent * (1 - amount), alpha: color.alphaComponent)
    }
}

extension AppearanceStore {
    /// The reference palette while this appearance shows its out-of-the-box theme with nothing customised.
    func macPalette(isDark: Bool, chat: String? = nil) -> MacPalette? {
        let preset = settings.preset(isDark: isDark)
        guard preset == AppearanceSettings().preset(isDark: isDark), theme(preset, chat: chat) == preset.theme else {
            return nil
        }
        return .reference(isDark: isDark)
    }
}

import SwiftUI

public extension Color {
    /// Creates an sRGB `Color` from a 24-bit hexadecimal value (`0xRRGGBB`).
    init(hex: UInt32, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// `0xRRGGBB` in sRGB, alpha dropped; how picked colours are persisted.
    var rgbHex: UInt32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        PlatformColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }
}

extension Color {
    /// Core colours come as "#rrggbb".
    init?(coreHex: String?) {
        guard let coreHex, let value = UInt32(coreHex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else {
            return nil
        }
        self.init(hex: value)
    }
}

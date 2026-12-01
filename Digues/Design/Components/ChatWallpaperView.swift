import SwiftUI

/// Chat wallpaper patterns. Each id tiles the
/// alpha-mask PNG `WallpaperPattern-<id>` from the asset catalog, and falls back to `doodles` without it.
public enum WallpaperPattern {
    public static let defaultId = "doodles"

    /// Gallery order and VoiceOver labels; each id has a matching image set.
    private static let patterns: [(id: String, name: LocalizedStringResource)] = [
        (defaultId, "Doodle pattern"), ("cats", "Cat pattern"), ("space", "Space pattern"), ("food", "Food pattern"),
        ("travel", "Travel pattern"), ("music", "Music pattern"), ("botanical", "Botanical pattern"),
        ("ocean", "Ocean pattern"), ("mediterranean", "Mediterranean pattern"), ("geometric", "Geometric pattern"),
    ]
    public static let ids = patterns.map(\.id)

    static func label(for id: String) -> String {
        String(localized: patterns.first { $0.id == id }?.name ?? "Doodle pattern")
    }

    /// The ids that can actually be drawn (their image is in the bundle).
    public static var available: [String] { ids.filter { resolvedId($0) == $0 } }

    /// The tile image for `id`, or for `doodles` when `id` has none.
    public static func tile(for id: String) -> UIImage? {
        guard let cg = UIImage(named: "WallpaperPattern-\(resolvedId(id))")?.cgImage else { return nil }
        // Every tile repeats every `tileSize` points, whatever its pixel size, so icons keep one scale.
        return UIImage(cgImage: cg, scale: CGFloat(cg.width) / tileSize, orientation: .up)
    }

    /// Side of one repeat of an image tile, in points.
    static let tileSize: CGFloat = 300

    /// `id` when it can be drawn, otherwise `doodles`.
    public static func resolvedId(_ id: String) -> String {
        UIImage(named: "WallpaperPattern-\(id)") == nil ? defaultId : id
    }
}

/// Original chat wallpaper combining an iOS 26 `MeshGradient` with a seamless line-art tile.
///
/// - Positive `patternIntensity` (Classic): translucent dark line-art composited over the sage/cream mesh.
/// - Negative `patternIntensity` (Night / Night Blue): near-black base with the colorful mesh shining through the line-art.
/// - `.solid` kind (Day): clean solid background. `.gradient`: the mesh alone. `.photo`: a library photo.
public struct ChatWallpaperView: View {
    @Environment(\.diguesTheme) private var theme

    private let wallpaperOverride: DiguesTheme.WallpaperPalette?
    private let phase: Double

    public init(
        wallpaper: DiguesTheme.WallpaperPalette? = nil,
        phase: Double = 0
    ) {
        self.wallpaperOverride = wallpaper
        self.phase = phase
    }

    public var body: some View {
        let palette = wallpaperOverride ?? theme.wallpaper

        Group {
            switch palette.kind {
            case .solid:
                palette.baseBackground
            case .gradient:
                meshLayer(colors: palette.meshColors)
            case .photo(let image, let blurred, let dimmed):
                // A clear rectangle sizes the layer; the photo fills it and is cropped, never stretched.
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: blurred ? 16 : 0, opaque: true)
                    }
                    .overlay { if dimmed { Color.black.opacity(0.35) } }
                    .clipped()
            case .meshWithPattern:
                if palette.patternIntensity >= 0 {
                    positiveComposite(palette: palette)
                } else {
                    negativeComposite(palette: palette)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func positiveComposite(palette: DiguesTheme.WallpaperPalette) -> some View {
        let lineOpacity = min(0.28, abs(palette.patternIntensity) * 0.28)
        return ZStack {
            meshLayer(colors: palette.meshColors)
            PatternLayer(id: palette.patternId, color: Color(hex: 0x1A3326))
                .opacity(lineOpacity)
                .blendMode(.multiply)
        }
    }

    private func negativeComposite(palette: DiguesTheme.WallpaperPalette) -> some View {
        // The gradient shows through an inverted pattern at alpha |intensity|.
        let lineOpacity = abs(palette.patternIntensity)
        return ZStack {
            palette.baseBackground

            meshLayer(colors: palette.meshColors)
                .mask {
                    PatternLayer(id: palette.patternId, color: .white)
                }
                .opacity(lineOpacity)
        }
    }

    private func meshLayer(colors: [Color]) -> some View {
        let c0 = colors.indices.contains(0) ? colors[0] : .gray
        let c1 = colors.indices.contains(1) ? colors[1] : c0
        let c2 = colors.indices.contains(2) ? colors[2] : c1
        let c3 = colors.indices.contains(3) ? colors[3] : c2

        let centerX = Float(0.46 + 0.06 * sin(phase))
        let centerY = Float(0.44 + 0.06 * cos(phase))

        return MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                [0.0, 0.5], [centerX, centerY], [1.0, 0.5],
                [0.0, 1.0], [0.5, 1.0], [1.0, 1.0],
            ],
            colors: [
                c0, c1, c2,
                c1, c3, c0,
                c2, c0, c3,
            ],
            smoothsColors: true
        )
    }
}

// MARK: - Pattern Layer

/// One pattern in one colour: an image tile used as a mask.
private struct PatternLayer: View {
    let id: String
    let color: Color

    var body: some View {
        if let tile = WallpaperPattern.tile(for: id) {
            color.mask { Image(uiImage: tile).resizable(resizingMode: .tile) }
        }
    }
}

// MARK: - Previews

#Preview("Light (Classic)") {
    ChatWallpaperView()
        .preferredColorScheme(.light)
}

#Preview("Dark (Night)") {
    ChatWallpaperView()
        .preferredColorScheme(.dark)
}

#Preview("Night Blue") {
    ChatWallpaperView()
        .diguesTheme(.nightBlue)
}

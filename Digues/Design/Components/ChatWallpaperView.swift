import SwiftUI

extension WallpaperPattern {
    /// The tile image for `id`, or for `doodles` when `id` has none.
    public static func tile(for id: String) -> UIImage? {
        guard let cg = UIImage(named: "WallpaperPattern-\(resolvedId(id))")?.cgImage else { return nil }
        // Every tile repeats every `tileSize` points, whatever its pixel size, so icons keep one scale.
        return UIImage(cgImage: cg, scale: CGFloat(cg.width) / tileSize, orientation: .up)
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
                gradientLayer(palette: palette)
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

    @ViewBuilder
    private func gradientLayer(palette: DiguesTheme.WallpaperPalette) -> some View {
        if palette.patternId == NewDesignWallpaperCatalog.grainPatternId {
            let colors = palette.meshColors.isEmpty ? [palette.baseBackground] : palette.meshColors
            Group {
                if colors.count >= 4 {
                    meshLayer(colors: colors)
                } else {
                    LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                }
            }
            .overlay {
                if palette.patternIntensity > 0 {
                    Image(uiImage: Self.grainTile)
                        .resizable(resizingMode: .tile)
                        .opacity(palette.patternIntensity)
                }
            }
        } else if palette.meshColors.count == 2 && palette.patternId.isEmpty {
            LinearGradient(colors: palette.meshColors, startPoint: .top, endPoint: .bottom)
        } else {
            meshLayer(colors: palette.meshColors)
        }
    }

    private static let grainTile: UIImage = makeGrainTile()

    private static func makeGrainTile() -> UIImage {
        let size = 128
        let bytesPerPixel = 4
        let bytesPerRow = size * bytesPerPixel
        var pixels = [UInt8](repeating: 255, count: size * bytesPerRow)

        // Deterministic SplitMix64 bipolar premultiplied-alpha grain stays visible on Light, Dark, and OLED canvases.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            let u = Int(truncatingIfNeeded: z >> 56) & 0xFF
            if u < 128 {
                let alpha = UInt8(min(255, (128 - u) * 2))
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = alpha
            } else {
                let alpha = UInt8(min(255, (u - 128) * 2))
                pixels[i] = alpha
                pixels[i + 1] = alpha
                pixels[i + 2] = alpha
                pixels[i + 3] = alpha
            }
        }

        let data = Data(pixels)
        guard
            let provider = CGDataProvider(data: data as CFData),
            let cgImage = CGImage(
                width: size,
                height: size,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        else {
            return UIImage()
        }
        // @3x native pixel scale avoids chunky blotches on Light canvases while keeping fine mineral grain on OLEDs.
        return UIImage(cgImage: cgImage, scale: 3.0, orientation: .up)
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

import SwiftUI

/// Chat wallpaper patterns. `default` is the procedural line-art tile below; every other id tiles the
/// alpha-mask PNG `WallpaperPattern-<id>` from the asset catalog, and falls back to `default` without it.
public enum WallpaperPattern {
    public static let defaultId = "default"

    /// Every pattern, in gallery order. Add an id here and its `WallpaperPattern-<id>` image set.
    public static let ids = [
        defaultId, "doodles", "cats", "space", "food", "travel", "music", "botanical", "ocean", "mediterranean",
        "geometric",
    ]

    /// The ids that can actually be drawn (their image is in the bundle).
    public static var available: [String] { ids.filter { resolvedId($0) == $0 } }

    /// The tile image, or nil for the procedural `default` tile.
    public static func tile(for id: String) -> UIImage? {
        guard id != defaultId, let image = UIImage(named: "WallpaperPattern-\(id)"), let cg = image.cgImage else { return nil }
        // Every tile repeats every `tileSize` points, whatever its pixel size, so icons keep one scale.
        return UIImage(cgImage: cg, scale: CGFloat(cg.width) / tileSize, orientation: .up)
    }

    /// Side of one repeat of an image tile, in points.
    static let tileSize: CGFloat = 300

    /// `id` when it can be drawn, otherwise `default`.
    public static func resolvedId(_ id: String) -> String {
        tile(for: id) == nil ? defaultId : id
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

/// One pattern in one colour: an image tile used as a mask, or the procedural tile.
private struct PatternLayer: View {
    let id: String
    let color: Color

    var body: some View {
        if let tile = WallpaperPattern.tile(for: id) {
            color.mask { Image(uiImage: tile).resizable(resizingMode: .tile) }
        } else {
            OriginalLineArtCanvas(strokeColor: color)
        }
    }
}

// MARK: - Original Line-Art Tile Canvas

private struct OriginalLineArtCanvas: View {
    let strokeColor: Color

    private static let tileSize: CGFloat = 175

    var body: some View {
        Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, size in
            let tile = Self.tileSize
            let cols = Int(ceil(size.width / tile)) + 2
            let rows = Int(ceil(size.height / tile)) + 1
            let strokeStyle = StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)

            for row in 0..<rows {
                let halfDropOffset: CGFloat = row.isMultiple(of: 2) ? 0 : -tile * 0.5
                for col in 0..<cols {
                    let origin = CGPoint(
                        x: CGFloat(col) * tile + halfDropOffset,
                        y: CGFloat(row) * tile
                    )
                    drawTile(in: &context, at: origin, color: strokeColor, style: strokeStyle)
                }
            }
        }
    }

    private func drawTile(
        in context: inout GraphicsContext,
        at origin: CGPoint,
        color: Color,
        style: StrokeStyle
    ) {
        let shading = GraphicsContext.Shading.color(color)

        // Band 1: speech bubble, padlock, paper plane.
        drawMotif(in: &context, at: origin, local: CGPoint(x: 32, y: 28), degrees: -12, shading: shading, style: style) {
            speechBubblePath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 102, y: 26), degrees: 14, shading: shading, style: style) {
            padlockPath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 172, y: 30), degrees: -16, shading: shading, style: style) {
            paperPlanePath()
        }

        // Band 2: envelope, coffee cup, sparkle star.
        drawMotif(in: &context, at: origin, local: CGPoint(x: 66, y: 82), degrees: 10, shading: shading, style: style) {
            envelopePath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 138, y: 86), degrees: -14, shading: shading, style: style) {
            coffeeCupPath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 202, y: 78), degrees: 18, shading: shading, style: style) {
            fourPointStarPath(radius: 7.5)
        }

        // Band 3: musical note, botanical leaf, voice waveform.
        drawMotif(in: &context, at: origin, local: CGPoint(x: 26, y: 136), degrees: -18, shading: shading, style: style) {
            musicNotePath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 96, y: 142), degrees: 12, shading: shading, style: style) {
            leafSprigPath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 168, y: 138), degrees: -10, shading: shading, style: style) {
            waveformPath()
        }

        // Band 4: crescent moon, paperclip, heart.
        drawMotif(in: &context, at: origin, local: CGPoint(x: 54, y: 192), degrees: 15, shading: shading, style: style) {
            crescentMoonPath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 128, y: 190), degrees: -15, shading: shading, style: style) {
            paperclipPath()
        }
        drawMotif(in: &context, at: origin, local: CGPoint(x: 194, y: 192), degrees: 8, shading: shading, style: style) {
            heartPath()
        }

        // Balanced micro-accents (dots and mini pluses) filling negative space cleanly.
        let dotPoints: [CGPoint] = [
            CGPoint(x: 66, y: 36),
            CGPoint(x: 140, y: 44),
            CGPoint(x: 24, y: 84),
            CGPoint(x: 174, y: 92),
            CGPoint(x: 60, y: 142),
            CGPoint(x: 134, y: 148),
            CGPoint(x: 204, y: 140),
            CGPoint(x: 94, y: 194),
            CGPoint(x: 164, y: 192),
        ]

        for (index, pt) in dotPoints.enumerated() {
            let world = CGPoint(x: origin.x + pt.x, y: origin.y + pt.y)
            if index.isMultiple(of: 3) {
                var plus = Path()
                plus.move(to: CGPoint(x: world.x - 2.6, y: world.y))
                plus.addLine(to: CGPoint(x: world.x + 2.6, y: world.y))
                plus.move(to: CGPoint(x: world.x, y: world.y - 2.6))
                plus.addLine(to: CGPoint(x: world.x, y: world.y + 2.6))
                context.stroke(plus, with: shading, style: style)
            } else {
                let circle = Path(ellipseIn: CGRect(x: world.x - 1.4, y: world.y - 1.4, width: 2.8, height: 2.8))
                context.fill(circle, with: shading)
            }
        }
    }

    private func drawMotif(
        in context: inout GraphicsContext,
        at origin: CGPoint,
        local: CGPoint,
        degrees: Double,
        shading: GraphicsContext.Shading,
        style: StrokeStyle,
        build: () -> Path
    ) {
        context.drawLayer { layer in
            layer.translateBy(x: origin.x + local.x, y: origin.y + local.y)
            layer.rotate(by: .degrees(degrees))
            layer.stroke(build(), with: shading, style: style)
        }
    }

    // MARK: Original Geometric Motifs (centered at 0, 0)

    private func speechBubblePath() -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: -11, y: -8, width: 22, height: 14), cornerSize: CGSize(width: 6, height: 6))
        path.move(to: CGPoint(x: -5, y: 6))
        path.addLine(to: CGPoint(x: -8, y: 10))
        path.addLine(to: CGPoint(x: -1, y: 6))
        // Three subtle chat dots inside.
        for dx in [-4.5, 0.0, 4.5] as [CGFloat] {
            path.move(to: CGPoint(x: dx, y: -1))
            path.addLine(to: CGPoint(x: dx + 0.1, y: -1))
        }
        return path
    }

    private func padlockPath() -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: -7, y: -1, width: 14, height: 10.5), cornerSize: CGSize(width: 3, height: 3))
        path.move(to: CGPoint(x: -4, y: -1))
        path.addLine(to: CGPoint(x: -4, y: -5))
        path.addArc(
            center: CGPoint(x: 0, y: -5),
            radius: 4,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 4, y: -1))
        // Keyhole tick.
        path.move(to: CGPoint(x: 0, y: 3.2))
        path.addLine(to: CGPoint(x: 0, y: 5.8))
        return path
    }

    private func paperPlanePath() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -11, y: -1))
        path.addLine(to: CGPoint(x: 11, y: -8))
        path.addLine(to: CGPoint(x: 5, y: 9))
        path.addLine(to: CGPoint(x: -1, y: 3))
        path.closeSubpath()
        path.move(to: CGPoint(x: -1, y: 3))
        path.addLine(to: CGPoint(x: 11, y: -8))
        return path
    }

    private func envelopePath() -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: -11, y: -7.5, width: 22, height: 15), cornerSize: CGSize(width: 2.5, height: 2.5))
        path.move(to: CGPoint(x: -10, y: -6.5))
        path.addLine(to: CGPoint(x: 0, y: 1.5))
        path.addLine(to: CGPoint(x: 10, y: -6.5))
        return path
    }

    private func coffeeCupPath() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -7, y: -2))
        path.addLine(to: CGPoint(x: 5, y: -2))
        path.addLine(to: CGPoint(x: 4, y: 6.5))
        path.addQuadCurve(to: CGPoint(x: -6, y: 6.5), control: CGPoint(x: -1, y: 9.5))
        path.closeSubpath()
        // Handle.
        path.move(to: CGPoint(x: 5, y: 0))
        path.addCurve(
            to: CGPoint(x: 4.5, y: 5),
            control1: CGPoint(x: 9.5, y: 0),
            control2: CGPoint(x: 9.5, y: 5)
        )
        // Steam curls.
        path.move(to: CGPoint(x: -3, y: -5))
        path.addQuadCurve(to: CGPoint(x: -2, y: -9.5), control: CGPoint(x: -5, y: -7.5))
        path.move(to: CGPoint(x: 1.5, y: -5))
        path.addQuadCurve(to: CGPoint(x: 2.5, y: -9.5), control: CGPoint(x: -0.5, y: -7.5))
        return path
    }

    private func fourPointStarPath(radius: CGFloat) -> Path {
        var path = Path()
        let inner = radius * 0.28
        path.move(to: CGPoint(x: 0, y: -radius))
        path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: CGPoint(x: inner, y: -inner))
        path.addQuadCurve(to: CGPoint(x: 0, y: radius), control: CGPoint(x: inner, y: inner))
        path.addQuadCurve(to: CGPoint(x: -radius, y: 0), control: CGPoint(x: -inner, y: inner))
        path.addQuadCurve(to: CGPoint(x: 0, y: -radius), control: CGPoint(x: -inner, y: -inner))
        path.closeSubpath()
        return path
    }

    private func musicNotePath() -> Path {
        var path = Path()
        path.addEllipse(in: CGRect(x: -7, y: 3.5, width: 5.5, height: 4.5))
        path.move(to: CGPoint(x: -1.5, y: 5.5))
        path.addLine(to: CGPoint(x: -1.5, y: -7.5))
        path.addLine(to: CGPoint(x: 6.5, y: -9.5))
        path.addLine(to: CGPoint(x: 6.5, y: 2.5))
        path.addEllipse(in: CGRect(x: 1, y: 1, width: 5.5, height: 4.5))
        return path
    }

    private func leafSprigPath() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -6, y: 9))
        path.addQuadCurve(to: CGPoint(x: 7, y: -9), control: CGPoint(x: -1, y: -2))
        path.move(to: CGPoint(x: -5, y: 7))
        path.addCurve(
            to: CGPoint(x: 7, y: -9),
            control1: CGPoint(x: -9, y: -3),
            control2: CGPoint(x: -1, y: -10)
        )
        path.move(to: CGPoint(x: -5, y: 7))
        path.addCurve(
            to: CGPoint(x: 7, y: -9),
            control1: CGPoint(x: 6, y: 7),
            control2: CGPoint(x: 10, y: -1)
        )
        return path
    }

    private func waveformPath() -> Path {
        var path = Path()
        let bars: [(CGFloat, CGFloat)] = [
            (-9, 3.5),
            (-4.5, 7.5),
            (0, 5.0),
            (4.5, 8.5),
            (9, 4.0),
        ]
        for (x, halfHeight) in bars {
            path.move(to: CGPoint(x: x, y: -halfHeight))
            path.addLine(to: CGPoint(x: x, y: halfHeight))
        }
        return path
    }

    private func crescentMoonPath() -> Path {
        let radius: CGFloat = 8.2
        let startRadians = -75.0 * Double.pi / 180.0
        let startPoint = CGPoint(x: radius * cos(startRadians), y: radius * sin(startRadians))

        var path = Path()
        path.addArc(
            center: .zero,
            radius: radius,
            startAngle: .degrees(-75),
            endAngle: .degrees(135),
            clockwise: true
        )
        path.addQuadCurve(
            to: startPoint,
            control: CGPoint(x: -1.5, y: 1.5)
        )
        path.closeSubpath()
        return path
    }

    private func paperclipPath() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -2.5, y: 6.5))
        path.addLine(to: CGPoint(x: -2.5, y: -5.5))
        path.addArc(
            center: CGPoint(x: 1.5, y: -5.5),
            radius: 4,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 5.5, y: 5.5))
        path.addArc(
            center: CGPoint(x: 0.5, y: 5.5),
            radius: 5,
            startAngle: .degrees(0),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: -4.5, y: -3))
        return path
    }

    private func heartPath() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 7.5))
        path.addCurve(
            to: CGPoint(x: -8.5, y: -2),
            control1: CGPoint(x: -5, y: 4),
            control2: CGPoint(x: -8.5, y: 1.5)
        )
        path.addArc(
            center: CGPoint(x: -4.25, y: -2.5),
            radius: 4.25,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addArc(
            center: CGPoint(x: 4.25, y: -2.5),
            radius: 4.25,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addCurve(
            to: CGPoint(x: 0, y: 7.5),
            control1: CGPoint(x: 8.5, y: 1.5),
            control2: CGPoint(x: 5, y: 4)
        )
        return path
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

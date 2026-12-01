import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

public typealias WallpaperImage = CGImage

extension WallpaperImage {
    static func namedWallpaper(_ name: String) -> CGImage? {
        NSImage(named: name)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    static func readWallpaper(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    static func fromWallpaperPixels(_ image: CGImage) -> CGImage { image }

    func jpegData(compressionQuality quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(output, self, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(output) ? data as Data : nil
    }
}

extension PowerSaving {
    func update() {
        if batteryObserver == nil {
            batteryObserver = NotificationCenter.default.addObserver(
                forName: .NSProcessInfoPowerStateDidChange, object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
        let active = threshold >= 100 || (threshold > 0 && ProcessInfo.processInfo.isLowPowerModeEnabled)
        if active != isActive { isActive = active }
    }
}

@MainActor
final class ChatWallpaperView: NSView {
    private static let blurredPhotos = NSCache<CGImage, CGImage>()
    private var palette: DiguesTheme.WallpaperPalette?
    private var base = NSColor.windowBackgroundColor
    private var mesh: CGImage?
    private var tile: CGImage?
    private var photo: CGImage?
    private var preparePhoto: Task<Void, Never>?

    func apply(_ value: DiguesTheme.WallpaperPalette) {
        guard value != palette else { return }
        preparePhoto?.cancel()
        preparePhoto = nil
        palette = value
        base = NSColor(value.baseBackground)
        mesh = Self.mesh(value.meshColors.map(\.rgbHex))
        tile = value.kind == .meshWithPattern ? WallpaperImage.namedWallpaper("WallpaperPattern-\(value.patternId)") : nil
        photo = nil
        if case .photo(let image, let blurred, _) = value.kind {
            photo = blurred ? Self.blurredPhotos.object(forKey: image) : image
            if blurred && photo == nil {
                preparePhoto = Task { [weak self] in
                    let result = await Self.blur(image)
                    guard !Task.isCancelled, let self else { return }
                    if let result {
                        Self.blurredPhotos.totalCostLimit = 32 << 20
                        Self.blurredPhotos.setObject(result, forKey: image, cost: result.bytesPerRow * result.height)
                    }
                    self.photo = result ?? image
                    self.needsDisplay = true
                }
            }
        }
        needsDisplay = true
    }

    func prepareForDisplay() async { await preparePhoto?.value }

    @concurrent private static func blur(_ image: CGImage) async -> CGImage? {
        let source = CIImage(cgImage: image)
        let blur = source.clampedToExtent().applyingGaussianBlur(sigma: 16).cropped(to: source.extent)
        return CIContext().createCGImage(blur, from: source.extent)
    }

    // The four shared colours occupy the same nine positions as the mobile wallpaper.
    private static func mesh(_ colors: [UInt32]) -> CGImage? {
        guard let first = colors.first else { return nil }
        let c1 = colors.dropFirst().first ?? first, c2 = colors.dropFirst(2).first ?? c1
        let c3 = colors.dropFirst(3).first ?? c2
        let nodes = [first, c1, c2, c1, c3, first, c2, first, c3].map { color in
            SIMD3<Double>(Double((color >> 16) & 255), Double((color >> 8) & 255), Double(color & 255))
        }
        let side = 64
        var rgba = [UInt8]()
        rgba.reserveCapacity(side * side * 4)
        func position(_ pixel: Int) -> (Int, Double) {
            let at = 2 * Double(pixel) / Double(side - 1), cell = min(1, Int(at))
            let t = at - Double(cell)
            return (cell, t * t * (3 - 2 * t))
        }
        for y in 0..<side {
            let (j, v) = position(y)
            for x in 0..<side {
                let (i, u) = position(x), n = j * 3 + i
                let top = nodes[n] * (1 - u) + nodes[n + 1] * u
                let bottom = nodes[n + 3] * (1 - u) + nodes[n + 4] * u
                let rgb = top * (1 - v) + bottom * v
                rgba.append(contentsOf: [UInt8(rgb.x.rounded()), UInt8(rgb.y.rounded()), UInt8(rgb.z.rounded()), 255])
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let palette, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        base.setFill()
        bounds.fill()
        switch palette.kind {
        case .solid: break
        case .photo(_, _, let dimmed):
            guard let photo else { return }
            let scale = max(bounds.width / CGFloat(photo.width), bounds.height / CGFloat(photo.height))
            let size = CGSize(width: CGFloat(photo.width) * scale, height: CGFloat(photo.height) * scale)
            context.draw(
                photo,
                in: CGRect(
                    x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                    width: size.width, height: size.height))
            if dimmed { NSColor.black.withAlphaComponent(0.35).setFill(); bounds.fill() }
        case .gradient, .meshWithPattern:
            if let mesh, palette.kind == .gradient || palette.patternIntensity >= 0 { context.draw(mesh, in: bounds) }
            guard let tile else { return }
            let side = WallpaperPattern.tileSize
            for y in stride(from: floor(dirtyRect.minY / side) * side, to: dirtyRect.maxY, by: side) {
                for x in stride(from: floor(dirtyRect.minX / side) * side, to: dirtyRect.maxX, by: side) {
                    let rect = CGRect(x: x, y: y, width: side, height: side)
                    context.saveGState()
                    context.clip(to: rect, mask: tile)
                    if palette.patternIntensity < 0 {
                        context.setAlpha(abs(palette.patternIntensity))
                        if let mesh { context.draw(mesh, in: bounds) }
                    } else {
                        context.setBlendMode(.multiply)
                        context.setFillColor(
                            red: 0.102, green: 0.2, blue: 0.149, alpha: min(0.28, palette.patternIntensity * 0.28))
                        context.fill(rect)
                    }
                    context.restoreGState()
                }
            }
        }
    }

    isolated deinit { preparePhoto?.cancel() }
}

import Foundation
import ImageIO

#if canImport(UIKit)
    import UIKit

    typealias PlatformColor = UIColor
    typealias PlatformImage = UIImage
    typealias PlatformFont = UIFont
#else
    import AppKit

    typealias PlatformColor = NSColor
    typealias PlatformImage = NSImage
    typealias PlatformFont = NSFont
#endif

/// Shared ImageIO thumbnail downsampling helper replacing repeated `CGImageSourceCreateThumbnailAtIndex` boilerplate.
enum ImageThumbnail {
    nonisolated static func cgImage(
        from source: CGImageSource,
        at index: Int = 0,
        maxPixelSize: Int,
        cacheImmediately: Bool = false
    ) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        if cacheImmediately {
            options[kCGImageSourceShouldCacheImmediately] = true
        }
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    nonisolated static func cgImage(
        data: Data,
        maxPixelSize: Int,
        shouldCacheSource: Bool = true,
        cacheImmediately: Bool = false
    ) -> CGImage? {
        let sourceOptions: CFDictionary? =
            shouldCacheSource ? nil : [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        return cgImage(from: source, maxPixelSize: maxPixelSize, cacheImmediately: cacheImmediately)
    }

    nonisolated static func cgImage(
        url: URL,
        maxPixelSize: Int,
        shouldCacheSource: Bool = false,
        cacheImmediately: Bool = true
    ) -> CGImage? {
        let sourceOptions: CFDictionary? =
            shouldCacheSource ? nil : [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        return cgImage(from: source, maxPixelSize: maxPixelSize, cacheImmediately: cacheImmediately)
    }

    nonisolated static func cgImage(
        path: String,
        maxPixelSize: Int,
        shouldCacheSource: Bool = false,
        cacheImmediately: Bool = true
    ) -> CGImage? {
        cgImage(
            url: URL(fileURLWithPath: path),
            maxPixelSize: maxPixelSize,
            shouldCacheSource: shouldCacheSource,
            cacheImmediately: cacheImmediately
        )
    }
}

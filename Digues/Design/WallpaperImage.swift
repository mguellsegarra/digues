import UIKit

public typealias WallpaperImage = UIImage

extension WallpaperImage {
    static func namedWallpaper(_ name: String) -> UIImage? { UIImage(named: name) }
    static func readWallpaper(at url: URL) -> UIImage? { UIImage(contentsOfFile: url.path) }
    static func fromWallpaperPixels(_ image: CGImage) -> UIImage { UIImage(cgImage: image) }
}

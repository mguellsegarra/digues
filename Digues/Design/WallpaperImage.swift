import UIKit

public typealias WallpaperImage = UIImage

extension WallpaperImage {
    static func namedWallpaper(_ name: String) -> UIImage? {
        if let image = UIImage(named: name) { return image }
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg") else { return nil }
        return UIImage.downsampled(contentsOfFile: url.path, maxPixelSize: 1600)
    }
    static func readWallpaper(at url: URL) -> UIImage? { UIImage(contentsOfFile: url.path) }
    static func fromWallpaperPixels(_ image: CGImage) -> UIImage { UIImage(cgImage: image) }
}

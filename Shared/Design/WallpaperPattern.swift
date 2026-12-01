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

    /// Side of one repeat of an image tile, in points.
    static let tileSize: CGFloat = 300

    /// `id` when it can be drawn, otherwise `doodles`.
    public static func resolvedId(_ id: String) -> String {
        WallpaperImage.namedWallpaper("WallpaperPattern-\(id)") == nil ? defaultId : id
    }
}

import Foundation

/// Keys of local media preferences stored in UserDefaults. All start on.
enum MediaPreferences {
    static let largeEmoji = "largeEmoji"
    static let tapToShowNextMedia = "tapToShowNextMedia"

    enum VideoQuality: String, CaseIterable {
        case standard, high

        var title: String {
            switch self {
            case .standard: String(localized: "Standard")
            case .high: String(localized: "High")
            }
        }
        var maxSide: CGFloat { self == .standard ? 848 : 1920 }
        var bitrate: Int { self == .standard ? 1_600_000 : 5_000_000 }
    }

    static var videoQuality: VideoQuality {
        get { UserDefaults.standard.string(forKey: "outgoingVideoQuality").flatMap(VideoQuality.init) ?? .standard }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "outgoingVideoQuality") }
    }

    /// For code outside a view; views use `@AppStorage`.
    static var pagesByClick: Bool { UserDefaults.standard.object(forKey: tapToShowNextMedia) as? Bool ?? true }
    static var showsLargeEmoji: Bool { UserDefaults.standard.object(forKey: largeEmoji) as? Bool ?? true }
}

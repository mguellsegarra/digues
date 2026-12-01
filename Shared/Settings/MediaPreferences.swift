import Foundation

/// Keys of the local media switches under Appearance, stored in UserDefaults. All start on.
enum MediaPreferences {
    static let largeEmoji = "largeEmoji"
    static let tapToShowNextMedia = "tapToShowNextMedia"

    /// For code outside a view; views use `@AppStorage`.
    static var pagesByClick: Bool { UserDefaults.standard.object(forKey: tapToShowNextMedia) as? Bool ?? true }
    static var showsLargeEmoji: Bool { UserDefaults.standard.object(forKey: largeEmoji) as? Bool ?? true }
}

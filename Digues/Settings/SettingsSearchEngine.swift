// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import Foundation
import SwiftUI
import UIKit

/// Icon category for a searchable Settings item; consecutive results sharing an icon show the badge only on the first row.
enum SettingsSearchIcon: Hashable, Sendable {
    case profile
    case addProfile
    case devices
    case backup
    case sendCopies
    case relays
    case proxy
    case offlineMode
    case notifications
    case privacy
    case dataStorage
    case chatFolders
    case appearance
    case homeNavigation
    case chatLayout
    case stickers
    case attachmentBar
    case haptics
    case powerSaving
    case language
    case voiceTranscription
    case bugReport
    case privacyPolicy
    case github
    case rate
    case share

    var symbolName: String {
        switch self {
        case .profile: "person.crop.circle.fill"
        case .addProfile: "plus"
        case .devices: "laptopcomputer.and.iphone"
        case .backup: "externaldrive.fill"
        case .sendCopies: "arrow.triangle.2.circlepath"
        case .relays: "server.rack"
        case .proxy: "network"
        case .offlineMode: "airplane"
        case .notifications: "bell.badge.fill"
        case .privacy: "hand.raised.fill"
        case .dataStorage: "chart.pie.fill"
        case .chatFolders: "folder.fill"
        case .appearance: "paintbrush.fill"
        case .homeNavigation: "rectangle.3.group"
        case .chatLayout: "bubble.left.and.text.bubble.right.fill"
        case .stickers: "face.smiling.inverse"
        case .attachmentBar: "paperclip"
        case .haptics: "hand.tap.fill"
        case .powerSaving: "bolt.fill"
        case .language: "globe"
        case .voiceTranscription: "waveform"
        case .bugReport: "ladybug.fill"
        case .privacyPolicy: "hand.raised.fill"
        case .github: "star.fill"
        case .rate: "star.bubble.fill"
        case .share: "square.and.arrow.up"
        }
    }

    var badgeColor: SettingsIconColor {
        switch self {
        case .profile: .blue
        case .addProfile: .blue
        case .devices: .green
        case .backup: .orange
        case .sendCopies: .blue
        case .relays: .teal
        case .proxy: .gray
        case .offlineMode: .orange
        case .notifications: .red
        case .privacy: .blue
        case .dataStorage: .green
        case .chatFolders: .blue
        case .appearance: .cyan
        case .homeNavigation: .indigo
        case .chatLayout: .teal
        case .stickers: .indigo
        case .attachmentBar: .orange
        case .haptics: .custom(Color(hex: 0xFF2D55))
        case .powerSaving: .red
        case .language: .purple
        case .voiceTranscription: .indigo
        case .bugReport: .red
        case .privacyPolicy: .gray
        case .github: .orange
        case .rate: .indigo
        case .share: .blue
        }
    }
}

/// Renders and caches `30x30pt` continuous squircle badges matching `SettingsIconBadge` for UIKit result cells.
@MainActor enum SettingsSearchIconCache {
    private struct Key: Hashable {
        let icon: SettingsSearchIcon
        let scale: CGFloat
    }

    private static var images: [Key: UIImage] = [:]

    static func image(for icon: SettingsSearchIcon, scale: CGFloat) -> UIImage {
        let effectiveScale = max(1, scale)
        let key = Key(icon: icon, scale: effectiveScale)
        if let cached = images[key] { return cached }
        let size = DiguesMetrics.List.settingsIconSize
        let radius = DiguesMetrics.List.settingsIconRadius
        let format = UIGraphicsImageRendererFormat()
        format.scale = effectiveScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        let rendered = renderer.image { context in
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
            path.addClip()

            UIColor(icon.badgeColor.color).setFill()
            path.fill()

            let colors = [UIColor.white.withAlphaComponent(0.16).cgColor, UIColor.clear.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(
                    gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size), options: [])
            }

            let config = UIImage.SymbolConfiguration(pointSize: size * 0.62, weight: .semibold)
            if let symbol = UIImage(systemName: icon.symbolName, withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            {
                let box = size * 0.62
                let aspect = symbol.size.width / max(symbol.size.height, 0.001)
                let drawSize: CGSize
                if aspect >= 1 {
                    drawSize = CGSize(width: box, height: box / aspect)
                } else {
                    drawSize = CGSize(width: box * aspect, height: box)
                }
                let origin = CGPoint(x: (size - drawSize.width) / 2, y: (size - drawSize.height) / 2)
                symbol.draw(in: CGRect(origin: origin, size: drawSize))
            }
        }
        images[key] = rendered
        return rendered
    }
}

/// Destination or immediate action triggered when a Settings search result is selected.
enum SettingsSearchAction: Hashable, Sendable {
    case editProfile
    case changeProfilePhoto
    case addContactQR
    case addProfile
    case linkDevice
    case backup
    case sendCopiesToMyDevices
    case relays
    case proxy
    case offlineMode
    case notifications
    case privacy
    case blockedContacts
    case dataStorage
    case storageUsage
    case chatFolders
    case appearance
    case homeNavigation
    case chatLayout
    case chatThemes
    case editCurrentTheme
    case createNewTheme
    case chatWallpaper
    case autoNightMode
    case textSize
    case messageCorners
    case stickers
    case attachmentBar
    case appCatalog
    case haptics
    case powerSaving
    case language
    case selectLanguage(String?)
    case voiceTranscription
    case reportProblem
    case privacyPolicy
    case starOnGitHub
    case rateApp
    case shareDigues
}

/// One searchable entry in Settings.
struct SettingsSearchItem: Hashable, Sendable {
    let id: String
    let title: String
    let alternate: [String]
    let icon: SettingsSearchIcon
    let breadcrumbs: [String]
    let action: SettingsSearchAction

    init(
        id: String,
        title: String,
        alternate: [String] = [],
        icon: SettingsSearchIcon,
        breadcrumbs: [String] = [],
        action: SettingsSearchAction
    ) {
        self.id = id
        self.title = title
        self.alternate = alternate
        self.icon = icon
        self.breadcrumbs = breadcrumbs
        self.action = action
    }

    func formattedBreadcrumbs(isRTL: Bool) -> String {
        breadcrumbs.joined(separator: isRTL ? " ← " : " → ")
    }
}

/// Tokenizes and filters Settings items using diacritic-insensitive word-prefix matching.
nonisolated enum SettingsSearchEngine {
    static func stringTokens(_ string: String) -> [String] {
        let folded = string.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        let nsString = folded as NSString
        let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault, nsString, CFRangeMake(0, nsString.length), UInt(kCFStringTokenizerUnitWord),
            CFLocaleCopyCurrent())
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        var tokens: [String] = []
        var added = Set<String>()
        while tokenType != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location >= 0, range.length > 0 {
                let token = nsString.substring(with: NSRange(location: range.location, length: range.length))
                if added.insert(token).inserted {
                    tokens.append(token)
                }
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }
        return tokens
    }

    static func matchStringTokens(_ tokens: [String], with queryTokens: [String]) -> Bool {
        guard !queryTokens.isEmpty else { return false }
        if queryTokens.count == 1 {
            let queryToken = queryTokens[0]
            return tokens.contains { $0.hasPrefix(queryToken) }
        }
        for queryToken in queryTokens {
            if !tokens.contains(where: { $0.hasPrefix(queryToken) }) {
                return false
            }
        }
        return true
    }

    static func search(items: [SettingsSearchItem], query: String) -> [SettingsSearchItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return [] }
        let showAll = trimmedQuery == "#all"
        let queryTokens = stringTokens(trimmedQuery.lowercased())
        guard showAll || !queryTokens.isEmpty else { return [] }

        var result: [SettingsSearchItem] = []
        for item in items {
            var searchable = item.title
            for alternate in item.alternate {
                let trimmed = alternate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    searchable += " \(trimmed)"
                }
            }
            if item.breadcrumbs.count > 1 {
                searchable += " \(item.breadcrumbs.dropFirst().joined(separator: " "))"
            }
            let tokens = stringTokens(searchable)
            if showAll || matchStringTokens(tokens, with: queryTokens) {
                result.append(item)
            }
        }
        return result
    }

    static func catalog(hasAvatar: Bool, canLinkDevice: Bool, isModernMode: Bool = false) -> [SettingsSearchItem] {
        var items: [SettingsSearchItem] = []

        // Profile & Account
        items.append(
            SettingsSearchItem(
                id: "profile/edit",
                title: String(localized: "Edit Profile"),
                alternate: ["name", "bio", "status", "avatar", "account"],
                icon: .profile,
                action: .editProfile
            )
        )
        items.append(
            SettingsSearchItem(
                id: "profile/photo",
                title: hasAvatar ? String(localized: "Change Profile Photo") : String(localized: "Set Profile Photo"),
                alternate: ["avatar", "picture", "image", "photo"],
                icon: .profile,
                action: .changeProfilePhoto
            )
        )
        items.append(
            SettingsSearchItem(
                id: "profile/qr",
                title: String(localized: "Add Contact"),
                alternate: ["qr", "scan", "invite", "link", "code"],
                icon: .profile,
                action: .addContactQR
            )
        )
        items.append(
            SettingsSearchItem(
                id: "account/add-profile",
                title: String(localized: "Add Profile"),
                alternate: ["account", "new profile", "switch"],
                icon: .addProfile,
                action: .addProfile
            )
        )
        if canLinkDevice {
            items.append(
                SettingsSearchItem(
                    id: "account/link-device",
                    title: String(localized: "Link a Device"),
                    alternate: ["second device", "sync", "qr", "mac", "desktop", "devices"],
                    icon: .devices,
                    action: .linkDevice
                )
            )
        }
        items.append(
            SettingsSearchItem(
                id: "account/backup",
                title: String(localized: "Backup"),
                alternate: ["icloud", "export", "recovery", "key", "restore", "file"],
                icon: .backup,
                action: .backup
            )
        )
        items.append(
            SettingsSearchItem(
                id: "account/bcc-self",
                title: String(localized: "Send Copies to My Devices"),
                alternate: ["bcc", "sync", "multi-device"],
                icon: .sendCopies,
                action: .sendCopiesToMyDevices
            )
        )

        // Connection
        items.append(
            SettingsSearchItem(
                id: "connection/relays",
                title: String(localized: "Relays"),
                alternate: ["server", "mail", "chatmail", "imap", "smtp", "transport"],
                icon: .relays,
                action: .relays
            )
        )
        items.append(
            SettingsSearchItem(
                id: "connection/proxy",
                title: String(localized: "Proxy"),
                alternate: ["socks5", "http", "shadowsocks", "connection", "vpn"],
                icon: .proxy,
                action: .proxy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "connection/offline-mode",
                title: String(localized: "Offline Mode"),
                alternate: ["airplane", "pause", "sync", "disconnect"],
                icon: .offlineMode,
                action: .offlineMode
            )
        )

        // Notifications
        let notificationsTitle = String(localized: "Notifications")
        items.append(
            SettingsSearchItem(
                id: "notifications",
                title: notificationsTitle,
                alternate: ["alerts", "sounds", "badge", "push", "mute"],
                icon: .notifications,
                action: .notifications
            )
        )
        items.append(
            SettingsSearchItem(
                id: "notifications/show-preview",
                title: String(localized: "Show Preview"),
                alternate: ["message preview", "lock screen", "privacy"],
                icon: .notifications,
                breadcrumbs: [notificationsTitle],
                action: .notifications
            )
        )
        items.append(
            SettingsSearchItem(
                id: "notifications/who-can-call",
                title: String(localized: "Who Can Call Me"),
                alternate: ["calls", "ring", "contacts"],
                icon: .notifications,
                breadcrumbs: [notificationsTitle],
                action: .notifications
            )
        )

        // Privacy and Security
        let privacyTitle = String(localized: "Privacy and Security")
        items.append(
            SettingsSearchItem(
                id: "privacy",
                title: privacyTitle,
                alternate: ["security", "encryption", "pgp", "autocrypt"],
                icon: .privacy,
                action: .privacy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "privacy/blocked",
                title: String(localized: "Blocked Contacts"),
                alternate: ["block", "spam", "unblock"],
                icon: .privacy,
                breadcrumbs: [privacyTitle],
                action: .blockedContacts
            )
        )
        items.append(
            SettingsSearchItem(
                id: "privacy/read-receipts",
                title: String(localized: "Read Receipts"),
                alternate: ["seen", "checkmarks", "ticks"],
                icon: .privacy,
                breadcrumbs: [privacyTitle],
                action: .privacy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "privacy/app-switcher",
                title: String(localized: "Hide in App Switcher"),
                alternate: ["blur", "screen", "privacy cover"],
                icon: .privacy,
                breadcrumbs: [privacyTitle],
                action: .privacy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "privacy/relay-calls",
                title: String(localized: "Always Relay Calls"),
                alternate: ["ip", "turn", "voice", "video", "calls"],
                icon: .privacy,
                breadcrumbs: [privacyTitle],
                action: .privacy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "privacy/link-previews",
                title: String(localized: "Send Link Previews"),
                alternate: ["link previews", "url", "website", "preview"],
                icon: .privacy,
                breadcrumbs: [privacyTitle],
                action: .privacy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "privacy/remove-tracking",
                title: String(localized: "Remove Tracking"),
                alternate: ["utm", "clean links", "filter list", "tracker"],
                icon: .privacy,
                breadcrumbs: [privacyTitle],
                action: .privacy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "privacy/in-app-browser",
                title: String(localized: "In-App Browser"),
                alternate: ["safari", "links", "open in apps", "browser"],
                icon: .privacy,
                breadcrumbs: [privacyTitle],
                action: .privacy
            )
        )

        // Data and Storage
        let dataTitle = String(localized: "Data and Storage")
        items.append(
            SettingsSearchItem(
                id: "data",
                title: dataTitle,
                alternate: ["cache", "downloads", "media", "network", "cleanup"],
                icon: .dataStorage,
                action: .dataStorage
            )
        )
        items.append(
            SettingsSearchItem(
                id: "data/storage",
                title: String(localized: "Storage"),
                alternate: ["disk", "space", "clear cache", "usage", "delete"],
                icon: .dataStorage,
                breadcrumbs: [dataTitle],
                action: .storageUsage
            )
        )
        items.append(
            SettingsSearchItem(
                id: "data/delete-old-messages",
                title: String(localized: "Delete Old Messages"),
                alternate: ["auto-delete", "cleanup", "expire", "storage"],
                icon: .dataStorage,
                breadcrumbs: [dataTitle],
                action: .storageUsage
            )
        )
        items.append(
            SettingsSearchItem(
                id: "data/auto-download",
                title: String(localized: "Auto-Download"),
                alternate: ["media", "cellular", "wifi", "photos", "videos"],
                icon: .dataStorage,
                breadcrumbs: [dataTitle],
                action: .dataStorage
            )
        )
        items.append(
            SettingsSearchItem(
                id: "data/tap-edges",
                title: String(localized: "Tap Edges to Browse"),
                alternate: ["photos", "media viewer", "gallery"],
                icon: .dataStorage,
                breadcrumbs: [dataTitle],
                action: .dataStorage
            )
        )

        // Chat Folders
        items.append(
            SettingsSearchItem(
                id: "chat-folders",
                title: String(localized: "Chat Folders"),
                alternate: ["tabs", "filters", "organize", "groups"],
                icon: .chatFolders,
                action: .chatFolders
            )
        )

        // Appearance
        let appearanceTitle = String(localized: "Appearance")
        if isModernMode {
            items.append(
                SettingsSearchItem(
                    id: "appearance",
                    title: appearanceTitle,
                    alternate: [
                        "colors", "theme", "themes", "dark mode", "light mode", "style", "font", "accent", "oled",
                        "wallpaper", "background",
                    ],
                    icon: .appearance,
                    action: .appearance
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/text-size",
                    title: String(localized: "Text Size"),
                    alternate: ["font", "dynamic type", "scale", "bigger", "smaller"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .textSize
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/app-icon",
                    title: String(localized: "App Icon"),
                    alternate: ["icon", "home screen"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .appearance
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "home-navigation",
                    title: String(localized: "Home & Navigation"),
                    alternate: [
                        "home", "navigation", "layout", "tabs", "tab bar", "photos", "bottom bar", "top bar", "folders",
                        "preset", "search pill", "floating", "swipe settings", "search button", "new message button",
                    ],
                    icon: .homeNavigation,
                    action: .homeNavigation
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "chat-layout",
                    title: String(localized: "Chat Layout"),
                    alternate: [
                        "chat", "header", "buttons", "composer", "camera",
                        "stickers", "voice", "call", "mute", "layout",
                    ],
                    icon: .chatLayout,
                    action: .chatLayout
                )
            )
        } else {
            let chatThemesTitle = String(localized: "Chat Themes")
            items.append(
                SettingsSearchItem(
                    id: "appearance",
                    title: appearanceTitle,
                    alternate: ["colors", "dark mode", "light mode", "style"],
                    icon: .appearance,
                    action: .appearance
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/themes",
                    title: chatThemesTitle,
                    alternate: ["color", "accent", "classic", "day", "night"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .chatThemes
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/themes/edit",
                    title: String(localized: "Edit Current Theme"),
                    alternate: ["edit colors", "customize", "accent"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle, chatThemesTitle],
                    action: .editCurrentTheme
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/themes/create",
                    title: String(localized: "Create a New Theme"),
                    alternate: ["new theme", "custom theme"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle, chatThemesTitle],
                    action: .createNewTheme
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/wallpaper",
                    title: String(localized: "Chat Wallpaper"),
                    alternate: ["background", "pattern", "photo"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .chatWallpaper
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/auto-night",
                    title: String(localized: "Auto-Night Mode"),
                    alternate: ["dark mode", "automatic", "scheduled", "sunset", "sunrise"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .autoNightMode
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/text-size",
                    title: String(localized: "Text Size"),
                    alternate: ["font", "dynamic type", "scale", "bigger", "smaller"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .textSize
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/message-corners",
                    title: String(localized: "Message Corners"),
                    alternate: ["bubbles", "radius", "rounded"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .messageCorners
                )
            )
            items.append(
                SettingsSearchItem(
                    id: "appearance/app-icon",
                    title: String(localized: "App Icon"),
                    alternate: ["icon", "home screen"],
                    icon: .appearance,
                    breadcrumbs: [appearanceTitle],
                    action: .appearance
                )
            )
        }

        // Stickers & Attachment Bar
        items.append(
            SettingsSearchItem(
                id: "stickers",
                title: String(localized: "Stickers and GIFs"),
                alternate: ["emoji", "animated", "packs", "giphy"],
                icon: .stickers,
                action: .stickers
            )
        )
        let attachmentBarTitle = String(localized: "Attachment Bar")
        items.append(
            SettingsSearchItem(
                id: "attachment-bar",
                title: attachmentBarTitle,
                alternate: ["webxdc", "mini apps", "apps", "composer"],
                icon: .attachmentBar,
                action: .attachmentBar
            )
        )
        items.append(
            SettingsSearchItem(
                id: "attachment-bar/catalog",
                title: String(localized: "App Catalog"),
                alternate: ["webxdc", "store", "apps"],
                icon: .attachmentBar,
                breadcrumbs: [attachmentBarTitle],
                action: .appCatalog
            )
        )

        // General
        items.append(
            SettingsSearchItem(
                id: "general/haptics",
                title: String(localized: "Haptic Feedback"),
                alternate: ["vibration", "taptic", "feedback"],
                icon: .haptics,
                action: .haptics
            )
        )
        items.append(
            SettingsSearchItem(
                id: "general/power-saving",
                title: String(localized: "Power Saving"),
                alternate: ["battery", "low power", "animations", "autoplay", "energy"],
                icon: .powerSaving,
                action: .powerSaving
            )
        )

        // Language + individual languages
        let languageTitle = String(localized: "Language")
        items.append(
            SettingsSearchItem(
                id: "language",
                title: languageTitle,
                alternate: ["app language", "translation", "locale"],
                icon: .language,
                action: .language
            )
        )
        items.append(
            SettingsSearchItem(
                id: "language/system",
                title: String(localized: "System", comment: "Language choice: follow the iPhone's language"),
                alternate: ["default", "automatic", "device language"],
                icon: .language,
                breadcrumbs: [languageTitle],
                action: .selectLanguage(nil)
            )
        )
        let englishLocale = Locale(identifier: "en")
        for lang in AppLanguage.all {
            var alternates: [String] = [lang.code]
            if let currentName = Locale.current.localizedString(forIdentifier: lang.code) {
                alternates.append(currentName)
            }
            if let englishName = englishLocale.localizedString(forIdentifier: lang.code) {
                alternates.append(englishName)
            }
            items.append(
                SettingsSearchItem(
                    id: "language/\(lang.code)",
                    title: lang.name,
                    alternate: alternates,
                    icon: .language,
                    breadcrumbs: [languageTitle],
                    action: .selectLanguage(lang.code)
                )
            )
        }

        // Voice & Transcription
        items.append(
            SettingsSearchItem(
                id: "voice-transcription",
                title: String(localized: "Voice & Transcription"),
                alternate: ["whisper", "speech", "audio", "transcribe", "voice notes", "dictation", "read aloud"],
                icon: .voiceTranscription,
                action: .voiceTranscription
            )
        )

        // About
        items.append(
            SettingsSearchItem(
                id: "about/report-problem",
                title: String(localized: "Report a Problem"),
                alternate: ["bug", "issue", "feedback", "support"],
                icon: .bugReport,
                action: .reportProblem
            )
        )
        items.append(
            SettingsSearchItem(
                id: "about/privacy-policy",
                title: String(localized: "Privacy Policy"),
                alternate: ["legal", "terms"],
                icon: .privacyPolicy,
                action: .privacyPolicy
            )
        )
        items.append(
            SettingsSearchItem(
                id: "about/github",
                title: String(localized: "Star on GitHub"),
                alternate: ["source code", "open source", "repository"],
                icon: .github,
                action: .starOnGitHub
            )
        )
        items.append(
            SettingsSearchItem(
                id: "about/rate",
                title: String(localized: "Rate on the App Store"),
                alternate: ["review", "stars", "app store"],
                icon: .rate,
                action: .rateApp
            )
        )
        items.append(
            SettingsSearchItem(
                id: "about/share",
                title: String(localized: "Share Digues"),
                alternate: ["invite", "recommend", "website"],
                icon: .share,
                action: .shareDigues
            )
        )

        return items
    }
}

/// Persists recently opened Settings search item IDs per profile, capped at 100.
struct SettingsSearchRecentStore {
    static let maxCount = 100
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(accountId: Int) -> String {
        "digues.settingsSearch.recent.\(accountId)"
    }

    func recentIds(accountId: Int) -> [String] {
        defaults.stringArray(forKey: key(accountId: accountId)) ?? []
    }

    func add(_ id: String, accountId: Int) {
        var ids = recentIds(accountId: accountId).filter { $0 != id }
        ids.insert(id, at: 0)
        if ids.count > Self.maxCount {
            ids.removeLast(ids.count - Self.maxCount)
        }
        defaults.set(ids, forKey: key(accountId: accountId))
    }

    func remove(_ id: String, accountId: Int) {
        let ids = recentIds(accountId: accountId).filter { $0 != id }
        defaults.set(ids, forKey: key(accountId: accountId))
    }

    func clear(accountId: Int) {
        defaults.removeObject(forKey: key(accountId: accountId))
    }
}

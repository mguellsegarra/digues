import Foundation

enum SettingsSection {
    case profile, profiles, linkDevice, backup, relays, appearance, stickers, privacy, notifications, media, storage, power,
        language, transcription, advanced, about

    var title: String {
        switch self {
        case .profile: String(localized: "Profile")
        case .profiles: String(localized: "Profiles")
        case .relays: String(localized: "Relays")
        case .appearance: String(localized: "Appearance")
        case .privacy: String(localized: "Privacy and Security")
        case .notifications: String(localized: "Notifications")
        case .linkDevice: String(localized: "Link a Device")
        case .backup: String(localized: "Backup")
        case .stickers: String(localized: "Stickers and GIFs")
        case .power: String(localized: "Power Saving")
        case .language: String(localized: "Language")
        case .transcription: String(localized: "Voice & Transcription")
        case .media: String(localized: "Chats and Media")
        case .storage: String(localized: "Data and Storage")
        case .advanced: String(localized: "Advanced")
        case .about: String(localized: "About")
        }
    }

    var symbol: String {
        switch self {
        case .profile: "person.crop.circle"
        case .profiles: "person.2"
        case .relays: "server.rack"
        case .appearance: "paintbrush"
        case .privacy: "hand.raised"
        case .notifications: "bell"
        case .linkDevice: "laptopcomputer.and.iphone"
        case .backup: "externaldrive"
        case .stickers: "face.smiling"
        case .power: "bolt"
        case .language: "globe"
        case .transcription: "waveform"
        case .media: "photo.on.rectangle"
        case .storage: "internaldrive"
        case .advanced: "gearshape.2"
        case .about: "info.circle"
        }
    }
}

enum SettingsSearch {
    enum Row: Equatable {
        case heading(String)
        case offline
        case destination(SettingsSection, String?)
    }

    struct Option {
        var title: String
        var keywords: String

        init(_ title: LocalizedStringResource, _ keywords: String = "", related: [LocalizedStringResource] = []) {
            self.title = String(localized: title)
            self.keywords = ([keywords] + related.map { String(localized: $0) }).joined(separator: " ")
        }
    }

    private static let groups: [(String, [SettingsSection])] = [
        (String(localized: "Account"), [.profile, .profiles, .linkDevice, .backup, .relays]),
        (String(localized: "Personalization"), [.appearance, .stickers]),
        (
            String(localized: "General"),
            [.privacy, .power, .language, .transcription, .notifications, .media, .storage, .advanced, .about]
        ),
    ]

    static func options(_ section: SettingsSection) -> [Option] {
        switch section {
        case .profile:
            [
                Option("Set Photo…", "avatar picture", related: ["Change Photo…"]), Option("Display name"),
                Option("A few words about you", "bio"),
                Option("Copy Address"), Option("Save Changes"), Option("Remove"), Option("Your Invite QR…"),
            ]
        case .profiles: [Option("Add Profile…", "create account"), Option("Switch"), Option("Delete…")]
        case .linkDevice: [Option("Copy Code", "second device QR transfer pair", related: ["QR code", "Link Existing Device"])]
        case .backup:
            [
                Option("Back Up to iCloud", "icloud cloud drive automatic"),
                Option("Back Up Now", "icloud"),
                Option("Save Backup File…", "export archive tar"),
                Option("Restore from Backup File…", "restore import tar choose", related: ["Restore", "Existing Profile"]),
                Option("Show Recovery Key", "encrypt password passphrase", related: ["Recovery Key", "Copy"]),
            ]
        case .relays:
            [
                Option("Active Relays", "connection storage quota"), Option("Custom server name"),
                Option("Discover from Contacts"), Option("Add Relay"), Option("Remove Selected…"),
            ]
        case .appearance:
            [
                Option("Theme"), Option("Contacts Tab"), Option("Accent Color"),
                Option("Chat Background", "wallpaper", related: ["Chat Wallpaper"]),
                Option("Auto-Night Mode"), Option("Message Text Size", "font"), Option("Bubble Corner Radius"),
                Option("Large Emoji"), Option("Autoplay GIFs"), Option("Autoplay Videos"), Option("Sticker Animations"),
                Option("Preload link previews"), Option("Click edges to browse photos and videos"),
            ]
        case .privacy:
            [
                Option("Send read receipts"), Option("Send Link Previews"), Option("Load Missing Previews"),
                Option("Remove tracking from pasted links"), Option("Custom filter list"), Option("Always Relay Calls"),
                Option("Hide in App Switcher"),
            ]
        case .notifications:
            [
                Option("Show notifications for incoming messages"), Option("Show message preview"),
                Option("Play notification sound"), Option("Show unread count on Dock icon", "badge"),
            ]
        case .stickers:
            [
                Option("Import Stickers…", "pack"), Option("Large Emoji"), Option("KLIPY API Key"), Option("GIPHY API Key"),
                Option("Save Keys"), Option("Sticker Pack"), Option("Move Up"), Option("Move Down"), Option("Share"),
                Option("Rename"), Option("Delete"),
            ]
        case .media: [Option("Video Quality", "compression bitrate"), Option("Click edges to browse photos and videos")]
        case .storage: [Option("Auto-Download Limit", "attachment bytes automatic download", related: ["File", "Media"])]
        case .advanced: [Option("Go Offline", "network sync pause")]
        case .transcription:
            [
                Option("Voice Dictation", "speech whisper microphone transcribe"),
                Option("Dictation Style", "style lowercase casual capitalization punctuation"),
                Option("Custom Server", "openai url model api key"),
                Option("Test Connection"),
                Option("Language", "catalan spanish english auto"),
            ]
        case .power:
            [
                Option("Power Saving Mode", "battery"), Option("Autoplay Videos"), Option("Autoplay GIFs"),
                Option("Sticker Animations"), Option("Interface Effects"), Option("Preload Media"), Option("Background Updates"),
            ]
        case .language: [Option("App Language", "locale translation")]
        case .about: [Option("Website"), Option("Help"), Option("GPL-3.0 License")]
        }
    }

    static func rows(for query: String) -> [Row] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        func matches(_ text: String) -> Bool {
            terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }
        if terms.isEmpty {
            return groups.flatMap { title, sections -> [Row] in
                [.heading(title)]
                    + sections.flatMap { section -> [Row] in
                        section == .linkDevice ? [.offline, .destination(section, nil)] : [.destination(section, nil)]
                    }
            }
        }
        return groups.flatMap { group, sections in
            sections.flatMap { section -> [Row] in
                let prefix = group + " " + section.title
                var hits: [Row] = matches(prefix) ? [.destination(section, nil)] : []
                for option in options(section) where matches(prefix + " " + option.title + " " + option.keywords) {
                    hits.append(.destination(section, option.title))
                }
                return hits.isEmpty || matches(prefix) ? hits : [.heading(section.title)] + hits
            }
        }
    }
}

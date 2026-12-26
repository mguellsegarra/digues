import Chatmail
import SwiftUI

/// Folder tag colors matching the 7-color palette in the folder editor.
enum ChatFolderColor: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case blue
    case green
    case orange
    case red
    case purple
    case cyan
    case pink

    var id: String { rawValue }

    /// Primary color used for the dot, swatch, and tag foreground.
    func color(isDark: Bool) -> Color {
        switch self {
        case .blue: Color(hex: isDark ? 0x3D9AF5 : 0x007AFF)
        case .green: Color(hex: isDark ? 0x46D160 : 0x34C759)
        case .orange: Color(hex: isDark ? 0xFF9F0A : 0xFF9500)
        case .red: Color(hex: isDark ? 0xFF5147 : 0xFF3B30)
        case .purple: Color(hex: isDark ? 0xBF66EE : 0xAF52DE)
        case .cyan: Color(hex: isDark ? 0x40C4DC : 0x30B0C7)
        case .pink: Color(hex: isDark ? 0xFF4D80 : 0xE6397A)
        }
    }

    func tagBackground(isDark: Bool) -> Color {
        color(isDark: isDark).opacity(isDark ? 0.18 : 0.12)
    }

    var accessibilityName: String {
        switch self {
        case .blue: String(localized: "Blue")
        case .green: String(localized: "Green")
        case .orange: String(localized: "Orange")
        case .red: String(localized: "Red")
        case .purple: String(localized: "Purple")
        case .cyan: String(localized: "Cyan")
        case .pink: String(localized: "Pink")
        }
    }
}

/// Chat types that can be included in a folder.
enum ChatFolderIncludeCategory: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case contacts
    case nonContacts
    case groups
    case channels
    case unmuted
    case muted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contacts: String(localized: "Contacts")
        case .nonContacts: String(localized: "Non-Contacts")
        case .groups: String(localized: "Groups")
        case .channels: String(localized: "Channels")
        case .unmuted: String(localized: "Unmuted")
        case .muted: String(localized: "Muted")
        }
    }

    var systemImage: String {
        switch self {
        case .contacts: "person.fill"
        case .nonContacts: "person.badge.plus"
        case .groups: "person.2.fill"
        case .channels: "megaphone.fill"
        case .unmuted: "bell.fill"
        case .muted: "bell.slash.fill"
        }
    }

    var badgeHex: UInt32 {
        switch self {
        case .contacts: 0x0A84FF
        case .nonContacts: 0xFF9F0A
        case .groups: 0x34C759
        case .channels: 0xFF453A
        case .unmuted: 0x00C7BE
        case .muted: 0x8E8E93
        }
    }

    nonisolated func matches(_ item: ChatListItem) -> Bool {
        switch self {
        case .contacts:
            item.chatType == "Single" && !item.isContactRequest && !item.isSelfTalk && !item.isDeviceTalk
        case .nonContacts:
            item.isContactRequest
        case .groups:
            item.chatType == "Group"
        case .channels:
            item.chatType == "InBroadcast" || item.chatType == "OutBroadcast"
        case .unmuted:
            !item.isMuted
        case .muted:
            item.isMuted
        }
    }
}

/// Chat states that can be excluded from a folder.
enum ChatFolderExcludeCategory: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case muted
    case read
    case archived

    var id: String { rawValue }

    var title: String {
        switch self {
        case .muted: String(localized: "Muted")
        case .read: String(localized: "Read")
        case .archived: String(localized: "Archived")
        }
    }

    var systemImage: String {
        switch self {
        case .muted: "bell.slash.fill"
        case .read: "checkmark.message.fill"
        case .archived: "archivebox.fill"
        }
    }

    var badgeHex: UInt32 {
        switch self {
        case .muted: 0x8E8E93
        case .read: 0x0A84FF
        case .archived: 0x8E8E93
        }
    }

    nonisolated func matches(_ item: ChatListItem) -> Bool {
        switch self {
        case .muted: item.isMuted
        case .read: item.freshMessageCounter == 0
        case .archived: item.isArchived
        }
    }
}

/// Stable cross-device key for matching a chat across devices when synced via iCloud Drive.
extension ChatListItem {
    nonisolated var folderSyncKey: String {
        if isSelfTalk { return "self" }
        if isDeviceTalk { return "device" }
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(chatType.lowercased()):\(normalized)"
    }
}

/// One user-configured chat folder.
struct ChatFolder: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var title: String
    var color: ChatFolderColor?
    var includeCategories: Set<ChatFolderIncludeCategory>
    var excludeCategories: Set<ChatFolderExcludeCategory>
    var includedChatIds: [Int]
    var excludedChatIds: [Int]
    var includedChatKeys: [String]
    var excludedChatKeys: [String]
    /// Non-nil when created from a recommended preset, so it hides from Recommended Folders.
    var presetKey: String?

    init(
        id: UUID = UUID(),
        title: String,
        color: ChatFolderColor? = nil,
        includeCategories: Set<ChatFolderIncludeCategory> = [],
        excludeCategories: Set<ChatFolderExcludeCategory> = [],
        includedChatIds: [Int] = [],
        excludedChatIds: [Int] = [],
        includedChatKeys: [String] = [],
        excludedChatKeys: [String] = [],
        presetKey: String? = nil
    ) {
        self.id = id
        self.title = title
        self.color = color
        self.includeCategories = includeCategories
        self.excludeCategories = excludeCategories
        self.includedChatIds = includedChatIds
        self.excludedChatIds = excludedChatIds
        self.includedChatKeys = includedChatKeys
        self.excludedChatKeys = excludedChatKeys
        self.presetKey = presetKey
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!includeCategories.isEmpty || !includedChatIds.isEmpty || !includedChatKeys.isEmpty)
    }

    nonisolated func matches(_ item: ChatListItem) -> Bool {
        // Runs for every row and folder on each refresh, and most folders have no keys to compare with.
        lazy var key = item.folderSyncKey
        if excludedChatIds.contains(item.id) || (!excludedChatKeys.isEmpty && excludedChatKeys.contains(key)) {
            return false
        }
        if includedChatIds.contains(item.id) || (!includedChatKeys.isEmpty && includedChatKeys.contains(key)) {
            return true
        }
        if excludeCategories.contains(where: { $0.matches(item) }) {
            return false
        }
        return includeCategories.contains(where: { $0.matches(item) })
    }

    mutating func include(_ item: ChatListItem) {
        let key = item.folderSyncKey
        excludedChatIds.removeAll { $0 == item.id }
        excludedChatKeys.removeAll { $0 == key }
        if !includedChatIds.contains(item.id) { includedChatIds.append(item.id) }
        if !includedChatKeys.contains(key) { includedChatKeys.append(key) }
    }

    mutating func exclude(_ item: ChatListItem) {
        let key = item.folderSyncKey
        let wasIncludedExplicitly = includedChatIds.contains(item.id) || includedChatKeys.contains(key)
        includedChatIds.removeAll { $0 == item.id }
        includedChatKeys.removeAll { $0 == key }
        // If it would still match via a category, explicitly exclude it.
        if !wasIncludedExplicitly || matches(item) {
            if !excludedChatIds.contains(item.id) { excludedChatIds.append(item.id) }
            if !excludedChatKeys.contains(key) { excludedChatKeys.append(key) }
        }
    }
}

/// Identifies a tab in the chat list folder bar (All Chats or a custom folder).
enum ChatFolderTabId: Hashable, Codable, Sendable, Identifiable {
    case allChats
    case folder(UUID)

    var id: String {
        switch self {
        case .allChats: "all"
        case .folder(let uuid): uuid.uuidString
        }
    }
}

/// Predefined recommended folders shown in Settings -> Chat Folders.
enum RecommendedChatFolder: String, CaseIterable, Identifiable, Sendable {
    case unread
    case personal
    case unmuted
    case muted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unread: String(localized: "Unread")
        case .personal: String(localized: "Personal")
        case .unmuted: String(localized: "Unmuted")
        case .muted: String(localized: "Muted")
        }
    }

    var subtitle: String {
        switch self {
        case .unread: String(localized: "New messages from all chats.")
        case .personal: String(localized: "Only messages from personal chats.")
        case .unmuted: String(localized: "Only messages from unmuted chats.")
        case .muted: String(localized: "Only messages from muted chats.")
        }
    }

    func makeFolder() -> ChatFolder {
        switch self {
        case .unread:
            ChatFolder(
                title: title,
                includeCategories: [.contacts, .nonContacts, .groups, .channels],
                excludeCategories: [.read, .archived],
                presetKey: rawValue
            )
        case .personal:
            ChatFolder(
                title: title,
                includeCategories: [.contacts, .nonContacts],
                excludeCategories: [],
                presetKey: rawValue
            )
        case .unmuted:
            ChatFolder(
                title: title,
                includeCategories: [.unmuted],
                excludeCategories: [.archived],
                presetKey: rawValue
            )
        case .muted:
            ChatFolder(
                title: title,
                includeCategories: [.muted],
                excludeCategories: [.archived],
                presetKey: rawValue
            )
        }
    }
}

/// Serializable snapshot stored locally and optionally synced via iCloud Drive.
struct ChatFolderSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 2
    var version: Int = currentVersion
    var updatedAt: Date
    var folders: [ChatFolder]
    var tabOrder: [ChatFolderTabId]
    var showFolderTags: Bool

    static let empty = ChatFolderSnapshot(
        updatedAt: .distantPast,
        folders: [],
        tabOrder: [.allChats],
        showFolderTags: false
    )

    /// Returns a copy without device-local chat IDs, leaving only cross-device sync keys for iCloud transfer.
    nonisolated func strippingLocalChatIds() -> ChatFolderSnapshot {
        var copy = self
        copy.folders = folders.map { folder in
            var stripped = folder
            stripped.includedChatIds = []
            stripped.excludedChatIds = []
            return stripped
        }
        return copy
    }
}

import Chatmail
import CoreGraphics
import Foundation

/// Shared-media panes, in display order. Empty panes are hidden.
enum PeerInfoPane: String, CaseIterable, Identifiable {
    case members, media, files, music, voice, links, apps, groups
    var id: Self { self }

    var title: String {
        switch self {
        case .members: String(localized: "Members")
        case .media: String(localized: "Media")
        case .files: String(localized: "Files")
        case .music: String(localized: "Music")
        case .voice: String(localized: "Voice")
        case .links: String(localized: "Links")
        case .apps: String(localized: "Apps")
        case .groups: String(localized: "Groups", comment: "Profile tab: the groups you share with this contact")
        }
    }

    /// Core viewtypes for get_chat_media (up to three).
    var viewtypes: [String] {
        switch self {
        case .members, .groups: []
        case .media: ["Image", "Gif", "Video"]
        case .files: ["File"]
        case .music: ["Audio"]
        case .voice: ["Voice"]
        case .links: ["Text"]
        case .apps: ["Webxdc"]
        }
    }
}

@MainActor @Observable
final class PeerInfoStore {
    let accountId: Int
    let chatId: Int
    private(set) var members: [PeerContact] = []
    private(set) var pastMembers: [PeerContact] = []
    /// Group or channel description; nil until read, empty string when unset.
    private(set) var description: String?
    private(set) var media: [PeerInfoPane: [ChatMessage]] = [:]
    /// `id` is the message and the link's place in it: stable when newer messages arrive on top.
    private(set) var links: [(id: String, url: URL)] = []
    /// The groups shared with `peerId`, in chat list order.
    private(set) var commonGroups: [ChatListItem] = []
    /// Relay addresses from the contact's public key (`Relays:` block in `get_contact_encryption_info`).
    private(set) var relayAddresses: [String] = []
    /// Disappearing messages, in seconds; 0 is off, nil until read.
    private(set) var ephemeralTimer: Int?
    private let client: any CoreClient
    private let reloader = Coalescer()
    /// Set by the screen; events reload with it so group member changes aren't skipped.
    private var isGroup = false
    /// Groups and channels can carry a description.
    private var hasDescription = false
    /// The contact of a one-to-one chat, set by the screens that show shared groups.
    private var peerId: Int?
    /// Links scan only the newest text messages.
    private let linkScanLimit = 400
    /// Messages already read, by id, so a reload asks core only for the ones it lacks.
    @ObservationIgnored private var kept: [PeerInfoPane: [Int: ChatMessage]] = [:]
    /// Kept messages an event named since the last load began; nil means any of them may have changed.
    @ObservationIgnored private var stale: Set<Int>? = []
    @ObservationIgnored private let events: EventDispatcher?
    @ObservationIgnored private var eventToken: UUID?
    @ObservationIgnored private var networkToken: (any NSObjectProtocol)?

    /// With `events` the store hears changes while no screen shows it (before the push, or between two visits), so
    /// the next reload doesn't trust a message that changed meanwhile.
    init(client: any CoreClient, accountId: Int, chatId: Int, events: EventDispatcher? = nil) {
        self.client = client
        self.accountId = accountId
        self.chatId = chatId
        self.events = events
        eventToken = events?.register { [weak self] in self?.markStale($0) }
        guard let events else { return }
        networkToken = NotificationCenter.default.addObserver(
            forName: AppModel.networkStarted, object: events, queue: nil
        ) { [weak self] _ in
            // Posted by `AppModel`, on the main actor.
            MainActor.assumeIsolated { self?.stale = nil }
        }
    }

    isolated deinit {
        if let eventToken { events?.unregister(eventToken) }
        if let networkToken { NotificationCenter.default.removeObserver(networkToken) }
    }

    var panes: [PeerInfoPane] {
        PeerInfoPane.allCases.filter {
            switch $0 {
            case .members: !members.isEmpty
            case .links: !links.isEmpty
            case .groups: !commonGroups.isEmpty
            default: !(media[$0] ?? []).isEmpty
            }
        }
    }

    func handle(_ event: CoreEvent) {
        guard event.contextId == accountId || event.kind == .overflow else { return }
        markStale(event)
        switch event.kind {
        case .overflow:
            reload()
        case .unknown("ContactsChanged"):
            // Account-wide (no chat id): a member's name or avatar may have changed.
            reload()
        case .chatlistItemChanged:
            // Without a chat id every chat may have changed.
            if event.chatId == nil { reload() }
        case .unknown("ChatEphemeralTimerModified"):
            // The package doesn't decode this event's chat id, and timer changes are rare.
            reload()
        case .chatModified, .msgsChanged, .incomingMsg:
            if event.chatId == chatId || event.chatId == 0 { reload() }
        default: break
        }
    }

    private func markStale(_ event: CoreEvent) {
        switch event.kind {
        case .overflow:
            stale = nil
        case .unknown("ContactsChanged"), .chatlistItemChanged:
            // The kept messages carry their sender's name, and neither event says whose changed.
            if event.contextId == accountId, event.chatId == nil { stale = nil }
        case .msgsChanged, .incomingMsg:
            guard event.contextId == accountId, event.chatId == chatId || event.chatId == 0 else { return }
            if event.chatId == chatId, let id = event.msgId, id > 0 { stale?.insert(id) } else { stale = nil }
        default: break
        }
    }

    func reload(isGroup: Bool? = nil, hasDescription: Bool? = nil, peerId: Int? = nil) {
        if let isGroup { self.isGroup = isGroup }
        if let hasDescription { self.hasDescription = hasDescription }
        if let peerId { self.peerId = peerId }
        reloader.run { await self.load() }
    }

    /// Loads now and returns when done: the chat awaits it before pushing the profile, so its panes are there from the first frame.
    func loadNow(isGroup: Bool, hasDescription: Bool = false, peerId: Int? = nil) async {
        self.isGroup = isGroup
        self.hasDescription = hasDescription
        self.peerId = peerId
        await reloader.run { await self.load() }.value
    }

    /// Grid thumbnails decoded before the media pane is shown: the first screenful.
    private static let preparedThumbnails = 15

    private func load() async {
        // Dropped before the first await: an event during this load counts for the next one, and a failed read is retried.
        if let stale {
            for pane in PeerInfoPane.allCases { for id in stale { kept[pane]?[id] = nil } }
        } else {
            kept = [:]
        }
        stale = []
        let (client, accountId, chatId, isGroup, hasDescription, peerId) = (
            client, accountId, chatId, isGroup, hasDescription, peerId
        )
        // Independent reads run together; each keeps what it showed when it fails (nil).
        async let loadedMembers = isGroup ? try? client.chatMembers(accountId: accountId, chatId: chatId) : nil
        async let loadedPastMembers = isGroup ? try? client.pastChatMembers(accountId: accountId, chatId: chatId) : nil
        async let loadedDescription =
            hasDescription ? try? client.request("get_chat_description", [accountId, chatId], as: String.self) : nil
        async let timer = try? client.request("get_chat_ephemeral_timer", [accountId, chatId], as: Int.self)
        async let groups: [ChatListItem]? = {
            guard !isGroup, let peerId else { return nil }
            return try? await Self.sharedGroups(client: client, accountId: accountId, peerId: peerId)
        }()
        async let loadedRelays: [String]? = {
            guard !isGroup, let peerId, peerId > 9 else { return nil }
            guard let info = try? await client.request("get_contact_encryption_info", [accountId, peerId], as: String.self)
            else { return nil }
            return Self.relayAddresses(inEncryptionInfo: info)
        }()
        if let loadedMembers = await loadedMembers { members = loadedMembers }
        if let loadedPastMembers = await loadedPastMembers { pastMembers = loadedPastMembers }
        if !pastMembers.isEmpty, !members.isEmpty {
            let activeIds = Set(members.map(\.id))
            pastMembers = pastMembers.filter { !activeIds.contains($0.id) }
        }
        if let loadedDescription = await loadedDescription { description = loadedDescription }
        if let timer = await timer { ephemeralTimer = timer }
        if let groups = await groups { commonGroups = groups }
        if let loadedRelays = await loadedRelays { relayAddresses = loadedRelays }
        for pane in PeerInfoPane.allCases where !pane.viewtypes.isEmpty {
            var params: [any Encodable & Sendable] = [accountId, chatId]
            for index in 0..<3 { params.append(index < pane.viewtypes.count ? pane.viewtypes[index] : nil as String?) }
            guard var ids = try? await client.request("get_chat_media", params, as: [Int].self) else { continue }
            if pane == .links { ids = Array(ids.suffix(linkScanLimit)) }
            var known = kept[pane] ?? [:]
            let missing = ids.filter { known[$0] == nil }
            if !missing.isEmpty {
                guard let found = try? await client.getMessages(accountId: accountId, messageIds: missing) else { continue }
                for case (let id, .message(let message)) in found { known[id] = message }
            }
            // Newest first.
            let messages = ids.reversed().compactMap { known[$0] }
            kept[pane] = Dictionary(messages.map { ($0.id, $0) }) { $1 }
            if pane == .links {
                let cleans = UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
                links = messages.flatMap { message in
                    MessageLinks.webURLs(in: PastedLinkCleaner.cleanedReceived(message, enabled: cleans) ?? message.text)
                        .enumerated().map {
                            (id: "\(message.id)-\($0.offset)", url: $0.element)
                        }
                }
            } else {
                if pane == .media { await ChatStore.prepareMedia(messages.prefix(Self.preparedThumbnails)) }
                media[pane] = messages
            }
        }
    }

    // MARK: - Actions

    private struct Mute: Encodable, Sendable {
        let kind: String
        var duration: Int64?
    }

    /// nil seconds mutes forever; 0 unmutes.
    func setMuted(seconds: Int64?) async {
        let mute: Mute =
            switch seconds {
            case .none: Mute(kind: "Forever")
            case .some(0): Mute(kind: "NotMuted")
            case .some(let value): Mute(kind: "Until", duration: value)
            }
        await perform("set_chat_mute_duration", [accountId, chatId, mute])
    }

    func setBlocked(_ contact: PeerContact, _ blocked: Bool) async {
        await perform(blocked ? "block_contact" : "unblock_contact", [accountId, contact.id])
    }

    func leaveGroup() async {
        await perform("leave_group", [accountId, chatId])
    }

    func addMember(_ contactId: Int) async throws {
        _ = try await client.request("add_contact_to_chat", [accountId, chatId, contactId], as: CoreNull.self)
        reload()
    }

    func removeMember(_ contactId: Int) async throws {
        _ = try await client.request("remove_contact_from_chat", [accountId, chatId, contactId], as: CoreNull.self)
        reload()
    }

    func inviteQR() async throws -> String {
        try await client.getChatSecurejoinQRCode(accountId: accountId, chatId: chatId)
    }

    func renameChat(_ name: String) async throws {
        _ = try await client.request("set_chat_name", [accountId, chatId, name], as: CoreNull.self)
        reload()
    }

    func setDescription(_ text: String) async throws {
        _ = try await client.request("set_chat_description", [accountId, chatId, text], as: CoreNull.self)
        description = text
        reload()
    }

    /// nil removes the photo; core copies and scales the file, so the caller may delete it afterwards.
    func setChatPhoto(_ path: String?) async throws {
        _ = try await client.request("set_chat_profile_image", [accountId, chatId, path], as: CoreNull.self)
        reload()
    }

    /// A group photo change the header shows at once: the new picture (nil: initials), dimmed while core saves it.
    struct PhotoChange {
        let image: CGImage?
        var isSaved = false
    }

    private(set) var photoChange: PhotoChange?
    private var photoAttempt = 0

    /// Shows `image` until core answers; a failure drops it so the previous avatar comes back, and rethrows.
    func changePhoto(_ image: CGImage?, path: String?) async throws {
        photoAttempt += 1
        let attempt = photoAttempt
        photoChange = PhotoChange(image: image)
        do {
            try await setChatPhoto(path)
            // A newer change replaced this one meanwhile: its preview stays until core answers for it.
            if attempt == photoAttempt { photoChange?.isSaved = true }
        } catch {
            if attempt == photoAttempt { photoChange = nil }
            throw error
        }
    }

    /// A saved change gives way once the header shows core's photo (`loadedPath`) for the chat's current `path`, so
    /// it never flashes the old one. Call it with chat info read after the change was saved.
    func settlePhotoChange(path: String?, loadedPath: String?) {
        guard let change = photoChange, change.isSaved else { return }
        if change.image == nil ? path == nil : path != nil && loadedPath == path { photoChange = nil }
    }

    func renameContact(_ contactId: Int, to name: String) async throws {
        _ = try await client.request("change_contact_name", [accountId, contactId, name], as: CoreNull.self)
        // The kept messages carry their sender's old name.
        stale = nil
        reload()
    }

    /// 0 turns disappearing messages off.
    func setEphemeralTimer(_ seconds: Int) async throws {
        _ = try await client.request("set_chat_ephemeral_timer", [accountId, chatId, seconds], as: CoreNull.self)
        ephemeralTimer = seconds
    }

    /// The groups the user shares with a contact.
    nonisolated private static func sharedGroups(client: any CoreClient, accountId: Int, peerId: Int) async throws
        -> [ChatListItem]
    {
        let entries = try await client.getChatlistEntries(accountId: accountId, queryContactId: peerId)
        let items =
            entries.isEmpty
            ? [:]
            : try await client.request(
                "get_chatlist_items_by_entries", [accountId, entries], as: [Int: ChatListSearch.SearchEntry].self)
        return entries.compactMap { items[$0]?.item }.filter { $0.chatType == "Group" }
    }

    /// All known addresses for the contact: `primary` first, then any extra relays without case-insensitive duplicates.
    func addresses(primary: String) -> [String] {
        Self.addresses(primary: primary, relays: relayAddresses)
    }

    nonisolated static func addresses(primary: String, relays: [String]) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        func append(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return }
            result.append(trimmed)
        }
        append(primary)
        for relay in relays { append(relay) }
        return result
    }

    /// Parses core's trailing `\n\nRelays:\n...` block from `get_contact_encryption_info`.
    nonisolated static func relayAddresses(inEncryptionInfo info: String) -> [String] {
        let normalized = info.replacingOccurrences(of: "\r\n", with: "\n")
        guard let marker = normalized.range(of: "\n\nRelays:\n", options: .backwards) else { return [] }
        var relays: [String] = []
        for line in normalized[marker.upperBound...].split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { break }
            if trimmed.contains("@"), trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                relays.append(trimmed)
            }
        }
        return relays
    }

    /// Core's encryption report: a contact's fingerprints, or for a group every member's.
    func encryptionInfo(contactId: Int?) async throws -> String {
        if let contactId {
            try await client.request("get_contact_encryption_info", [accountId, contactId], as: String.self)
        } else {
            try await client.request("get_chat_encryption_info", [accountId, chatId], as: String.self)
        }
    }

    /// Whether replies and mentions still notify when a group is muted (true unless explicitly turned off).
    func notifiesMentionsWhenMuted() async -> Bool {
        (try? await client.getConfig(accountId: accountId, key: "ui.mute_mentions_if_muted")) != "1"
    }

    func clearHistory() async {
        do {
            let ids = try await client.getMessageIds(accountId: accountId, chatId: chatId)
            guard !ids.isEmpty else { return }
            try await client.deleteMessages(accountId: accountId, messageIds: ids)
        } catch {
            // The reload below shows what is left.
        }
        reload()
    }

    private func perform(_ method: String, _ params: [any Encodable & Sendable]) async {
        _ = try? await client.request(method, params, as: CoreNull.self)
    }
}

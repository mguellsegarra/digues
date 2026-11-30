import Chatmail
import Foundation

/// Shared-media panes, in display order. Empty panes are hidden.
enum PeerInfoPane: String, CaseIterable, Identifiable {
    case members, media, files, music, voice, links
    var id: Self { self }

    var title: String {
        switch self {
        case .members: String(localized: "Members")
        case .media: String(localized: "Media")
        case .files: String(localized: "Files")
        case .music: String(localized: "Music")
        case .voice: String(localized: "Voice")
        case .links: String(localized: "Links")
        }
    }

    /// Core viewtypes for get_chat_media (up to three).
    var viewtypes: [String] {
        switch self {
        case .members: []
        case .media: ["Image", "Gif", "Video"]
        case .files: ["File"]
        case .music: ["Audio"]
        case .voice: ["Voice"]
        case .links: ["Text"]
        }
    }
}

@MainActor @Observable
final class PeerInfoStore {
    let accountId: Int
    let chatId: Int
    private(set) var members: [PeerContact] = []
    private(set) var media: [PeerInfoPane: [ChatMessage]] = [:]
    /// `id` is the message and the link's place in it: stable when newer messages arrive on top.
    private(set) var links: [(id: String, url: URL)] = []
    private let client: any CoreClient
    private let reloader = Coalescer()
    /// Set by the screen; events reload with it so group member changes aren't skipped.
    private var isGroup = false
    /// Links scan only the newest text messages.
    private let linkScanLimit = 400

    init(client: any CoreClient, accountId: Int, chatId: Int) {
        self.client = client
        self.accountId = accountId
        self.chatId = chatId
    }

    var panes: [PeerInfoPane] {
        PeerInfoPane.allCases.filter {
            switch $0 {
            case .members: !members.isEmpty
            case .links: !links.isEmpty
            default: !(media[$0] ?? []).isEmpty
            }
        }
    }

    func handle(_ event: CoreEvent) {
        guard event.contextId == accountId else { return }
        switch event.kind {
        case .unknown("ContactsChanged"):
            // Account-wide (no chat id): a member's name or avatar may have changed.
            reload()
        case .chatModified, .msgsChanged, .incomingMsg:
            if event.chatId == chatId || event.chatId == 0 { reload() }
        default: break
        }
    }

    func reload(isGroup: Bool? = nil) {
        if let isGroup { self.isGroup = isGroup }
        reloader.run { await self.load() }
    }

    /// Loads now and returns when done: the chat awaits it before pushing the profile, so its panes are there from the first frame.
    func loadNow(isGroup: Bool) async {
        self.isGroup = isGroup
        await reloader.run { await self.load() }.value
    }

    /// Grid thumbnails decoded before the media pane is shown: the first screenful.
    private static let preparedThumbnails = 15

    private func load() async {
        if isGroup {
            do {
                let ids = try await client.request("get_chat_contacts", [accountId, chatId], as: [Int].self)
                let found = try await client.request("get_contacts_by_ids", [accountId, ids], as: [String: PeerContact].self)
                // Self first, then by name.
                members = ids.compactMap { found[String($0)] }.sorted {
                    ($0.id == 1 ? 0 : 1, $0.displayName.lowercased()) < ($1.id == 1 ? 0 : 1, $1.displayName.lowercased())
                }
            } catch {
                Log.warning("loading members failed: \(error)")
            }
        }
        for pane in PeerInfoPane.allCases where !pane.viewtypes.isEmpty {
            var params: [any Encodable & Sendable] = [accountId, chatId]
            for index in 0..<3 { params.append(index < pane.viewtypes.count ? pane.viewtypes[index] : nil as String?) }
            guard var ids = try? await client.request("get_chat_media", params, as: [Int].self) else { continue }
            if pane == .links { ids = Array(ids.suffix(linkScanLimit)) }
            let found = (try? await client.getMessages(accountId: accountId, messageIds: ids)) ?? [:]
            // Newest first.
            let messages: [ChatMessage] = ids.reversed().compactMap {
                if case .message(let message) = found[$0] { message } else { nil }
            }
            if pane == .links {
                links = messages.flatMap { message in
                    MessageLinks.webURLs(in: message.text).enumerated().map {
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

    func clearHistory() async {
        do {
            let ids = try await client.getMessageIds(accountId: accountId, chatId: chatId)
            guard !ids.isEmpty else { return }
            try await client.deleteMessages(accountId: accountId, messageIds: ids)
        } catch {
            Log.warning("clearing history failed: \(error)")
        }
        reload()
    }

    private func perform(_ method: String, _ params: [any Encodable & Sendable]) async {
        do { _ = try await client.request(method, params, as: CoreNull.self) } catch { Log.warning("\(method) failed: \(error)") }
    }

    func search(_ query: String) async -> [ChatMessage] {
        guard !query.isEmpty,
            let ids = try? await client.request(
                "search_messages", [accountId, query, chatId] as [any Encodable & Sendable],
                as: [Int].self),
            let found = try? await client.getMessages(accountId: accountId, messageIds: Array(ids.prefix(200)))
        else { return [] }
        return ids.prefix(200).compactMap { if case .message(let message) = found[$0] { message } else { nil } }
    }
}

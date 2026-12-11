import Chatmail
import CoreGraphics
import Foundation

/// Shared-media panes, in display order. Empty panes are hidden.
enum PeerInfoPane: String, CaseIterable, Identifiable {
    case members, media, files, music, voice, links, apps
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
        case .apps: ["Webxdc"]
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
                members = try await client.chatMembers(accountId: accountId, chatId: chatId)
            } catch {
                // The member list keeps what it showed.
            }
        }
        for pane in PeerInfoPane.allCases where !pane.viewtypes.isEmpty {
            var params: [any Encodable & Sendable] = [accountId, chatId]
            for index in 0..<3 { params.append(index < pane.viewtypes.count ? pane.viewtypes[index] : nil as String?) }
            guard var ids = try? await client.request("get_chat_media", params, as: [Int].self) else { continue }
            if pane == .links { ids = Array(ids.suffix(linkScanLimit)) }
            let found: [Int: MessageResult]
            do {
                found = ids.isEmpty ? [:] : try await client.getMessages(accountId: accountId, messageIds: ids)
            } catch {
                continue
            }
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
        reload()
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

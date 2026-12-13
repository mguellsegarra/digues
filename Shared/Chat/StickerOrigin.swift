import Chatmail
import Foundation

/// Where the pack of a received sticker can be found, in the order the add flow offers it.
enum StickerOrigin {
    /// A pack on this device already holds the sticker.
    case owned(StickerPack)
    /// A downloaded `.stickers.xdc` in this profile holds its pack, already checked by `StickerPackInstall`.
    case packMessage(ChatMessage)
    /// The `.tgs` names a bot that sends its pack; `botChat` is set when that bot is already a contact.
    case bot(StickerPackRef, invite: StickerPackRef.BotInvite, packTitle: String, botChat: (id: Int, name: String)?)
    /// Sent from a named pack this device lacks: kept in a pack of that name.
    case named(pack: String)
    /// Nothing names a pack: the user picks or names one.
    case unknown

    @MainActor
    static func resolve(_ message: ChatMessage, accountId: Int, client: any CoreClient, library: StickerLibrary) async
        -> StickerOrigin
    {
        // The library may not have been read yet in this chat.
        await library.reload().value
        if let file = message.file, let pack = await library.pack(holding: file) { return .owned(pack) }
        let ref =
            if let file = message.file, message.isLottieSticker { await LottieSticker.packRef(in: file) } else {
                StickerPackRef?.none
            }
        let packTitle = message.fileName.flatMap(Sticker.init(fileName:)).flatMap { StickerPackInstall.packName($0.pack) }
        if ref != nil || packTitle != nil,
            let found = await StickerPackInstall.findPackMessage(
                accountId: accountId, ref: ref, packTitle: packTitle, client: client)
        {
            await StickerPackInstall.shared.load(
                accountId: accountId, chatId: found.chatId, messageId: found.id, file: found.file, library: library)
            if StickerPackInstall.shared.state(accountId: accountId, messageId: found.id)?.pack != nil {
                return .packMessage(found)
            }
        }
        if let ref, let invite = ref.botInvite {
            let chat = await existingBotChat(accountId: accountId, address: invite.address, client: client)
            return .bot(ref, invite: invite, packTitle: packTitle ?? ref.pack, botChat: chat)
        }
        if let packTitle { return .named(pack: packTitle) }
        return .unknown
    }

    /// An existing non-blocked 1:1 chat with the bot at `address`, or nil when the user hasn't met this bot.
    static func existingBotChat(accountId: Int, address: String, client: any CoreClient) async -> (id: Int, name: String)? {
        guard let contactId = try? await client.request("lookup_contact_id_by_addr", [accountId, address], as: Int?.self),
            let contact = try? await client.request("get_contact", [accountId, contactId], as: PeerContact.self),
            !contact.isBlocked, contact.isBot,
            let chatId = try? await client.request("get_chat_id_by_contact_id", [accountId, contactId], as: Int?.self),
            chatId > DeepLink.lastSpecialChatId
        else { return nil }
        return (chatId, contact.displayName.isEmpty ? address : contact.displayName)
    }

    enum JoinError: LocalizedError {
        case refused
        var errorDescription: String? { String(localized: "Couldn’t connect to the sticker bot.") }
    }

    /// Starts a verified 1:1 chat with the bot from its invite; refuses anything but a contact invite and a blocked bot.
    /// The chat comes back before the handshake ends: wait for `isReady(contactId:)` before sending to it.
    static func joinBot(_ invite: StickerPackRef.BotInvite, accountId: Int, client: any CoreClient) async throws
        -> (id: Int, contactId: Int?, name: String?)
    {
        let scan = try await client.request("check_qr", [accountId, invite.qr], as: QRScan.self)
        guard !Task.isCancelled else { throw CancellationError() }
        guard scan.kind == "askVerifyContact" else { throw JoinError.refused }
        if let contactId = scan.contactId {
            let contact = try await client.request("get_contact", [accountId, contactId], as: PeerContact.self)
            guard !Task.isCancelled else { throw CancellationError() }
            let addressMatches =
                contact.address.isEmpty || contact.address.caseInsensitiveCompare(invite.address) == .orderedSame
            guard !contact.isBlocked, addressMatches else { throw JoinError.refused }
        }
        let chatId = try await client.request("secure_join", [accountId, invite.qr], as: Int.self)
        guard !Task.isCancelled else { throw CancellationError() }
        let name = try? await client.getBasicChatInfo(accountId: accountId, chatId: chatId).name
        return (chatId, scan.contactId, name?.isEmpty == false ? name : nil)
    }

    /// Whether the bot's key arrived, so a message to it can be encrypted and sent.
    static func isReady(contactId: Int, accountId: Int, client: any CoreClient) async -> Bool {
        (try? await client.request("get_contact", [accountId, contactId], as: PeerContact.self))?.e2eeAvail == true
    }
}

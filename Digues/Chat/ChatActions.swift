import Chatmail
import SwiftUI

/// Shared contract between the chat pieces (history, bubbles, composer, attachments, media viewer).
/// ChatScreen fills it from ChatStore; views only call it.
/// A class so the environment value stays the same across the screen's updates: closures can't be compared, and a new
/// value would invalidate every row that reads it.
@MainActor final class ChatActions {
    private(set) lazy var stickerFlight = StickerFlight()
    var reply: (ChatMessage) -> Void = { _ in }
    var canReplyPrivately: (ChatMessage) -> Bool = { _ in false }
    var replyPrivately: (ChatMessage) -> Void = { _ in }
    /// Opens the 1:1 profile screen for a contact id (message sender, mention, vCard).
    var openSenderProfile: (Int) -> Void = { _ in }
    /// nil removes the own reaction.
    var react: (ChatMessage, String?) -> Void = { _, _ in }
    var edit: (ChatMessage) -> Void = { _ in }
    var forward: (ChatMessage) -> Void = { _ in }
    var copy: (ChatMessage) -> Void = { _ in }
    /// Shows a received message as it arrived, before its links were cleaned.
    var showOriginal: (ChatMessage) -> Void = { _ in }
    var deleteForMe: (ChatMessage) -> Void = { _ in }
    var deleteForAll: (ChatMessage) -> Void = { _ in }
    /// Enters multi-message selection starting with this message.
    var select: (ChatMessage) -> Void = { _ in }
    /// Opens the full-screen media viewer on this image or video.
    var openMedia: (ChatMessage) -> Void = { _ in }
    /// Opens a file with Quick Look.
    var openFile: (ChatMessage) -> Void = { _ in }
    /// The profile the chat belongs to, for what a row looks up by message id.
    var accountId = 0
    /// The profile's own name; core calls the self contact "Me".
    var selfName: () -> String? = { nil }
    /// Opens a webxdc app message in its runner.
    var openWebxdc: (ChatMessage) -> Void = { _ in }
    /// Parent webxdc app message id when `id` is a `WebxdcInfoMessage` row.
    var webxdcInfoParent: (Int) -> Int? = { _ in nil }
    /// Opens the parent webxdc app of a `WebxdcInfoMessage` row, at its `href` if set.
    var openWebxdcInfo: (Int) -> Void = { _ in }
    /// Scrolls the history to a message (tap on a reply quote).
    var jumpTo: (Int) -> Void = { _ in }
    /// Jumps to a reply quote, switching chats when the quote came from another conversation.
    var jumpToQuote: (MessageQuote) -> Void = { _ in }
    /// Downloads a partially fetched message (downloadState "Available").
    var download: (ChatMessage) -> Void = { _ in }
    /// Pins (true) or unpins (false) a message.
    var pin: (ChatMessage, Bool) -> Void = { _, _ in }
    var isPinned: (ChatMessage) -> Bool = { _ in false }
    /// Shows the message's delivery details.
    var info: (ChatMessage) -> Void = { _ in }
    /// Who read an outgoing message and when; empty when core can't tell.
    var readReceipts: (ChatMessage) async -> [MessageReadReceipt] = { _ in [] }
    /// Total read receipts on an outgoing group or channel message; nil when unavailable.
    var readReceiptCount: (ChatMessage) async -> Int? = { _ in nil }
    var isGroup: () -> Bool = { false }
    /// Groups and outgoing channels show aggregate read counts instead of a single timestamp.
    var isMultiUser: () -> Bool = { false }
    var isSelfTalk: () -> Bool = { false }
    var saveLink: (ChatMessage) -> MessageSaveLink? = { _ in nil }
    var toggleSave: (ChatMessage) -> Void = { _ in }
    var openOriginal: (ChatMessage) -> Void = { _ in }
    /// Sends a failed message again.
    var resend: (ChatMessage) -> Void = { _ in }
    /// Keeps a received sticker in a local pack.
    var addSticker: (ChatMessage) -> Void = { _ in }
    /// Reads a `.stickers.xdc` manifest for its count (StickerPackInstall).
    var loadStickerPack: (ChatMessage) async -> Void = { _ in }
    var addStickerPack: (ChatMessage) -> Void = { _ in }
    /// Confirms a sticker or pack kept from this chat with a toast above the composer.
    var showStickerToast: (StickerPackToast) -> Void = { _ in }
    /// Shows a checked pack's stickers before they are added.
    var previewStickerPack: (ChatMessage) -> Void = { _ in }
    /// Reads a sticker catalog webxdc's `packs.json` so it can open natively.
    var loadStickerCatalog: (ChatMessage) async -> Void = { _ in }
    /// Opens a checked sticker catalog in the native browser sheet.
    var openStickerCatalog: (ChatMessage, StickerCatalog) -> Void = { _, _ in }
    /// Sends a sticker file under its library name; false when it wasn't sent.
    var sendSticker: (URL, String) async -> Bool = { _, _ in false }
    /// The message was sent with its link preview removed.
    var hidesLinkPreview: (ChatMessage) -> Bool = { _ in false }
    /// How a call message's call went, once loaded.
    var callInfo: (ChatMessage) -> CallInfo? = { _ in nil }
    /// Who reacted, for chips that show avatars.
    var reactors: (ChatMessage) -> MessageReactors? = { _ in nil }
    /// Calls the chat's peer back, by voice or video like the call message.
    var call: (ChatMessage) -> Void = { _ in }
    /// Places and live points of the chat, for location bubbles.
    var locations: ChatLocations?
    /// Opens the map on a place or a live location.
    var openLocation: (ChatMessage) -> Void = { _ in }
    /// Opens the 1:1 chat with a contact.
    var openContact: (Int) -> Void = { _ in }
    /// Sends a `/command` tapped in a bot's message.
    var sendCommand: (String) -> Void = { _ in }
    /// Parsed vCard payload for a contact-card message, once loaded.
    var vcard: (ChatMessage) -> VCardMessageData? = { _ in nil }
    /// Imports a received single-contact vCard if needed and opens its 1:1 chat.
    var messageVCard: (ChatMessage, VCardMessageData) -> Void = { _, _ in }
    /// Imports a received single-contact vCard if needed and pushes its profile detail screen.
    var openVCardProfile: (ChatMessage, VCardMessageData) -> Void = { _, _ in }
    /// Opens the multi-contact vCard sheet.
    var viewVCardContacts: (ChatMessage, VCardMessageData) -> Void = { _, _ in }
    /// This is the sender's newest live location message: older ones read as ended.
    var isLatestLiveStart: (ChatMessage) -> Bool = { _ in false }
    /// Timestamp of the last bubble tap action (opening media, etc.) so `dismissTap` doesn't race it.
    var lastBubbleActionAt: CFTimeInterval = 0

    nonisolated init() {}
}

/// Not `@Entry`: its default is computed on every read, a new instance each time.
private struct ChatActionsKey: EnvironmentKey {
    static let defaultValue = ChatActions()
}

extension EnvironmentValues {
    var chatActions: ChatActions {
        get { self[ChatActionsKey.self] }
        set { self[ChatActionsKey.self] = newValue }
    }
}

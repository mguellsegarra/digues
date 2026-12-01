import Chatmail
import SwiftUI

/// Shared contract between the chat pieces (history, bubbles, composer, attachments, media viewer).
/// ChatScreen fills it from ChatStore; views only call it.
/// A class so the environment value stays the same across the screen's updates: closures can't be compared, and a new
/// value would invalidate every row that reads it.
@MainActor final class ChatActions {
    var reply: (ChatMessage) -> Void = { _ in }
    /// nil removes the own reaction.
    var react: (ChatMessage, String?) -> Void = { _, _ in }
    var edit: (ChatMessage) -> Void = { _ in }
    var forward: (ChatMessage) -> Void = { _ in }
    var copy: (ChatMessage) -> Void = { _ in }
    var deleteForMe: (ChatMessage) -> Void = { _ in }
    var deleteForAll: (ChatMessage) -> Void = { _ in }
    /// Opens the full-screen media viewer on this image or video.
    var openMedia: (ChatMessage) -> Void = { _ in }
    /// Opens a file with Quick Look.
    var openFile: (ChatMessage) -> Void = { _ in }
    /// Scrolls the history to a message (tap on a reply quote).
    var jumpTo: (Int) -> Void = { _ in }
    /// Downloads a partially fetched message (downloadState "Available").
    var download: (ChatMessage) -> Void = { _ in }
    /// Pins (true) or unpins (false) a message.
    var pin: (ChatMessage, Bool) -> Void = { _, _ in }
    var isPinned: (ChatMessage) -> Bool = { _ in false }
    /// Keeps a received sticker in a local pack.
    var addSticker: (ChatMessage) -> Void = { _ in }
    /// The message was sent with its link preview removed.
    var hidesLinkPreview: (ChatMessage) -> Bool = { _ in false }
    /// How a call message's call went, once loaded.
    var callInfo: (ChatMessage) -> CallInfo? = { _ in nil }
    /// Calls the chat's peer back, by voice or video like the call message.
    var call: (ChatMessage) -> Void = { _ in }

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

/// What the composer is doing besides writing a new message.
enum ComposerMode: Equatable {
    case reply(ChatMessage)
    case edit(ChatMessage)

    var message: ChatMessage {
        switch self {
        case .reply(let m), .edit(let m): m
        }
    }

    static func == (a: ComposerMode, b: ComposerMode) -> Bool {
        switch (a, b) {
        case (.reply(let x), .reply(let y)), (.edit(let x), .edit(let y)): x.id == y.id
        default: false
        }
    }
}

/// A file picked to send. `url` is a private copy the app may hand to core (core moves/deduplicates it).
struct OutgoingAttachment: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    /// Core viewtype: "Image", "Gif", "Sticker", "Video", "File", "Audio", "Voice".
    let viewtype: String
    let filename: String
}

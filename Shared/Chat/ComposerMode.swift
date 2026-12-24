import Chatmail
import Foundation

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
    let id: UUID
    let url: URL
    /// Core viewtype: "Image", "Gif", "Sticker", "Video", "File", "Audio", "Voice".
    let viewtype: String
    let filename: String
    var concealment: MediaConcealment

    var isSpoiler: Bool { concealment.isHidden }

    init(
        id: UUID = UUID(), url: URL, viewtype: String, filename: String,
        concealment: MediaConcealment = .none
    ) {
        self.id = id
        self.url = url
        self.viewtype = viewtype
        self.filename = filename
        self.concealment = concealment
    }

    /// Returns a copy with `concealment` updated while preserving `id` for retry matching.
    func withConcealment(_ concealment: MediaConcealment) -> OutgoingAttachment {
        OutgoingAttachment(id: id, url: url, viewtype: viewtype, filename: filename, concealment: concealment)
    }
}

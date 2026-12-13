import Chatmail
import Foundation

/// What a message draws inside (or instead of) its bubble.
enum BubbleContentKind: Equatable {
    /// `emoji`: a text of 1 to 3 emoji, drawn large without a bubble.
    /// `location`: a place on a map, or the opening message of a live location.
    case text, media, sticker, file, voice, emoji, call, location

    /// The preference is read as rows are built: a chat isn't on screen while Settings changes it.
    init(_ message: ChatMessage, showsLargeEmoji: Bool = MediaPreferences.showsLargeEmoji) {
        if message.isLocation {
            self = .location
            return
        }
        switch message.viewType {
        case "Image", "Gif", "Video": self = .media
        case "Sticker": self = message.file == nil ? .text : .sticker
        // Core files a received Lottie sticker as a plain file. One with a caption stays a file so the text shows, and
        // so does one too large to open or that failed to open.
        case "File" where message.isLottieStickerFile:
            self = .sticker
        case "Voice": self = .voice
        case "Call": self = .call
        case "File", "Audio", "Webxdc", "Vcard": self = .file
        default:
            // A reply, forward or reactions keep the bubble, which draws them.
            let plain = message.quote == nil && !(message.isForwarded ?? false) && (message.reactions?.reactions ?? []).isEmpty
            self = showsLargeEmoji && plain && message.file == nil && Self.isLargeEmoji(message.text) ? .emoji : .text
        }
    }

    static func isLargeEmoji(_ text: String) -> Bool {
        let characters = text.filter { !$0.isWhitespace }
        return (1...3).contains(characters.count) && characters.allSatisfy(DiguesAvatarPalette.isEmojiCharacter)
    }
}

extension ChatMessage {
    /// A gzipped Lottie animation (`.tgs`), recognised by its type or name.
    var isLottieSticker: Bool {
        guard let file else { return false }
        return StickerSummary.isLottieFile(fileName: fileName, file: file, mime: fileMime)
    }

    /// A received `.tgs` file eligible to render and summarize as a sticker (captionless, within size limit, not refused).
    var isLottieStickerFile: Bool {
        let refused = LottieSticker.isRefused(file ?? "")
        return StickerSummary.isLottieStickerFile(
            viewType: viewType, text: text, file: file, fileName: fileName, fileMime: fileMime,
            fileBytes: fileBytes, isRefused: refused)
    }

    /// Formatted sticker summary ("Sticker ❤️" or "Sticker"), or nil when the message is not a sticker.
    func stickerSummary(bundle: Bundle = .main) -> String? {
        let refused = LottieSticker.isRefused(file ?? "")
        return StickerSummary.summary(
            viewType: viewType, text: text, file: file, fileName: fileName, fileMime: fileMime,
            fileBytes: fileBytes, isRefused: refused, bundle: bundle)
    }

    /// A captionless photo, GIF, video or album draws its reactions under the bubble instead of inside it.
    func reactionsOutsideBubble(album: [ChatMessage] = []) -> Bool {
        BubbleContentKind(self) == .media && text.isEmpty
            && (album.isEmpty ? [self] : album).contains { $0.reactions?.reactions.isEmpty == false }
    }
}

extension BubbleMergePosition {
    /// Reactions under the bubble take the tail's place: the bottom corner on that side merges.
    var mergedBelow: BubbleMergePosition {
        switch self {
        case .standalone: .first
        case .last: .middle
        default: self
        }
    }
}

import Chatmail
import Foundation

/// Which pin the bar shows, oldest first as core lists them.
enum PinnedCycle {
    /// The remembered pin, or the newest when it is unset or no longer pinned.
    static func shown(_ id: Int?, in ids: [Int]) -> Int? {
        ids.lastIndex { $0 == id } ?? (ids.isEmpty ? nil : ids.count - 1)
    }

    /// Each tap steps to the pin before; nil after the oldest goes back to following the newest.
    static func previous(_ index: Int) -> Int? { index > 0 ? index - 1 : nil }
}

extension ChatMessage {
    var pinnedSummary: String {
        if !text.isEmpty { return text.replacingOccurrences(of: "\n", with: " ") }
        return kindName ?? fileName ?? String(localized: "Message")
    }

    /// What a message without text is called; nil for kinds better known by their file name.
    var kindName: String? {
        switch viewType {
        case "Image": String(localized: "Photo")
        case "Video": String(localized: "Video")
        case "Voice": String(localized: "Voice message")
        case "Gif": String(localized: "GIF")
        case "Sticker": String(localized: "Sticker")
        case "Vcard": String(localized: "Contact")
        #if os(iOS)
            case "File" where BubbleContentKind(self) == .sticker: String(localized: "Sticker")
        #endif
        default: nil
        }
    }
}

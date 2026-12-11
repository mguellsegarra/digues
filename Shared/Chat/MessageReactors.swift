import Chatmail
import Foundation

/// The contacts behind a message's reaction chips. `get_message_reactions` names them; the package's
/// `MessageReactions` only carries the counts.
struct MessageReactors: Equatable, Sendable {
    /// The reactions the contacts were read for; another set reads them again.
    let reactions: MessageReactions
    let byEmoji: [String: [ContactInfo]]

    /// A chip shows its reactors' avatars instead of the count up to this many.
    static let maxAvatars = 3

    /// `get_message_reactions`, only the part the package leaves out.
    struct Response: Decodable, Sendable {
        let reactionsByContact: [Int: [String]]
    }

    /// Contact ids by emoji, in contact id order so the avatars keep their places across reloads.
    static func contactIds(_ response: Response) -> [String: [Int]] {
        var ids: [String: [Int]] = [:]
        for (contact, emojis) in response.reactionsByContact.sorted(by: { $0.key < $1.key }) {
            for emoji in emojis { ids[emoji, default: []].append(contact) }
        }
        return ids
    }

    /// Whether a chip with this reaction shows avatars, so the store reads who reacted.
    static func showsAvatars(_ reaction: MessageReactions.Reaction) -> Bool {
        reaction.count > 0 && reaction.count <= maxAvatars
    }

    /// The avatars for a chip, or nil when it shows the count.
    func avatars(for reaction: MessageReactions.Reaction) -> [ContactInfo]? {
        guard Self.showsAvatars(reaction), let contacts = byEmoji[reaction.emoji], contacts.count == reaction.count
        else { return nil }
        return contacts
    }

    /// "👍 from Anna and Ben", what a chip with avatars says to VoiceOver.
    static func spokenLabel(_ contacts: [ContactInfo], emoji: String) -> String {
        let names = contacts.map(\.displayName).formatted(.list(type: .and))
        return String(localized: "\(emoji) from \(names)")
    }
}

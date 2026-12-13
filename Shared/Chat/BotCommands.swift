import Chatmail
import Foundation

/// A command a bot answers to, offered after `/` at the start of the composer.
struct BotCommand: Hashable, Sendable {
    /// Without the slash.
    let name: String
    /// Bot-supplied text, shown as is; empty when the bot gave none.
    let description: String
    /// The bot that offers it, for the row's avatar.
    var bot: MentionRoster.Member?
}

/// Core has no command list for bots, so the list comes from what is already synced: `/name - description` lines in
/// the bot's status, then `/name` tokens in the bot's messages and in the user's own messages to it.
enum BotCommands {
    private nonisolated static var statusLine: Regex<(Substring, Substring, Substring?)> {
        #/^\s*/([A-Za-z0-9_]{1,32})(?:@\S+)?\s*(?:[-–—:]\s*(.*?))?\s*$/#
    }
    private nonisolated static var token: Regex<(Substring, Substring)> { #/(?:^|[^\w/])/([A-Za-z0-9_]{1,32})(?![\w/])/# }

    nonisolated static func parse(status: String, bot: MentionRoster.Member? = nil) -> [BotCommand] {
        status.split(whereSeparator: \.isNewline).compactMap { line in
            guard let match = try? statusLine.wholeMatch(in: line) else { return nil }
            return BotCommand(name: String(match.1), description: match.2.map(String.init) ?? "", bot: bot)
        }
    }

    /// Where `/name` is written in `text`, slash included, for links in the history.
    nonisolated static func spans(in text: String) -> [(range: NSRange, command: String)] {
        text.matches(of: token).map { match in
            let range = text.index(before: match.1.startIndex)..<match.1.endIndex
            return (NSRange(range, in: text), String(text[range]))
        }
    }

    /// Commands written in messages, newest first.
    nonisolated static func seen(in messages: [ChatMessage], botIds: Set<Int>) -> [String] {
        var names: [String] = []
        for message in messages.reversed() {
            let fromBot = botIds.contains(message.fromId)
            guard fromBot || (message.isOutgoing && MessageLinks.isBotCommand(message.text)) else { continue }
            // Only the first token of an outgoing message is a command; the rest are its arguments.
            let found = message.text.matches(of: token).map { String($0.1) }
            names += fromBot ? found : Array(found.prefix(1))
        }
        var unique = Set<String>()
        return names.filter { unique.insert($0.lowercased()).inserted }
    }

    /// The status list first, then commands only seen in the chat.
    nonisolated static func merge(status: [BotCommand], seen: [String], bot: MentionRoster.Member?) -> [BotCommand] {
        var unique = Set<String>()
        return (status + seen.map { BotCommand(name: $0, description: "", bot: bot) }).filter {
            unique.insert($0.name.lowercased()).inserted
        }
    }

    /// `/`, `/st` with no space yet: the commands whose name starts with what is typed.
    nonisolated static func suggestions(for text: String, in commands: [BotCommand]) -> [BotCommand] {
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace) else { return [] }
        let typed = text.dropFirst().lowercased()
        return commands.filter { $0.name.lowercased().hasPrefix(typed) }
    }
}

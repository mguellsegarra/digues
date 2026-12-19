import Chatmail
import Foundation
import Testing

@testable import Digues

/// A muted group still notifies a message quoting one of yours or mentioning you, unless the profile turned that off.
struct MutedReplyNotificationTests {
    /// Message 2 follows message 1, whose author is `earlierAuthor`; it quotes it only when `quotes`.
    private struct Core: CoreClient {
        let mutesReplies: Bool
        let earlierAuthor: Int
        let quotes: Bool
        var text: String = "m"
        var senderId: Int = 5
        var isInfo: Bool = false
        var quotedFails: Bool = false
        var ownDisplayName: String? = "urgui"
        var failChatContacts: Bool = false

        func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws
            -> R
        {
            let json: String
            switch method {
            case "get_config": json = mutesReplies ? #""1""# : "null"
            case "get_message":
                let id = params[1] as? Int ?? 0
                if id == 1, quotedFails { throw CocoaError(.fileReadUnknown) }
                let from = id == 1 ? earlierAuthor : senderId
                // Core sets parentId on every message, quoted or not.
                let quote = id == 2 && quotes ? #","quote":{"kind":"WithMessage","text":"m","messageId":1}"# : ""
                let escaped = String(data: try JSONEncoder().encode(id == 2 ? text : "m"), encoding: .utf8) ?? #""m""#
                json = """
                    {"id":\(id),"chatId":10,"fromId":\(from),"text":\(escaped),"state":10,"timestamp":1,"sortTimestamp":1,
                     "receivedTimestamp":1,"sender":{"id":\(from),"displayName":"A","address":"a@example.org","color":"#876492"},
                     "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":\(id == 2 && isInfo),"systemMessageType":"Unknown",
                     "parentId":\(id == 2 ? "1" : "null")\(quote)}
                    """
            case "get_contact":
                json = """
                    {"id":1,"displayName":"Me","address":"urgui@example.org","color":"#876492"}
                    """
            case "get_chat_contacts":
                if failChatContacts { throw CocoaError(.featureUnsupported) }
                json = "[1,5,6]"
            case "get_contacts_by_ids":
                json = """
                    {
                      "1":{"id":1,"displayName":"Me","address":"urgui@example.org","status":"","isBlocked":false,"isBot":false,"lastSeen":0},
                      "5":{"id":5,"displayName":"Marc","address":"marc@example.org","status":"","isBlocked":false,"isBot":false,"lastSeen":0},
                      "6":{"id":6,"displayName":"urgui bot","address":"bot@example.org","status":"","isBlocked":false,"isBot":true,"lastSeen":0}
                    }
                    """
            case "get_account_info":
                let name = ownDisplayName.map { "\"\($0)\"" } ?? "null"
                json = """
                    {"kind":"Configured","id":1,"displayName":\(name),"addr":"urgui@example.org","color":"#876492"}
                    """
            default: throw CocoaError(.featureUnsupported)
            }
            return try JSONDecoder().decode(R.self, from: Data(json.utf8))
        }
    }

    private func chat(muted: Bool, type: String) throws -> ChatInfo {
        let json = """
            {"id":10,"name":"Team","chatType":"\(type)","color":"#876492","archived":false,"pinned":false,
             "isMuted":\(muted),"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false}
            """
        return try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
    }

    @Test(arguments: [
        (false, "Single", false, 5, false, 5, true),  // not muted
        (true, "Group", false, 1, true, 5, true),  // quotes me
        (true, "Group", false, 1, false, 5, false),  // follows my message without quoting it
        (true, "Group", false, 5, true, 5, false),  // quotes someone else
        (true, "Group", true, 1, true, 5, false),  // turned off
        (true, "Single", false, 1, true, 5, false),  // only groups
        (true, "Group", false, 1, true, 1, false),  // own outgoing message quoting me
    ])
    func notifies(
        muted: Bool, type: String, mutesReplies: Bool, earlierAuthor: Int, quotes: Bool, senderId: Int, expected: Bool
    ) async throws {
        let core = Core(mutesReplies: mutesReplies, earlierAuthor: earlierAuthor, quotes: quotes, senderId: senderId)
        let result = try await MessageNotification.notifies(
            try chat(muted: muted, type: type), accountId: 1, msgId: 2, client: core)
        #expect(result == expected)
    }

    @Test(arguments: [
        ("Group", false, "@urgui hola", 5, false, false, false, "urgui" as String?, true),  // display name mention
        ("Group", false, "ei @URGUI!", 5, false, false, false, "urgui" as String?, true),  // case-insensitive with punctuation
        ("Group", false, "@urgui@example.org hola", 5, false, false, false, "urgui" as String?, true),  // address mention
        ("Group", false, "@urgui@example.org hola", 5, false, false, false, "" as String?, true),  // addr without name
        ("Group", false, "@urgui hola", 5, false, true, false, "urgui" as String?, true),  // quotes other + mentions
        ("Group", false, "@urgui hola", 5, false, true, true, "urgui" as String?, true),  // quote fails + mentions
        ("Group", false, "@Me hola", 5, false, false, false, "" as String?, false),  // core's placeholder name never matches
        ("Group", false, "@urgui bot hola", 5, false, false, false, "urgui" as String?, false),  // longer member name wins
        ("Group", false, "@urgui2 hola", 5, false, false, false, "urgui" as String?, false),  // word continues
        ("Group", false, "write to urgui@example.org", 5, false, false, false, "urgui" as String?, false),  // plain email address
        ("Group", false, "@Marc hola", 5, false, false, false, "urgui" as String?, false),  // mentions someone else
        ("Group", false, "@urgui hola", 5, true, false, false, "urgui" as String?, false),  // info/system message
        ("Group", true, "@urgui hola", 5, false, false, false, "urgui" as String?, false),  // turned off
        ("Single", false, "@urgui hola", 5, false, false, false, "urgui" as String?, false),  // only groups
        ("Group", false, "@urgui hola", 1, false, false, false, "urgui" as String?, false),  // own outgoing message
    ])
    func notifiesOnMention(
        type: String, mutesReplies: Bool, text: String, senderId: Int, isInfo: Bool, quotes: Bool, quotedFails: Bool,
        ownDisplayName: String?, expected: Bool
    ) async throws {
        let core = Core(
            mutesReplies: mutesReplies, earlierAuthor: 5, quotes: quotes, text: text, senderId: senderId,
            isInfo: isInfo, quotedFails: quotedFails, ownDisplayName: ownDisplayName)
        let result = try await MessageNotification.notifies(
            try chat(muted: true, type: type), accountId: 1, msgId: 2, client: core)
        #expect(result == expected)
    }

    @Test(arguments: ["@Marc hola", "write to urgui@example.org"])
    func skipsMemberFetchWhenTextCannotMentionMe(text: String) async throws {
        let core = Core(mutesReplies: false, earlierAuthor: 5, quotes: false, text: text, failChatContacts: true)
        let result = try await MessageNotification.notifies(
            try chat(muted: true, type: "Group"), accountId: 1, msgId: 2, client: core)
        #expect(result == false)
    }
}

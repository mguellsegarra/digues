import Chatmail
import Foundation
import Testing

@testable import Digues

/// A muted group still notifies a message quoting one of yours, unless the profile turned that off.
struct MutedReplyNotificationTests {
    /// Message 2 follows message 1, whose author is `earlierAuthor`; it quotes it only when `quotes`.
    private struct Core: CoreClient {
        let mutesReplies: Bool
        let earlierAuthor: Int
        let quotes: Bool

        func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws
            -> R
        {
            let json: String
            switch method {
            case "get_config": json = mutesReplies ? #""1""# : "null"
            case "get_message":
                let id = params[1] as? Int ?? 0
                let from = id == 1 ? earlierAuthor : 5
                // Core sets parentId on every message, quoted or not.
                let quote = id == 2 && quotes ? #","quote":{"kind":"WithMessage","text":"m","messageId":1}"# : ""
                json = """
                    {"id":\(id),"chatId":10,"fromId":\(from),"text":"m","state":10,"timestamp":1,"sortTimestamp":1,
                     "receivedTimestamp":1,"sender":{"id":\(from),"displayName":"A","address":"a@example.org","color":"#876492"},
                     "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown",
                     "parentId":\(id == 2 ? "1" : "null")\(quote)}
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
        (false, "Single", false, 5, false, true),  // not muted
        (true, "Group", false, 1, true, true),  // quotes me
        (true, "Group", false, 1, false, false),  // follows my message without quoting it
        (true, "Group", false, 5, true, false),  // quotes someone else
        (true, "Group", true, 1, true, false),  // turned off
        (true, "Single", false, 1, true, false),  // only groups
    ])
    func notifies(muted: Bool, type: String, mutesReplies: Bool, earlierAuthor: Int, quotes: Bool, expected: Bool)
        async throws
    {
        let core = Core(mutesReplies: mutesReplies, earlierAuthor: earlierAuthor, quotes: quotes)
        let result = try await MessageNotification.notifies(
            try chat(muted: muted, type: type), accountId: 1, msgId: 2, client: core)
        #expect(result == expected)
    }
}

import Foundation

/// A link Digues handles itself instead of handing it to the system.
/// Parsing is strict (deltachat-ios #3260/#3262): a malformed link is rejected here, before anything reaches core.
enum DeepLink: Equatable {
    /// Text for core's `check_qr`: invites, relay/login codes, fingerprints and addresses.
    case qr(String)
    /// `digues://chat?accountId=…&chatId=…`: opens a chat in a named profile.
    case chat(accountId: Int, chatId: Int)

    /// Chat ids up to this are core's special ids (trash, archive link…), never a real chat.
    static let lastSpecialChatId = 9
    /// Longest text passed to `check_qr`; real codes are a few hundred bytes.
    static let maxQRLength = 4096

    init?(_ url: URL) {
        switch url.scheme?.lowercased() {
        case "openpgp4fpr", "dcaccount", "dclogin", "mailto":
            self.init(qrText: url.absoluteString)
        case "https":
            // Delta Chat invite links carry the whole invite in the fragment.
            guard url.host()?.lowercased() == "i.delta.chat", url.fragment?.isEmpty == false else { return nil }
            self.init(qrText: url.absoluteString)
        case "digues":
            guard url.host() == "chat",
                let query = Self.query(url),
                let accountId = Self.id(query["accountId"]),
                let chatId = Self.id(query["chatId"]),
                chatId > Self.lastSpecialChatId
            else { return nil }
            self = .chat(accountId: accountId, chatId: chatId)
        default:
            return nil
        }
    }

    private init?(qrText: String) {
        guard !qrText.isEmpty, qrText.utf8.count <= Self.maxQRLength else { return nil }
        self = .qr(qrText)
    }

    /// A core id from a link: plain ASCII digits, 1 ... UInt32.max. Rejects signs, spaces, blanks and overflow.
    static func id(_ text: String?) -> Int? {
        guard let text, !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
            let value = UInt32(text), value != 0
        else { return nil }
        return Int(value)
    }

    /// Query items by name; nil when a name repeats, so `chatId=1&chatId=2` can't pick either.
    private static func query(_ url: URL) -> [String: String]? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var result: [String: String] = [:]
        for item in items {
            guard result[item.name] == nil else { return nil }
            result[item.name] = item.value ?? ""
        }
        return result
    }
}

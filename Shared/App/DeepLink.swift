import Foundation

/// A chat waiting to be shown, with the profile it belongs to and an optional target message.
struct PendingChat: Equatable {
    let accountId: Int
    let chatId: Int
    var messageId: Int? = nil
    var webxdc: PendingWebxdc? = nil
}

/// A webxdc app to open after its chat is shown, optionally at a relative `href`.
struct PendingWebxdc: Equatable, Sendable {
    let messageId: Int
    let href: String?
}

/// A link Digues handles itself instead of handing it to the system.
/// Parsing is strict (deltachat-ios #3260/#3262): a malformed link is rejected here, before anything reaches core.
enum DeepLink: Equatable {
    /// Text for core's `check_qr`: invites, relay/login codes, fingerprints and addresses.
    case qr(String)
    /// `digues://chat?accountId=…&chatId=…`: opens a chat in a named profile.
    case chat(accountId: Int, chatId: Int)
    /// Keep the tap distinct from external URLs even when queued during startup.
    case notification(PendingChat)

    /// Chat ids up to this are core's special ids (trash, archive link…), never a real chat.
    static let lastSpecialChatId = 9
    /// Longest text passed to `check_qr`; real codes are a few hundred bytes.
    static let maxQRLength = 4096
    static let coreInviteHost = "i.delta.chat"
    /// Opens Digues on iPhone; its page sends everyone else to the same invite on `coreInviteHost`.
    static let inviteHost = "i.digues.me"

    /// Core's invite link moved to `inviteHost`, for links and QR codes. A phone camera opens it in Digues or on its
    /// page; the invite screen can still show core's link for a Delta Chat app's scanner.
    static func shareable(_ invite: String) -> String {
        let prefix = "https://\(coreInviteHost)/#"
        guard invite.hasPrefix(prefix) else { return invite }
        return "https://\(inviteHost)/#" + invite.dropFirst(prefix.count)
    }

    init?(_ url: URL) {
        switch url.scheme?.lowercased() {
        case "openpgp4fpr", "dcaccount", "dclogin", "mailto":
            self.init(qrText: url.absoluteString)
        case "https":
            // Invite links carry the whole invite in the fragment; core's `check_qr` only knows its own host.
            guard let host = url.host()?.lowercased(), [Self.coreInviteHost, Self.inviteHost].contains(host),
                let fragment = url.fragment(percentEncoded: true), !fragment.isEmpty
            else { return nil }
            self.init(qrText: host == Self.inviteHost ? "https://\(Self.coreInviteHost)/#\(fragment)" : url.absoluteString)
        case "digues" where url.host() == "invite":
            // The invite page's button, for in-app browsers that never hand `inviteHost` links to Digues.
            guard let fragment = url.fragment(percentEncoded: true), !fragment.isEmpty else { return nil }
            self.init(qrText: "https://\(Self.coreInviteHost)/#\(fragment)")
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

    /// Text for `check_qr` from what someone pasted, typed or scanned: a link alone, a link inside a shared invite
    /// message ("Chat with me on Digues: https://…"), or an invite's code copied without its link ("FPR&a=…").
    /// Anything else goes to core as it is.
    static func pasted(_ text: String) -> String {
        // Word by word only: URL(string:) escapes spaces, so the whole text would glue a sentence onto the last parameter.
        for word in text.split(whereSeparator: \.isWhitespace) {
            if let url = URL(string: String(word)), case .qr(let qr)? = DeepLink(url) { return qr }
        }
        // An invite code is a 40-digit hex fingerprint, then `&a=…`; core reads it only on its invite link.
        let code = text.hasPrefix("#") ? String(text.dropFirst()) : text
        if code.count > 41, code.prefix(40).allSatisfy(\.isHexDigit), code.dropFirst(40).first == "&",
            let url = URL(string: "https://\(coreInviteHost)/#\(code)"), case .qr(let qr)? = DeepLink(url)
        {
            return qr
        }
        return text
    }

    /// The invite in what another app shared: one link to a person, group or channel, and nothing else.
    static func sharedInvite(_ texts: [String]) -> String? {
        guard texts.count == 1, let text = texts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
            let url = URL(string: text), ["https", "openpgp4fpr"].contains(url.scheme?.lowercased()),
            case .qr(let qr)? = DeepLink(url)
        else { return nil }
        return qr
    }
}

/// What `check_qr` returns; only the fields the prompts show. Field names are snake_case on the wire.
struct QRScan: Decodable, Sendable {
    let kind: String
    let contactId: Int?
    let grpname: String?
    let name: String?
    let domain: String?
    let address: String?
    let url: String?
    let text: String?
    let draft: String?
    let host: String?
    let port: Int?

    enum CodingKeys: String, CodingKey {
        case kind, grpname, name, domain, address, url, text, draft, host, port
        case contactId = "contact_id"
    }
}

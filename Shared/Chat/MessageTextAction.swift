import Foundation

/// Internal links the history handles itself: copying a code span, asking before a link whose text hides its
/// address, opening a mentioned contact and sending a bot command.
enum MessageTextAction {
    private static let copyScheme = "digues-copy"
    private static let confirmScheme = "digues-confirm"
    private static let mentionScheme = "digues-mention"
    private static let commandScheme = "digues-command"

    case copy(String)
    case confirm(URL)
    case mention(contactId: Int)
    /// The command with its slash, as written.
    case command(String)

    init?(_ url: URL) {
        guard let scheme = url.scheme,
            let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        else { return nil }
        switch scheme {
        case Self.copyScheme: self = .copy(value)
        case Self.confirmScheme:
            guard let target = URL(string: value) else { return nil }
            self = .confirm(target)
        case Self.mentionScheme:
            guard let id = Int(value) else { return nil }
            self = .mention(contactId: id)
        case Self.commandScheme: self = .command(value)
        default: return nil
        }
    }

    static func url(copying text: String) -> URL? { wrap(copyScheme, text) }
    static func url(confirming url: URL) -> URL? { wrap(confirmScheme, url.absoluteString) }
    static func url(mentioning contactId: Int) -> URL? { wrap(mentionScheme, String(contactId)) }
    static func url(command: String) -> URL? { wrap(commandScheme, command) }

    private static func wrap(_ scheme: String, _ value: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.path = "x"
        components.queryItems = [URLQueryItem(name: "v", value: value)]
        return components.url
    }
}

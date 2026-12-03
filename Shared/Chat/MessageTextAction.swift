import Foundation

/// Internal links the history handles itself: copying a code span, asking before a link whose text hides its
/// address, and opening a mentioned contact.
enum MessageTextAction {
    private static let copyScheme = "digues-copy"
    private static let confirmScheme = "digues-confirm"
    private static let mentionScheme = "digues-mention"

    case copy(String)
    case confirm(URL)
    case mention(contactId: Int)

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
        default: return nil
        }
    }

    static func url(copying text: String) -> URL? { wrap(copyScheme, text) }
    static func url(confirming url: URL) -> URL? { wrap(confirmScheme, url.absoluteString) }
    static func url(mentioning contactId: Int) -> URL? { wrap(mentionScheme, String(contactId)) }

    private static func wrap(_ scheme: String, _ value: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.path = "x"
        components.queryItems = [URLQueryItem(name: "v", value: value)]
        return components.url
    }
}

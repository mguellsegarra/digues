import Foundation

/// Internal links the history handles itself: copying a code span, and asking before a link whose text hides its
/// address.
enum MessageTextAction {
    private static let copyScheme = "digues-copy"
    private static let confirmScheme = "digues-confirm"

    case copy(String)
    case confirm(URL)

    init?(_ url: URL) {
        guard let scheme = url.scheme,
            let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        else { return nil }
        switch scheme {
        case Self.copyScheme: self = .copy(value)
        case Self.confirmScheme:
            guard let target = URL(string: value) else { return nil }
            self = .confirm(target)
        default: return nil
        }
    }

    static func url(copying text: String) -> URL? { wrap(copyScheme, text) }
    static func url(confirming url: URL) -> URL? { wrap(confirmScheme, url.absoluteString) }

    private static func wrap(_ scheme: String, _ value: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.path = "x"
        components.queryItems = [URLQueryItem(name: "v", value: value)]
        return components.url
    }
}

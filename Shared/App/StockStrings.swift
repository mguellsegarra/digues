import Chatmail
import Foundation

/// The texts core writes on its own (chat names, system messages, the welcome message). It only knows English and
/// forgets translations when the app quits, so each launch hands it the ones in `StockStrings.xcstrings`.
nonisolated enum StockStrings {
    static let table = "StockStrings"
    private static let keyPrefix = "stock."

    /// The table's texts in one of the bundle's languages, by core's stock string id.
    static func texts(_ localization: String, in bundle: Bundle = .main) -> [Int: String] {
        guard
            let url = bundle.url(forResource: table, withExtension: "strings", subdirectory: nil, localization: localization),
            let entries = NSDictionary(contentsOf: url) as? [String: String]
        else { return [:] }
        return Dictionary(
            uniqueKeysWithValues: entries.compactMap { key, text in
                key.hasPrefix(keyPrefix) ? Int(key.dropFirst(keyPrefix.count)).map { ($0, text) } : nil
            })
    }

    /// Texts Digues writes itself instead of core's English, so they go to core in English too: the welcome message.
    static let rewritten: Set<Int> = [71]

    /// What differs from core's English; missing texts stay as core has them.
    static func translations(_ texts: [Int: String], english: [Int: String]) -> [Int: String] {
        texts.filter { id, text in
            #if os(macOS)
                // shortcut: iPhone-only welcome; the Mac keeps core's English one until it has its own.
                if rewritten.contains(id) { return false }
            #endif
            return !text.isEmpty && (text != english[id] || rewritten.contains(id))
        }
    }

    static func apply(to client: any CoreClient, language: String? = nil) async {
        guard let language = language ?? Bundle.main.preferredLocalizations.first else { return }
        await apply(translations(texts(language), english: texts("en")), to: client)
    }

    static func apply(_ translations: [Int: String], to client: any CoreClient) async {
        guard !translations.isEmpty else { return }
        do {
            // Core's name for setting them all at once; it skips ids it doesn't know.
            _ = try await client.request("set_stock_strings", [translations], as: CoreNull.self)
        } catch {
            // Core keeps its English texts.
        }
    }
}

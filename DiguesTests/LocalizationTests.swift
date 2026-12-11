import Chatmail
import Foundation
import Testing

@testable import Digues

struct LocalizationTests {
    private func placeholders(_ text: String) -> [String] {
        text.matches(of: /%(?:\d+\$)?[sd@]/).map { String($0.output) }.sorted()
    }

    /// Core replaces these tokens itself, so a translation with other ones would show them raw or lose a name.
    @Test(arguments: Bundle.main.localizations.filter { $0 != "Base" })
    func stockTranslationsKeepCorePlaceholders(_ localization: String) throws {
        let english = StockStrings.texts("en")
        try #require(!english.isEmpty)
        let broken = StockStrings.texts(localization).filter { id, text in
            english[id].map { placeholders($0) != placeholders(text) } ?? true
        }
        #expect(broken.isEmpty)
    }

    @Test func coreUsesTheStockTranslationsItIsGiven() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "LocalizationTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = try CoreSession(directory: directory).client
        let account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "self@example.invalid"], as: CoreNull.self)
        let english = StockStrings.texts("en")
        // Every text with a new ending: core refuses a whole batch if it dislikes one placeholder.
        let translated = english.mapValues { $0 + " ✓" }

        await StockStrings.apply(StockStrings.translations(translated, english: english), to: client)

        let chat = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)  // 1 = self
        #expect(try await client.getBasicChatInfo(accountId: account, chatId: chat).name == "Saved messages ✓")
    }

    @Test func untranslatedStockTextsStayWithCore() {
        let english = [1: "No messages.", 2: "Me", 3: "Draft"]
        #expect(StockStrings.translations([1: "Cap missatge.", 2: "Me", 3: ""], english: english) == [1: "Cap missatge."])
    }

    @Test func theWelcomeMessageGoesToCoreInEnglishToo() throws {
        let english = StockStrings.texts("en")
        #expect(StockStrings.translations(english, english: english) == [71: try #require(english[71])])
    }

    @Test func theLanguageOverridePersistsAndSystemRemovesIt() throws {
        let domain = "LocalizationTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // The global domain already lists the device's languages: that is not an override.
        #expect(AppLanguage.selected(in: defaults, domain: domain) == nil)

        AppLanguage.select("zh-Hans", in: defaults)
        #expect(AppLanguage.selected(in: defaults, domain: domain) == "zh-Hans")

        // The system's own Language setting may add a region.
        defaults.set(["pt-BR", "en"], forKey: "AppleLanguages")
        #expect(AppLanguage.selected(in: defaults, domain: domain) == "pt")

        AppLanguage.select(nil, in: defaults)
        #expect(AppLanguage.selected(in: defaults, domain: domain) == nil)
    }
}

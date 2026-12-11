import Testing

@testable import Digues

struct StockStringsTests {
    @Test func theMacKeepsCoresOwnWelcomeMessage() throws {
        let catalan = StockStrings.texts("ca")
        try #require(catalan[71] != nil)
        #expect(StockStrings.translations(catalan, english: StockStrings.texts("en"))[71] == nil)
    }
}

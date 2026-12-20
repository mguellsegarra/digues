import Foundation
import Testing

@testable import Digues

struct AppCatalogueTests {
    @Test func decodesTheExportNewestFirstAndSkipsEntriesItCantRead() throws {
        let json = """
            [
              {"app_id": "old", "name": "Calculator", "category": "tool", "date": "2023-08-26T05:20:39Z",
               "description": "Simple Calculator\\nUse it without\\nextra apps.", "size": 66332,
               "icon_relname": "old-icon.png", "cache_relname": "old-1.0.xdc"},
              {"app_id": "broken", "name": "No file"},
              {"app_id": "new", "name": "Poll", "category": "game", "date": "2026-12-01T00:00:00Z",
               "cache_relname": "new-2.0.xdc", "unknown_field": 1}
            ]
            """
        let apps = try #require(AppCatalogue.decode(Data(json.utf8), base: AppCatalogue.diguesBase))
        #expect(apps.map(\.id) == ["new", "old"])
        #expect(apps[0].isGame)
        #expect(apps[1].summary == "Simple Calculator")
        #expect(apps[1].details == "Use it without extra apps.")
        #expect(apps[1].fileURL?.absoluteString == "https://apps.digues.me/old-1.0.xdc")
        #expect(apps[0].iconURL == nil)
    }

    @Test func resolvesFilesAgainstTheCatalogueTheyCameFrom() throws {
        let json = #"[{"app_id": "a", "name": "A", "icon_relname": "a.png", "cache_relname": "a.xdc"}]"#
        let app = try #require(AppCatalogue.decode(Data(json.utf8), base: AppCatalogue.storeBase)?.first)
        #expect(app.fileURL?.absoluteString == "https://experintellia.github.io/potential-octo-parakeet/a.xdc")
        #expect(app.iconURL?.absoluteString == "https://experintellia.github.io/potential-octo-parakeet/a.png")
    }

    @Test(arguments: ["", "../secret.xdc", "dir/app.xdc"])
    func rejectsNamesOutsideTheCatalogue(_ relname: String) {
        #expect(AppCatalogue.url(for: relname) == nil)
    }

    @Test(arguments: [
        (" https://apps.example.org ", "https://apps.example.org/"),
        ("https://example.org/apps/xdcget-lock.json?v=2#top", "https://example.org/apps/"),
        ("https://example.org/apps/", "https://example.org/apps/"),
    ])
    func readsACatalogueAddress(_ text: String, _ expected: String) {
        #expect(AppCatalogue.address(from: text)?.absoluteString == expected)
    }

    @Test(arguments: ["http://apps.example.org", "apps.example.org", "", "https://"])
    func refusesAnAddressThatIsNotHttps(_ text: String) {
        #expect(AppCatalogue.address(from: text) == nil)
    }
}

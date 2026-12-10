import Foundation
import Testing

@testable import Digues

struct InlineSearchTests {
    @Test(arguments: [
        ("@gif cats", InlineQuery(kind: .gif, query: "cats")),
        ("@gif ", InlineQuery(kind: .gif, query: "")),
        ("@GIF happy dance", InlineQuery(kind: .gif, query: "happy dance")),
        ("@pic  sea", InlineQuery(kind: .pic, query: " sea")),
    ])
    func parsesAQueryAtTheStart(text: String, expected: InlineQuery) {
        #expect(InlineQuery.parse(text) == expected)
    }

    @Test(arguments: ["@gif", "@gifs cats", "hi @gif cats", "@ gif cats", "gif cats", ""])
    func ignoresOtherText(text: String) {
        #expect(InlineQuery.parse(text) == nil)
    }

    @Test(arguments: [
        ("@", [InlineQuery.Kind.gif, .pic]), ("@g", [.gif]), ("@P", [.pic]), ("@gif", [.gif]), ("@gif ", []),
        ("@x", []), ("hi", []),
    ])
    func suggestsTheSearchesStartingWithTheTypedName(text: String, expected: [InlineQuery.Kind]) {
        #expect(InlineQuery.suggestions(for: text) == expected)
    }

    @Test func klipyKeepsGifsAndSkipsAds() throws {
        let json = """
            {"result": true, "data": {"data": [
              {"id": 1, "slug": "cat-1", "type": "gif", "blur_preview": "data:image/jpeg;base64,AAEC", "file": {
                "sm": {"gif": {"url": "https://static.klipy.com/sm.gif", "width": 220, "height": 124}},
                "md": {"gif": {"url": "https://static.klipy.com/md.gif", "width": 498, "height": 280}}}},
              {"type": "ad", "content": "<div></div>"}
            ], "current_page": 1, "per_page": 24, "has_next": true}}
            """
        let page = InlineSearch.parseKlipy(Data(json.utf8), page: 1)
        let result = try #require(page.results.first)
        #expect(page.results.count == 1)
        #expect(result.id == "cat-1")
        #expect(result.preview.absoluteString == "https://static.klipy.com/sm.gif")
        #expect(result.file.absoluteString == "https://static.klipy.com/md.gif")
        #expect(result.size == CGSize(width: 220, height: 124))
        #expect(result.placeholder == Data([0, 1, 2]))
        #expect(page.next == 2)
    }

    @Test func giphyPagesByOffsetUntilTheTotal() {
        let json = """
            {"data": [{"id": "a", "images": {
              "fixed_height": {"url": "https://media.giphy.com/a/200.gif", "width": "356", "height": "200"},
              "downsized_medium": {"url": "https://media.giphy.com/a/giphy.gif", "width": "480", "height": "270"}}}],
             "pagination": {"total_count": 26, "count": 25, "offset": 0}}
            """
        let page = InlineSearch.parseGiphy(Data(json.utf8), offset: 0)
        #expect(page.results.map(\.file.absoluteString) == ["https://media.giphy.com/a/giphy.gif"])
        #expect(page.results.first?.size == CGSize(width: 356, height: 200))
        #expect(page.next == 25)

        let last = InlineSearch.parseGiphy(
            Data(json.replacingOccurrences(of: "\"offset\": 0", with: "\"offset\": 1").utf8), offset: 1)
        #expect(last.next == nil)
    }

    @Test func openverseStopsAtTheLastPage() {
        let json = """
            {"result_count": 2, "page_count": 1, "results": [
              {"id": "x", "url": "https://live.staticflickr.com/x.jpg",
               "thumbnail": "https://api.openverse.org/v1/images/x/thumb/", "width": 1024, "height": 819}]}
            """
        let page = InlineSearch.parseOpenverse(Data(json.utf8), page: 1)
        #expect(page.results.first?.preview.absoluteString == "https://api.openverse.org/v1/images/x/thumb/")
        #expect(page.results.first?.file.absoluteString == "https://api.openverse.org/v1/images/x/thumb/?full_size=true")
        #expect(page.next == nil)
    }
}

struct InlineSearchSafetyTests {
    @Test(arguments: ["a/../../search", "k?x=1#f", "..", "ключ"])
    func klipyKeyStaysOneSegment(_ key: String) {
        let segment = InlineSearch.pathSegment(key)
        #expect(!segment.contains { "/?#.".contains($0) })
        #expect(segment.removingPercentEncoding == key)
    }

    @Test(arguments: ["http://media.example.com/a.gif", "https://192.168.1.10/a.gif", "https://localhost/a.gif"])
    func resultsFromPrivateOrPlainAddressesAreNotFetched(_ link: String) async throws {
        let url = try #require(URL(string: link))
        await #expect(throws: URLError.self) {
            _ = try await InlineSearch.download(InlineResult(id: "x", preview: url, file: url, size: .zero))
        }
    }
}

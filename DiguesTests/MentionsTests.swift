import Foundation
import Testing

@testable import Digues

struct MentionsTests {
    private let roster = MentionRoster(members: [
        .init(id: 1, name: "Marc", address: "me@example.org", color: nil, avatarPath: nil),
        .init(id: 10, name: "Ann", address: "ann@example.org", color: nil, avatarPath: nil),
        .init(id: 11, name: "Ann Marie", address: "am@example.org", color: nil, avatarPath: nil),
        .init(id: 12, name: "", address: "bob@example.org", color: nil, avatarPath: nil),
    ])

    @Test(arguments: [
        ("@", 1, ""),
        ("hi @an", 6, "an"),
        ("@ann@exa", 8, "ann@exa"),
    ])
    func queryAtCaret(text: String, caret: Int, query: String) {
        #expect(MentionRoster.query(in: text, caret: caret)?.text == query)
    }

    @Test(arguments: [("mail@an", 7), ("@ann hi", 7), ("hi", 2)])
    func noQueryAtCaret(text: String, caret: Int) {
        #expect(MentionRoster.query(in: text, caret: caret) == nil)
    }

    @Test func suggestionsSkipYourselfAndMatchAddresses() {
        #expect(roster.suggestions(for: "").map(\.id) == [10, 11, 12])
        #expect(roster.suggestions(for: "mar").map(\.id) == [11])
        #expect(roster.suggestions(for: "bob@").map(\.id) == [12])
    }

    @Test(
        arguments: [
            ("@Ann Marie hi", [0..<10: 11]),
            ("hi @ann.", [3..<7: 10]),
            ("@ann-other", [:]),
            ("x@Ann", [:]),
            ("cc @bob@example.org, @Marc", [3..<19: 12, 21..<26: 1]),
            ("@nobody", [:]),
        ] as [(String, [Range<Int>: Int])])
    func spans(text: String, expected: [Range<Int>: Int]) {
        let found = roster.spans(in: text)
        let byRange = Dictionary(uniqueKeysWithValues: found.map { (Range($0.range)!, $0.contactId) })
        #expect(byRange.count == expected.count)
        for (range, id) in expected { #expect(byRange[range] == id) }
    }

    @Test func mentionLinkRoundTrips() throws {
        let url = try #require(MessageTextAction.url(mentioning: 42))
        guard case .mention(let id) = MessageTextAction(url) else { Issue.record("not a mention"); return }
        #expect(id == 42)
    }
}

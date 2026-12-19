import Chatmail
import Foundation
import Testing
import UIKit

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

    @Test func usageRanksMostFrequentFirstThenMostRecentAndIsolatesProfiles() throws {
        let suite = "MentionsTests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let suggestions: [ComposerSuggestion] = [
            .search(.gif), .search(.pic),
            .member(roster.members[1]), .member(roster.members[2]), .member(roster.members[3]),
        ]
        #expect(MentionUsage.rank(suggestions, accountId: 1, store).map(\.id) == suggestions.map(\.id))

        MentionUsage.noteMentions(in: "@Ann Marie hi", roster: roster, accountId: 1, store)
        MentionUsage.noteMentions(in: "@Ann Marie again and @Ann", roster: roster, accountId: 1, store)
        MentionUsage.noteInline(.pic, accountId: 1, store)
        #expect(
            MentionUsage.rank(suggestions, accountId: 1, store).map(\.id) == [
                "member-11", "search-pic", "member-10", "search-gif", "member-12",
            ])
        // Another profile stays in default order.
        #expect(MentionUsage.rank(suggestions, accountId: 2, store).map(\.id) == suggestions.map(\.id))
    }

    @Test func historyRanksOutgoingMentionsImmediatelyAndCarriesBaseline() throws {
        let suite = "MentionsTests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        func msg(_ id: Int, from: Int, text: String) throws -> ChatMessage {
            let json = """
                {"id":\(id),"chatId":5,"fromId":\(from),"text":"\(text)","state":26,"timestamp":\(id),
                 "sortTimestamp":\(id),"receivedTimestamp":\(id),
                 "sender":{"id":\(from),"displayName":"X","address":"x@example.org","color":"#876492"},
                 "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
        let messages = try [
            msg(1, from: 10, text: "@Ann @Ann @Ann"),  // incoming: ignored
            msg(2, from: 1, text: "@Ann Marie ping"),
            msg(3, from: 1, text: "@Ann Marie ping 2 and @Marc"),  // self mention ignored
            msg(4, from: 1, text: "@Ann hi"),
        ]
        let history = MentionUsage.history(in: messages, roster: roster)
        let suggestions: [ComposerSuggestion] = [
            .search(.gif), .search(.pic),
            .member(roster.members[1]), .member(roster.members[2]), .member(roster.members[3]),
        ]
        #expect(
            MentionUsage.rank(suggestions, accountId: 1, history: history, store).map(\.id) == [
                "member-11", "member-10", "search-gif", "search-pic", "member-12",
            ])

        // Sending one more mention to member 10 carries baseline 1 → 2 and wins the tie by recency.
        MentionUsage.noteMentions(in: "@Ann once more", roster: roster, accountId: 1, baseline: history.counts, store)
        #expect(
            MentionUsage.rank(suggestions, accountId: 1, history: history, store).map(\.id) == [
                "member-10", "member-11", "search-gif", "search-pic", "member-12",
            ])
    }

    @Test @MainActor func plainMentionMeasuresSemiboldWithoutAddingLinkAndPreservesBold() {
        let inline = MessageMarkup.inline("@Ann hi **@Ann Marie**")
        let measured = MessageTextStyle.measure(inline, base: 17, mentions: roster)
        let plainFont = measured.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        let bodyFont = measured.attribute(.font, at: 5, effectiveRange: nil) as? UIFont
        let boldFont = measured.attribute(.font, at: 8, effectiveRange: nil) as? UIFont
        #expect(plainFont == MessageTextStyle.mentionUIFont(base: 17))
        #expect(bodyFont == MessageTextStyle.uiFont([], base: 17))
        #expect(boldFont == MessageTextStyle.uiFont(.bold, base: 17))
        #expect(measured.attribute(.link, at: 0, effectiveRange: nil) == nil)
    }

    @Test @MainActor func activeMentionDropsStaleQueryAfterProgrammaticTextChange() {
        let query = MentionRoster.Query(range: NSRange(location: 0, length: 4), text: "Ann")
        #expect(ComposerBar.activeMention(query, in: "@Ann") == query)
        #expect(ComposerBar.activeMention(query, in: "") == nil)
        #expect(ComposerBar.activeMention(query, in: "hello") == nil)
    }

    @Test @MainActor func mentionLinkOpensProfileNotChat() throws {
        let controller = ChatHistoryViewController()
        var openedProfile: Int?
        var openedContact: Int?
        controller.actions.openSenderProfile = { openedProfile = $0 }
        controller.actions.openContact = { openedContact = $0 }

        let url = try #require(MessageTextAction.url(mentioning: 42))
        controller.open(url)

        #expect(openedProfile == 42)
        #expect(openedContact == nil)
    }
}

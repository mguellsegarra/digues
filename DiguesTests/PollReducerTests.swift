import Foundation
import Testing

@testable import Digues

struct PollReducerTests {
    @Test func draftValidationAndCreateEnvelope() throws {
        let invalid = PollDraft(
            question: "Lunch?", options: ["Pizza", "   "], isAnonymous: true,
            allowsMultipleAnswers: false, isQuiz: false, correctOptionIndex: nil, explanation: "")
        #expect(!invalid.canSend)

        let valid = PollDraft(
            question: "Lunch?", options: ["Pizza", "Ramen", "Tapas"], isAnonymous: false,
            allowsMultipleAnswers: true, isQuiz: false, correctOptionIndex: nil, explanation: "")
        #expect(valid.canSend)

        let (payload, json) = try #require(PollReducer.createEnvelope(from: valid, creatorAddr: "alice@example.org"))
        #expect(json.contains("\"document\":\"Lunch?\""))
        #expect(json.contains("\"summary\":\"0 votes\""))

        let state = try #require(PollReducer.reduce([payload]))
        #expect(state.question == "Lunch?")
        #expect(state.options.count == 3)
        #expect(!state.isAnonymous)
        #expect(state.allowsMultipleAnswers)
        #expect(!state.isQuiz)
    }

    @Test func publicMultipleVoteAndRetract() throws {
        let create = PollUpdatePayload(
            v: 1, t: "create", q: "Days?",
            opts: [PollOption(id: "o1", text: "Fri"), PollOption(id: "o2", text: "Sat")],
            anon: false, multi: true, quiz: false, creator: "alice@example.org")
        let voteAlice = PollUpdatePayload(
            v: 1, t: "vote", voter: "alice@example.org", name: "Alice", ids: ["o1", "o2", "o1", "bogus"])
        let voteBob = PollUpdatePayload(
            v: 1, t: "vote", voter: "bob@example.org", name: "Bob", ids: ["o1"])

        var state = try #require(PollReducer.reduce([create, voteAlice, voteBob]))
        #expect(state.totalVoters == 2)
        #expect(state.voteCount(for: "o1") == 2)
        #expect(state.percentage(for: "o1") == 100)
        #expect(state.voteCount(for: "o2") == 1)
        #expect(state.percentage(for: "o2") == 50)
        #expect(state.voters(for: "o1").map(\.name) == ["Alice", "Bob"])

        let retractBob = PollUpdatePayload(v: 1, t: "retract", voter: "bob@example.org")
        var optState: PollState? = state
        PollReducer.apply(retractBob, to: &optState)
        state = try #require(optState)
        #expect(state.totalVoters == 1)
        #expect(state.voters(for: "o1").map(\.name) == ["Alice"])
    }

    @Test func quizIsIrreversibleAndKeepsExplanation() throws {
        let create = PollUpdatePayload(
            v: 1, t: "create", q: "2+2?",
            opts: [PollOption(id: "o1", text: "3"), PollOption(id: "o2", text: "4")],
            anon: true, multi: true, quiz: true, correct: "o2", exp: "Basic arithmetic.", creator: "alice@example.org")
        let firstAnswer = PollUpdatePayload(v: 1, t: "vote", voter: "a:1", ids: ["o1"])
        let secondAttempt = PollUpdatePayload(v: 1, t: "vote", voter: "a:1", ids: ["o2"])
        let retractAttempt = PollUpdatePayload(v: 1, t: "retract", voter: "a:1")

        let state = try #require(PollReducer.reduce([create, firstAnswer, secondAttempt, retractAttempt]))
        #expect(state.isQuiz)
        #expect(!state.allowsMultipleAnswers)
        #expect(state.mySelection(voterId: "a:1") == ["o1"])
        #expect(state.correctOptionId == "o2")
        #expect(state.explanation == "Basic arithmetic.")
        #expect(!state.canRetract(voterId: "a:1"))
    }

    @Test func onlyCreatorCanCloseAndClosingBlocksFurtherVotes() throws {
        let create = PollUpdatePayload(
            v: 1, t: "create", q: "Coffee?",
            opts: [PollOption(id: "o1", text: "Yes"), PollOption(id: "o2", text: "No")],
            anon: true, multi: false, quiz: false, creator: "alice@example.org")
        let strayClose = PollUpdatePayload(v: 1, t: "close", by: "bob@example.org")
        let creatorClose = PollUpdatePayload(v: 1, t: "close", by: "alice@example.org")
        let lateVote = PollUpdatePayload(v: 1, t: "vote", voter: "a:2", ids: ["o1"])

        let beforeCreatorClose = try #require(PollReducer.reduce([create, strayClose]))
        #expect(!beforeCreatorClose.isClosed)

        let afterCreatorClose = try #require(PollReducer.reduce([create, creatorClose, lateVote]))
        #expect(afterCreatorClose.isClosed)
        #expect(afterCreatorClose.totalVoters == 0)
        #expect(afterCreatorClose.wireSummary == "Final results")
    }

    @Test func decodesWebxdcWireJSON() throws {
        let json = """
            [
              {"serial":1,"max_serial":2,"payload":{"v":1,"t":"create","q":"Tea?","opts":[{"id":"o1","text":"Green"},{"id":"o2","text":"Black"}],"anon":true,"multi":false,"quiz":false}},
              {"serial":2,"max_serial":2,"payload":{"v":1,"t":"vote","voter":"a:xyz","ids":["o2"]}}
            ]
            """
        let updates = PollReducer.decodeUpdates(from: json)
        let state = try #require(PollReducer.reduce(updates))
        #expect(state.totalVoters == 1)
        #expect(state.percentage(for: "o2") == 100)
    }
}

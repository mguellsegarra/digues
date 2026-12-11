import Foundation

/// Wire constants shared between the Digues Poll `.xdc` web app and native poll rendering.
enum PollSchema {
    nonisolated static let appId = "digues-poll"
    nonisolated static let defaultFileName = "digues-poll-1.0.0.xdc"
    nonisolated static let sourceCodeURL = "https://digues.me/apps/poll"
    nonisolated static let version = 1
    nonisolated static let maxOptions = 10

    nonisolated static func isDiguesPoll(_ info: WebxdcInfo?) -> Bool {
        info?.sourceCodeUrl == sourceCodeURL
    }
}

/// Draft produced by the native poll creator before the `.xdc` message is sent.
struct PollDraft: Sendable, Equatable {
    var question: String
    var options: [String]
    var isAnonymous: Bool
    var allowsMultipleAnswers: Bool
    var isQuiz: Bool
    var correctOptionIndex: Int?
    var explanation: String

    nonisolated var trimmedQuestion: String {
        question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated var validOptions: [PollOption] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(PollSchema.maxOptions)
            .enumerated()
            .map { PollOption(id: "o\($0.offset + 1)", text: $0.element) }
    }

    nonisolated var canSend: Bool {
        let valid = validOptions
        guard !trimmedQuestion.isEmpty, valid.count >= 2 else { return false }
        if isQuiz {
            guard let index = correctOptionIndex, index >= 0, index < valid.count else { return false }
        }
        return true
    }
}

struct PollOption: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let text: String
}

struct PollVoter: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
}

/// Reduced state of a Digues Poll webxdc instance, built deterministically from its status updates.
struct PollState: Sendable, Equatable {
    let question: String
    let options: [PollOption]
    let isAnonymous: Bool
    let allowsMultipleAnswers: Bool
    let isQuiz: Bool
    let correctOptionId: String?
    let explanation: String
    let creator: String
    var isClosed: Bool
    /// Voter identifier -> chosen option IDs.
    var votes: [String: [String]]
    /// Voter identifier -> display name (public polls only).
    var voterNames: [String: String]

    nonisolated var totalVoters: Int { votes.count }

    nonisolated func voteCount(for optionId: String) -> Int {
        votes.values.reduce(0) { $0 + ($1.contains(optionId) ? 1 : 0) }
    }

    nonisolated func percentage(for optionId: String) -> Int {
        guard totalVoters > 0 else { return 0 }
        return Int((Double(voteCount(for: optionId)) / Double(totalVoters) * 100.0).rounded())
    }

    nonisolated func voters(for optionId: String) -> [PollVoter] {
        guard !isAnonymous else { return [] }
        return votes.compactMap { voterId, chosen in
            guard chosen.contains(optionId) else { return nil }
            let name = voterNames[voterId].flatMap { $0.isEmpty ? nil : $0 } ?? voterId
            return PollVoter(id: voterId, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    nonisolated var allVoters: [PollVoter] {
        guard !isAnonymous else { return [] }
        return votes.keys.map { voterId in
            let name = voterNames[voterId].flatMap { $0.isEmpty ? nil : $0 } ?? voterId
            return PollVoter(id: voterId, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    nonisolated func mySelection(voterId: String) -> [String]? {
        votes[voterId]
    }

    nonisolated func showsResults(voterId: String) -> Bool {
        isClosed || votes[voterId] != nil
    }

    nonisolated func canClose(selfAddr: String, isAppSender: Bool) -> Bool {
        guard !isClosed else { return false }
        return isAppSender || (!creator.isEmpty && creator == selfAddr)
    }

    nonisolated func canRetract(voterId: String) -> Bool {
        !isClosed && !isQuiz && votes[voterId] != nil
    }

    /// Plain English summary stored in the webxdc status update for other clients and chat previews.
    nonisolated var wireSummary: String {
        let count = totalVoters
        let noun = isQuiz ? (count == 1 ? "answer" : "answers") : (count == 1 ? "vote" : "votes")
        if isClosed {
            return count > 0 ? "Final results · \(count) \(noun)" : "Final results"
        }
        return "\(count) \(noun)"
    }
}

/// Wire payload matching `app-catalogue/apps/digues-poll/index.html`.
struct PollUpdatePayload: Codable, Sendable, Equatable {
    let v: Int
    let t: String
    var q: String?
    var opts: [PollOption]?
    var anon: Bool?
    var multi: Bool?
    var quiz: Bool?
    var correct: String?
    var exp: String?
    var creator: String?
    var voter: String?
    var name: String?
    var ids: [String]?
    var by: String?
}

struct PollStatusUpdateEnvelope: Encodable, Sendable {
    let payload: PollUpdatePayload
    var document: String?
    var summary: String?
}

enum PollReducer {
    private struct WireUpdate: Decodable {
        let payload: PollUpdatePayload?
    }

    nonisolated static func decodeUpdates(from json: String) -> [PollUpdatePayload] {
        guard let data = json.data(using: .utf8),
            let items = try? JSONDecoder().decode([WireUpdate].self, from: data)
        else { return [] }
        return items.compactMap(\.payload)
    }

    nonisolated static func reduce(_ updates: [PollUpdatePayload]) -> PollState? {
        var state: PollState?
        for update in updates {
            apply(update, to: &state)
        }
        return state
    }

    nonisolated static func apply(_ update: PollUpdatePayload, to state: inout PollState?) {
        guard update.v == PollSchema.version else { return }
        switch update.t {
        case "create":
            guard state == nil else { return }
            let question = (update.q ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let options = (update.opts ?? [])
                .map { PollOption(id: $0.id, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.id.isEmpty && !$0.text.isEmpty }
            guard !question.isEmpty, options.count >= 2 else { return }
            let isQuiz = update.quiz ?? false
            state = PollState(
                question: question,
                options: options,
                isAnonymous: update.anon ?? true,
                allowsMultipleAnswers: isQuiz ? false : (update.multi ?? false),
                isQuiz: isQuiz,
                correctOptionId: isQuiz ? update.correct : nil,
                explanation: isQuiz ? (update.exp ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : "",
                creator: update.creator ?? "",
                isClosed: false,
                votes: [:],
                voterNames: [:]
            )
        case "vote":
            guard var current = state, !current.isClosed, let voter = update.voter, !voter.isEmpty else { return }
            if current.isQuiz, current.votes[voter] != nil { return }
            let validIds = Set(current.options.map(\.id))
            var unique: [String] = []
            for id in update.ids ?? [] where validIds.contains(id) && !unique.contains(id) {
                unique.append(id)
            }
            guard !unique.isEmpty else { return }
            current.votes[voter] = current.allowsMultipleAnswers ? unique : [unique[0]]
            if !current.isAnonymous, let name = update.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                current.voterNames[voter] = name
            }
            state = current
        case "retract":
            guard var current = state, !current.isClosed, !current.isQuiz, let voter = update.voter else { return }
            current.votes.removeValue(forKey: voter)
            state = current
        case "close":
            guard var current = state, !current.isClosed else { return }
            if current.creator.isEmpty || update.by == current.creator {
                current.isClosed = true
                state = current
            }
        default:
            break
        }
    }

    nonisolated static func createEnvelope(from draft: PollDraft, creatorAddr: String) -> (PollUpdatePayload, String)? {
        let options = draft.validOptions
        let question = draft.trimmedQuestion
        guard !question.isEmpty, options.count >= 2 else { return nil }
        let isQuiz = draft.isQuiz
        let correctId: String? =
            isQuiz
            ? draft.correctOptionIndex.flatMap { idx in
                idx >= 0 && idx < options.count ? options[idx].id : options.first?.id
            }
            : nil
        let explanation = isQuiz ? draft.explanation.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let payload = PollUpdatePayload(
            v: PollSchema.version,
            t: "create",
            q: question,
            opts: options,
            anon: draft.isAnonymous,
            multi: isQuiz ? false : draft.allowsMultipleAnswers,
            quiz: isQuiz,
            correct: correctId,
            exp: explanation.isEmpty ? nil : explanation,
            creator: creatorAddr
        )
        let summary = isQuiz ? "0 answers" : "0 votes"
        guard let encoded = encode(PollStatusUpdateEnvelope(payload: payload, document: question, summary: summary)) else {
            return nil
        }
        return (payload, encoded)
    }

    nonisolated static func encode(_ envelope: PollStatusUpdateEnvelope) -> String? {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(envelope) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

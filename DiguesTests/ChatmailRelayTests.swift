import Chatmail
import Foundation
import Synchronization
import Testing

@testable import Digues

struct ChatmailRelayTests {
    @Test func defaultRelayIsChatDiguesMe() {
        #expect(ChatmailRelay.all.first?.domain == "chat.digues.me")
        #expect(ChatmailRelay.all.first?.accountQR == "DCACCOUNT:https://chat.digues.me/new")
        #expect(ChatmailRelay.all.contains { $0.domain == "nine.testrun.org" })
    }

    @Test func countsContactsPerRelayDomain() {
        let counts = ChatmailRelay.domainCounts(of: [
            "a@Nine.Testrun.org", "b@nine.testrun.org", "c@chat.example", "broken", "@x", "d@",
        ])
        #expect(counts == ["nine.testrun.org": 2, "chat.example": 1])
    }

    @Test(arguments: [
        ([], ChatmailRelay.PushRelayState.notNeeded),
        (["me@gmail.com"], .notNeeded),
        (["me@custom.example.org"], .notNeeded),
        (["me@chat.digues.me"], .notNeeded),
        (["me@nine.testrun.org", "me@chat.digues.me"], .notNeeded),
        (["me@nine.testrun.org"], .canAdd),
        (["me@nine.testrun.org", "me@mehl.cloud", "me@mailchat.pl", "me@tarpit.fun"], .canAdd),
        (
            ["me@nine.testrun.org", "me@mehl.cloud", "me@mailchat.pl", "me@tarpit.fun", "me@d.gaufr.es"],
            .full
        ),
    ])
    func pushRelayStateTable(addresses: [String], expected: ChatmailRelay.PushRelayState) {
        #expect(ChatmailRelay.pushRelayState(for: addresses) == expected)
    }

    @Test func pushRelayPromptSnoozeAndDismissalLimit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(PushRelayPrompt.shouldPrompt(snoozedUntil: nil, dismissals: 0, now: now))
        #expect(!PushRelayPrompt.shouldPrompt(snoozedUntil: now.timeIntervalSince1970 + 60, dismissals: 1, now: now))
        #expect(PushRelayPrompt.shouldPrompt(snoozedUntil: now.timeIntervalSince1970 - 1, dismissals: 1, now: now))
        #expect(!PushRelayPrompt.shouldPrompt(snoozedUntil: nil, dismissals: 2, now: now))
    }

    @Test func pushRelayPromptFailsClosedWhenPrimaryAddressIsUnknown() {
        let transports = ["main@nine.testrun.org", "alt@mehl.cloud", "third@mailchat.pl"]

        // Unknown, empty, or mismatched primary must expose nothing removable and refuse removal.
        #expect(PushRelayPrompt.removableRelays(from: transports, primaryAddress: nil).isEmpty)
        #expect(PushRelayPrompt.removableRelays(from: transports, primaryAddress: "   ").isEmpty)
        #expect(PushRelayPrompt.removableRelays(from: transports, primaryAddress: "other@example.org").isEmpty)
        #expect(!PushRelayPrompt.canRemove("main@nine.testrun.org", primaryAddress: nil, in: transports))
        #expect(!PushRelayPrompt.canRemove("alt@mehl.cloud", primaryAddress: nil, in: transports))
        #expect(!PushRelayPrompt.canRemove("alt@mehl.cloud", primaryAddress: "", in: transports))

        // Known primary excludes itself (case-insensitively) and allows removing non-primary transports.
        #expect(
            PushRelayPrompt.removableRelays(from: transports, primaryAddress: "MAIN@nine.testrun.org")
                == ["alt@mehl.cloud", "third@mailchat.pl"])
        #expect(!PushRelayPrompt.canRemove("main@nine.testrun.org", primaryAddress: "MAIN@nine.testrun.org", in: transports))
        #expect(PushRelayPrompt.canRemove("alt@mehl.cloud", primaryAddress: "main@nine.testrun.org", in: transports))
        #expect(!PushRelayPrompt.canRemove("missing@mehl.cloud", primaryAddress: "main@nine.testrun.org", in: transports))
        // A primary that isn't listed means the read is stale: remove nothing.
        #expect(!PushRelayPrompt.canRemove("alt@mehl.cloud", primaryAddress: "other@mehl.cloud", in: transports))
    }

    @Test func pushRelayPromptRecordsDismissalOnlyForActiveAutomaticSheet() {
        #expect(
            PushRelayPrompt.shouldRecordDismissal(
                isAutomatic: true, completed: false, alreadyRecorded: false, activeProfileMatches: true))
        // Profile switch teardown must not count as a user dismissal.
        #expect(
            !PushRelayPrompt.shouldRecordDismissal(
                isAutomatic: true, completed: false, alreadyRecorded: false, activeProfileMatches: false))
        #expect(
            !PushRelayPrompt.shouldRecordDismissal(
                isAutomatic: true, completed: true, alreadyRecorded: false, activeProfileMatches: true))
        #expect(
            !PushRelayPrompt.shouldRecordDismissal(
                isAutomatic: true, completed: false, alreadyRecorded: true, activeProfileMatches: true))
        #expect(
            !PushRelayPrompt.shouldRecordDismissal(
                isAutomatic: false, completed: false, alreadyRecorded: false, activeProfileMatches: true))
    }

    @MainActor @Test func removeMarksBusyBeforePreDeleteHook() async {
        let core = ReplaceRelayCore()
        let store = RelaysStore(client: core, accountId: 1)
        var busyDuringHook: String?
        let removed = await store.remove("old@nine.testrun.org") {
            busyDuringHook = store.busyDomain
        }
        #expect(removed)
        #expect(busyDuringHook == "old@nine.testrun.org")
        #expect(store.busyDomain == nil)
    }

    @MainActor @Test func replaceHandlesFailedRemoveAndPartialFailureRetry() async {
        let core = ReplaceRelayCore()
        let store = RelaysStore(client: core, accountId: 1)

        // Failed removal never attempts add_transport_from_qr.
        core.set(failRemove: true, failAdd: false)
        #expect(await store.replace("old@nine.testrun.org", with: ChatmailRelay.pushDomain) == .failed)
        #expect(core.addedQRs.isEmpty)

        // Removal succeeds, add fails -> returns .removedButAddFailed and hasPushRelay is false.
        core.set(failRemove: false, failAdd: true)
        #expect(await store.replace("old@nine.testrun.org", with: ChatmailRelay.pushDomain) == .removedButAddFailed)
        #expect(!store.hasPushRelay)
        #expect(core.removedAddresses == ["old@nine.testrun.org"])

        // Retry only calls add, without removing again.
        core.set(failRemove: false, failAdd: false)
        #expect(await store.add(ChatmailRelay.pushDomain))
        #expect(store.hasPushRelay)
        #expect(core.removedAddresses == ["old@nine.testrun.org"])
    }
}

private final class ReplaceRelayCore: CoreClient {
    private struct State {
        var transports = ["main@custom.example", "old@nine.testrun.org"]
        var failRemove = false
        var failAdd = false
        var removedAddresses: [String] = []
        var addedQRs: [String] = []
    }

    private let state = Mutex(State())

    func set(failRemove: Bool, failAdd: Bool) {
        state.withLock {
            $0.failRemove = failRemove
            $0.failAdd = failAdd
        }
    }

    var removedAddresses: [String] { state.withLock { $0.removedAddresses } }
    var addedQRs: [String] { state.withLock { $0.addedQRs } }

    func request<Result: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as type: Result.Type
    ) async throws -> Result {
        let json: String = try state.withLock { s in
            switch method {
            case "delete_transport":
                if s.failRemove { throw CoreError.rpc(code: -1, message: "remove failed") }
                let addr = params.dropFirst().first as? String ?? ""
                s.removedAddresses.append(addr)
                s.transports.removeAll { $0 == addr }
                return "null"
            case "add_transport_from_qr":
                if s.failAdd { throw CoreError.rpc(code: -1, message: "add failed") }
                let qr = params.dropFirst().first as? String ?? ""
                s.addedQRs.append(qr)
                s.transports.append("new@chat.digues.me")
                return "null"
            case "list_transports":
                let items = s.transports.map { #"{"addr":"\#($0)"}"# }.joined(separator: ",")
                return "[\(items)]"
            case "get_connectivity_html":
                return "\"\""
            default:
                return "null"
            }
        }
        return try JSONDecoder().decode(Result.self, from: Data(json.utf8))
    }
}

import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor @Suite(.timeLimit(.minutes(1)))
struct CallCoordinatorTests {
    private func event(_ kind: String, account: Int, extra: [String: Any] = [:]) throws -> CoreEvent {
        var fields: [String: Any] = ["kind": kind, "chat_id": 10, "msg_id": 42]
        fields.merge(extra) { _, value in value }
        return try JSONDecoder().decode(
            CoreEvent.self,
            from: JSONSerialization.data(withJSONObject: [
                "contextId": account, "event": fields,
            ]))
    }

    private final class Caller: CallCoordinator {
        override func makeOffer(for call: Call) async throws -> String { "offer" }
    }

    @Test(arguments: [true, false]) func hangingUpWhilePlacingAnOutgoingCall(local: Bool) async throws {
        let core = FakeChatCore(singleContactId: 12)
        let calls = Caller()
        calls.attach(core, events: EventDispatcher(client: core))
        let changes = AsyncStream<Void>.makeStream()
        calls.onCallChanged = { changes.continuation.yield() }
        var events = changes.stream.makeAsyncIterator()
        let chat = try await core.getBasicChatInfo(accountId: 1, chatId: 10)
        core.hold("place_outgoing_call#1")
        calls.start(accountId: 1, chat: chat, video: false)
        try #require(await events.next() != nil)
        try await core.waitUntilHeld("place_outgoing_call#1")
        #expect(calls.call?.phase == .connecting)
        if local { calls.end() } else { calls.handle(try event("CallEnded", account: 1)) }
        core.release("place_outgoing_call#1")
        try #require(await events.next() != nil)
        #expect(calls.call == nil)
        await calls.endBeforeQuitting()
        #expect(core.calls("end_call") == (local ? 1 : 0))
    }

    @Test func onlyTheProfileThatRangCanEndAnIncomingCall() async throws {
        let core = FakeChatCore(singleContactId: 12)
        let calls = CallCoordinator()
        calls.attach(core, events: EventDispatcher(client: core))
        let changes = AsyncStream<Void>.makeStream()
        calls.onCallChanged = { changes.continuation.yield() }
        var events = changes.stream.makeAsyncIterator()
        calls.handle(try event("IncomingCall", account: 1, extra: ["has_video": true, "place_call_info": "offer"]))
        try #require(await events.next() != nil)
        let call = try #require(calls.call)
        #expect(call.phase == .ringing && call.direction == .incoming && call.hasVideo)
        calls.handle(try event("IncomingCallAccepted", account: 2, extra: ["from_this_device": false]))
        #expect(calls.call === call)
        calls.accept(call)
        #expect(call.phase == .connecting)
        calls.handle(try event("CallEnded", account: 1))
        #expect(calls.call == nil)
        #expect(core.calls("end_call") == 0)
    }

    /// Incoming calls ring under the same rules as calling out, so a group or a contact request never rings.
    @Test(arguments: [("Single", false, true), ("Group", false, false), ("Single", true, false)])
    func onlyAnAcceptedOneToOneChatCanCall(type: String, request: Bool, expected: Bool) throws {
        let json =
            ##"{"id":10,"name":"C","color":"#876492","chatType":"\##(type)","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":\##(request)}"##
        let chat = try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
        #expect(CallCoordinator.canCall(chat, peer: nil) == expected)
    }
}

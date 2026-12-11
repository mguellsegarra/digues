import CallKit
import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor @Suite(.timeLimit(.minutes(1)))
struct CallManagerTests {
    private final class FakeCallKitBackend: CallKitBackend {
        private var hasDelegate = false
        private(set) var requestedActions: [CXAction] = []
        private(set) var invalidateCount = 0
        private(set) var delegateClearedBeforeInvalidate = false

        var requestError: (any Error)?
        var holdStartRequest = false
        var incomingError: (any Error)?
        var holdIncomingReport = false

        private var pendingStartCompletion: (@Sendable ((any Error)?) -> Void)?
        private var startRequestedWaiter: CheckedContinuation<Void, Never>?
        private var pendingIncomingContinuation: CheckedContinuation<Void, any Error>?
        private var incomingReportedWaiter: CheckedContinuation<Void, Never>?
        private let invalidations = AsyncStream<Void>.makeStream()
        var invalidated: AsyncStream<Void> { invalidations.stream }

        func setDelegate(_ delegate: (any CXProviderDelegate)?) {
            hasDelegate = delegate != nil
        }

        func request(_ action: CXAction, completion: @escaping @Sendable ((any Error)?) -> Void) {
            requestedActions.append(action)
            if holdStartRequest, action is CXStartCallAction {
                pendingStartCompletion = completion
                startRequestedWaiter?.resume()
                startRequestedWaiter = nil
                return
            }
            completion(requestError)
        }

        func waitUntilStartRequested() async {
            if pendingStartCompletion != nil { return }
            await withCheckedContinuation { startRequestedWaiter = $0 }
        }

        func completeStartRequest(with error: (any Error)?) {
            let completion = pendingStartCompletion
            pendingStartCompletion = nil
            completion?(error)
        }

        func reportNewIncomingCall(with uuid: UUID, update: CXCallUpdate) async throws {
            if holdIncomingReport {
                try await withCheckedThrowingContinuation { continuation in
                    pendingIncomingContinuation = continuation
                    incomingReportedWaiter?.resume()
                    incomingReportedWaiter = nil
                }
                return
            }
            if let incomingError { throw incomingError }
        }

        func waitUntilIncomingReported() async {
            if pendingIncomingContinuation != nil { return }
            await withCheckedContinuation { incomingReportedWaiter = $0 }
        }

        func completeIncomingReport(throwing error: (any Error)?) {
            let continuation = pendingIncomingContinuation
            pendingIncomingContinuation = nil
            if let error {
                continuation?.resume(throwing: error)
            } else {
                continuation?.resume()
            }
        }

        func reportOutgoingCall(with uuid: UUID, connectedAt: Date?) {}

        func reportCall(with uuid: UUID, endedAt: Date?, reason: CXCallEndedReason) {}

        func invalidate() {
            invalidateCount += 1
            if !hasDelegate { delegateClearedBeforeInvalidate = true }
            invalidations.continuation.yield()
        }
    }

    private final class TestCallManager: CallManager {
        override func makeOffer(for call: Call) async throws -> String { "offer" }
        @discardableResult override func showWindow() -> Bool { true }
        override func hideWindow() {}
    }

    private func event(_ kind: String, account: Int, extra: [String: Any] = [:]) throws -> CoreEvent {
        var fields: [String: Any] = ["kind": kind, "chat_id": 10, "msg_id": 42]
        fields.merge(extra) { _, value in value }
        return try JSONDecoder().decode(
            CoreEvent.self,
            from: JSONSerialization.data(withJSONObject: [
                "contextId": account, "event": fields,
            ]))
    }

    @Test(arguments: [
        (CXErrorDomainRequestTransaction, CXErrorCodeRequestTransactionError.unentitled.rawValue, true),
        (CXErrorDomainIncomingCall, CXErrorCodeIncomingCallError.unentitled.rawValue, true),
        (CXErrorDomain, CXError.unentitled.rawValue, true),
        (CXErrorDomain, CXError.missingVoIPBackgroundMode.rawValue, true),
        (CXErrorDomainRequestTransaction, CXErrorCodeRequestTransactionError.maximumCallGroupsReached.rawValue, false),
        (CXErrorDomainRequestTransaction, CXErrorCodeRequestTransactionError.callIsProtected.rawValue, false),
        (CXErrorDomainIncomingCall, CXErrorCodeIncomingCallError.filteredByDoNotDisturb.rawValue, false),
        (CXErrorDomainIncomingCall, CXErrorCodeIncomingCallError.filteredByBlockList.rawValue, false),
        (CXErrorDomainIncomingCall, CXErrorCodeIncomingCallError.filteredDuringRestrictedSharingMode.rawValue, false),
        (CXErrorDomainIncomingCall, CXErrorCodeIncomingCallError.callIsProtected.rawValue, false),
    ])
    func unentitledClassifier(domain: String, code: Int, expected: Bool) {
        let error = NSError(domain: domain, code: code)
        #expect(CallManager.isCallKitUnentitled(error) == expected)
    }

    @Test func outgoingCallFallsBackWithoutCallKitOnUnentitled() async throws {
        let core = FakeChatCore(singleContactId: 12)
        let backend = FakeCallKitBackend()
        backend.requestError = NSError(
            domain: CXErrorDomainRequestTransaction,
            code: CXErrorCodeRequestTransactionError.unentitled.rawValue)
        let manager = TestCallManager(callKit: backend)
        manager.attach(core, events: EventDispatcher(client: core))
        var invalidations = backend.invalidated.makeAsyncIterator()
        let chat = try await core.getBasicChatInfo(accountId: 1, chatId: 10)
        core.hold("place_outgoing_call#1")

        manager.start(accountId: 1, chat: chat, video: false)
        try #require(await invalidations.next() != nil)
        try await core.waitUntilHeld("place_outgoing_call#1")

        #expect(manager.failure == nil)
        #expect(manager.call != nil)
        #expect(backend.invalidateCount == 1)
        #expect(backend.delegateClearedBeforeInvalidate)
        #expect(manager.manualAudioActive)

        let requestsBeforeEnd = backend.requestedActions.count
        manager.end()
        core.release("place_outgoing_call#1")
        await manager.endBeforeQuitting()

        #expect(backend.requestedActions.count == requestsBeforeEnd)
        #expect(manager.call == nil)
        #expect(!manager.manualAudioActive)
    }

    @Test(arguments: [
        CXErrorCodeRequestTransactionError.maximumCallGroupsReached.rawValue,
        CXErrorCodeRequestTransactionError.callIsProtected.rawValue,
    ])
    func outgoingCallStillFailsOnGenuineCallKitError(code: Int) async throws {
        let core = FakeChatCore(singleContactId: 12)
        let backend = FakeCallKitBackend()
        backend.requestError = NSError(domain: CXErrorDomainRequestTransaction, code: code)
        let manager = TestCallManager(callKit: backend)
        manager.attach(core, events: EventDispatcher(client: core))
        let changes = AsyncStream<Void>.makeStream()
        manager.onCallChanged = { changes.continuation.yield() }
        var events = changes.stream.makeAsyncIterator()
        let chat = try await core.getBasicChatInfo(accountId: 1, chatId: 10)

        manager.start(accountId: 1, chat: chat, video: false)
        try #require(await events.next() != nil)
        try #require(await events.next() != nil)
        await manager.endBeforeQuitting()

        #expect(manager.failure != nil)
        #expect(manager.call == nil)
        #expect(backend.invalidateCount == 0)
        #expect(!manager.manualAudioActive)
    }

    @Test func outgoingEndBeforeUnentitledCompletionDoesNotActivateAudio() async throws {
        let core = FakeChatCore(singleContactId: 12)
        let backend = FakeCallKitBackend()
        backend.holdStartRequest = true
        backend.requestError = NSError(
            domain: CXErrorDomainRequestTransaction,
            code: CXErrorCodeRequestTransactionError.unknownCallUUID.rawValue)
        let manager = TestCallManager(callKit: backend)
        manager.attach(core, events: EventDispatcher(client: core))
        let changes = AsyncStream<Void>.makeStream()
        manager.onCallChanged = { changes.continuation.yield() }
        var events = changes.stream.makeAsyncIterator()
        var invalidations = backend.invalidated.makeAsyncIterator()
        let chat = try await core.getBasicChatInfo(accountId: 1, chatId: 10)
        core.hold("place_outgoing_call#1")

        manager.start(accountId: 1, chat: chat, video: false)
        try #require(await events.next() != nil)
        await backend.waitUntilStartRequested()

        manager.end()
        try #require(await events.next() != nil)
        #expect(manager.call == nil)
        #expect(!manager.manualAudioActive)

        backend.completeStartRequest(
            with: NSError(
                domain: CXErrorDomainRequestTransaction,
                code: CXErrorCodeRequestTransactionError.unentitled.rawValue))
        try #require(await invalidations.next() != nil)

        core.release("place_outgoing_call#1")
        await manager.endBeforeQuitting()

        #expect(backend.invalidateCount == 1)
        #expect(manager.call == nil)
        #expect(!manager.manualAudioActive)
        #expect(manager.failure == nil)
    }

    @Test func incomingCallFallsBackWithoutCallKitOnUnentitled() async throws {
        let core = FakeChatCore(singleContactId: 12)
        let backend = FakeCallKitBackend()
        backend.incomingError = NSError(
            domain: CXErrorDomainIncomingCall,
            code: CXErrorCodeIncomingCallError.unentitled.rawValue)
        let manager = TestCallManager(callKit: backend)
        manager.attach(core, events: EventDispatcher(client: core))
        var invalidations = backend.invalidated.makeAsyncIterator()

        manager.handle(try event("IncomingCall", account: 1, extra: ["has_video": false, "place_call_info": "offer"]))
        try #require(await invalidations.next() != nil)

        let call = try #require(manager.call)
        #expect(call.phase == .ringing)
        #expect(backend.invalidateCount == 1)
        #expect(backend.delegateClearedBeforeInvalidate)

        manager.answer()
        #expect(call.phase == .connecting)
        #expect(manager.manualAudioActive)
        #expect(backend.requestedActions.isEmpty)

        manager.end()
        await manager.endBeforeQuitting()

        #expect(manager.call == nil)
        #expect(!manager.manualAudioActive)
    }

    @Test(arguments: [
        CXErrorCodeIncomingCallError.filteredByDoNotDisturb.rawValue,
        CXErrorCodeIncomingCallError.filteredByBlockList.rawValue,
        CXErrorCodeIncomingCallError.filteredDuringRestrictedSharingMode.rawValue,
        CXErrorCodeIncomingCallError.callIsProtected.rawValue,
    ])
    func incomingCallStaysSuppressedOnNonEntitlementErrors(code: Int) async throws {
        let core = FakeChatCore(singleContactId: 12)
        let backend = FakeCallKitBackend()
        backend.incomingError = NSError(domain: CXErrorDomainIncomingCall, code: code)
        let manager = TestCallManager(callKit: backend)
        manager.attach(core, events: EventDispatcher(client: core))
        let changes = AsyncStream<Void>.makeStream()
        manager.onCallChanged = { changes.continuation.yield() }
        var events = changes.stream.makeAsyncIterator()

        manager.handle(try event("IncomingCall", account: 1, extra: ["has_video": false, "place_call_info": "offer"]))
        try #require(await events.next() != nil)
        try #require(await events.next() != nil)
        await manager.endBeforeQuitting()

        #expect(manager.call == nil)
        #expect(backend.invalidateCount == 0)
        #expect(!manager.manualAudioActive)
    }

    @Test func incomingCallEndedBeforeUnentitledErrorDoesNotReviveCall() async throws {
        let core = FakeChatCore(singleContactId: 12)
        let backend = FakeCallKitBackend()
        backend.holdIncomingReport = true
        let manager = TestCallManager(callKit: backend)
        manager.attach(core, events: EventDispatcher(client: core))
        var invalidations = backend.invalidated.makeAsyncIterator()

        manager.handle(try event("IncomingCall", account: 1, extra: ["has_video": false, "place_call_info": "offer"]))
        await backend.waitUntilIncomingReported()

        manager.handle(try event("CallEnded", account: 1))
        #expect(manager.call == nil)

        backend.completeIncomingReport(
            throwing: NSError(
                domain: CXErrorDomainIncomingCall,
                code: CXErrorCodeIncomingCallError.unentitled.rawValue))
        try #require(await invalidations.next() != nil)
        await manager.endBeforeQuitting()

        #expect(backend.invalidateCount == 1)
        #expect(manager.call == nil)
        #expect(!manager.manualAudioActive)
    }

    @Test func incomingAnswerFallsBackWithoutCallKitOnUnentitled() async throws {
        let core = FakeChatCore(singleContactId: 12)
        let backend = FakeCallKitBackend()
        let manager = TestCallManager(callKit: backend)
        manager.attach(core, events: EventDispatcher(client: core))
        let changes = AsyncStream<Void>.makeStream()
        manager.onCallChanged = { changes.continuation.yield() }
        var events = changes.stream.makeAsyncIterator()
        var invalidations = backend.invalidated.makeAsyncIterator()

        manager.handle(try event("IncomingCall", account: 1, extra: ["has_video": false, "place_call_info": "offer"]))
        try #require(await events.next() != nil)
        let call = try #require(manager.call)
        #expect(call.phase == .ringing)

        backend.requestError = NSError(
            domain: CXErrorDomainRequestTransaction,
            code: CXErrorCodeRequestTransactionError.unentitled.rawValue)
        manager.answer()
        try #require(await invalidations.next() != nil)

        #expect(call.phase == .connecting)
        #expect(manager.manualAudioActive)
        #expect(backend.invalidateCount == 1)

        let requestsBeforeEnd = backend.requestedActions.count
        manager.end()
        await manager.endBeforeQuitting()

        #expect(backend.requestedActions.count == requestsBeforeEnd)
        #expect(manager.call == nil)
        #expect(!manager.manualAudioActive)
    }
}

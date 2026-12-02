import Chatmail
import Foundation
import Synchronization
import Testing

@testable import Digues

@MainActor struct ProfileStoreTests {
    @Test func listsConfiguredProfilesInCoreOrderWithTheirUnreadCounts() async {
        let core = ProfilesCore()
        core.set(4, name: "Anna", address: "anna@example.invalid", fresh: 0)
        core.set(8, name: nil, address: nil, fresh: 0, configured: false)
        core.set(2, name: "", address: "work@example.invalid", fresh: 3)
        let store = ProfileStore()
        store.attach(core)

        await store.reload().value

        #expect(store.profiles.map(\.id) == [4, 2])
        #expect(store.profiles.map(\.name) == ["Anna", "work@example.invalid"])  // no name: the address stands in
        #expect(store.profiles.map(\.secondaryAddress) == ["anna@example.invalid", nil])
        #expect(store.profiles.map(\.unread) == [0, 3])
        #expect(store.unread(outside: 4) == 3)
        #expect(store.unread(outside: 2) == 0)
        #expect(store.name(of: 4) == "Anna")
    }

    @Test func aFailedReadKeepsWhatWasShown() async {
        let core = ProfilesCore()
        core.set(4, name: "Anna", address: "anna@example.invalid", fresh: 2)
        core.set(2, name: "Work", address: "work@example.invalid", fresh: 3)
        let store = ProfileStore()
        store.attach(core)
        await store.reload().value
        let shown = store.profiles

        core.fail(["get_account_info:2", "get_fresh_msgs:4"])
        await store.reload().value
        #expect(store.profiles == shown)

        core.fail(["get_all_account_ids"])
        await store.reload().value
        #expect(store.profiles == shown)
    }

    @Test func aRemovedProfileLeavesAndCountsFollowTheirEvents() async throws {
        let core = ProfilesCore()
        core.set(4, name: "Anna", address: "anna@example.invalid", fresh: 0)
        core.set(2, name: "Work", address: "work@example.invalid", fresh: 0)
        let store = ProfileStore()
        store.attach(core)
        await store.reload().value

        core.set(2, name: "Work", address: "work@example.invalid", fresh: 5)
        store.handle(try event(#"{"contextId":2,"event":{"kind":"IncomingMsg","chatId":10,"msgId":20}}"#))
        await store.reload().value
        #expect(store.unread(outside: 4) == 5)

        core.remove(2)
        store.handle(try event(#"{"contextId":0,"event":{"kind":"AccountsChanged"}}"#))
        await store.reload().value
        #expect(store.profiles.map(\.id) == [4])
    }

    private func event(_ json: String) throws -> CoreEvent {
        try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8))
    }
}

private final class ProfilesCore: CoreClient {
    private struct Account {
        var name: String?
        var address: String?
        var fresh: Int
        var configured: Bool
    }
    private struct State {
        var order: [Int] = []
        var accounts: [Int: Account] = [:]
        var failing: Set<String> = []
    }
    private struct Unreadable: Error {}
    private let state = Mutex(State())

    func set(_ id: Int, name: String?, address: String?, fresh: Int, configured: Bool = true) {
        state.withLock {
            if !$0.order.contains(id) { $0.order.append(id) }
            $0.accounts[id] = Account(name: name, address: address, fresh: fresh, configured: configured)
        }
    }

    func remove(_ id: Int) {
        state.withLock {
            $0.order.removeAll { $0 == id }
            $0.accounts[id] = nil
        }
    }

    func fail(_ calls: Set<String>) { state.withLock { $0.failing = calls } }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable],
        as: R.Type
    ) async throws -> R {
        let id = params.first as? Int
        let data: Data = try state.withLock { state in
            if state.failing.contains(method) || state.failing.contains("\(method):\(id ?? 0)") { throw Unreadable() }
            let account = id.flatMap { state.accounts[$0] }
            switch method {
            case "get_all_account_ids":
                return try JSONEncoder().encode(state.order)
            case "get_account_info":
                guard let id, let account else { throw Unreadable() }
                let fields: [String: String?] =
                    account.configured
                    ? ["kind": "Configured", "displayName": account.name, "color": "#3085be"] : ["kind": "Unconfigured"]
                var object = fields.compactMapValues { $0 } as [String: Any]
                object["id"] = id
                return try JSONSerialization.data(withJSONObject: object)
            case "get_contact":
                guard let address = account?.address else { throw Unreadable() }
                let contact = ["id": 1, "displayName": "Me", "address": address, "color": "#3085be"] as [String: Any]
                return try JSONSerialization.data(withJSONObject: contact)
            case "get_fresh_msgs":
                return try JSONEncoder().encode(Array(0..<(account?.fresh ?? 0)))
            default:
                throw Unreadable()
            }
        }
        return try JSONDecoder().decode(R.self, from: data)
    }
}

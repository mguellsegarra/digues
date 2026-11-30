import Chatmail
import Foundation
import Testing
@testable import Digues

struct AccountSelectionTests {
    @Test func keepsTheConfiguredSelectionWithoutWritingIt() async throws {
        let core = Accounts(ids: [4, 8, 2], selected: 2, configured: [8: true, 2: true])
        #expect(try await AccountSelection.restore(in: core) == 2)
        #expect(await core.selections.isEmpty)
    }

    @Test(arguments: [nil, 99, 7] as [Int?])
    func recoversTheFirstConfiguredProfileInCoreOrder(selected: Int?) async throws {
        let core = Accounts(ids: [4, 8, 2, 7], selected: selected, configured: [4: false, 8: true, 2: true, 7: false])
        #expect(try await AccountSelection.restore(in: core) == 8)
        #expect(await core.selections == [8])
    }

    @Test(arguments: [nil, 99, 2] as [Int?])
    func keepsUnfinishedSetupForOnboarding(selected: Int?) async throws {
        let core = Accounts(ids: [8, 2], selected: selected, configured: [8: false, 2: false])
        #expect(try await AccountSelection.restore(in: core) == nil)
        #expect(try await AccountSelection.forSetup(in: core) == (selected == 2 ? 2 : 8))
        #expect(await core.selections.isEmpty)
    }

    @Test func aFreshInstallCreatesAnAccountOnlyWhenStartingSetup() async throws {
        let core = Accounts(ids: [], selected: nil, configured: [:])
        #expect(try await AccountSelection.restore(in: core) == nil)
        #expect(await core.ids.isEmpty)
        let first = try await AccountSelection.forSetup(in: core)
        #expect(try await AccountSelection.forSetup(in: core) == first)
        #expect(await core.ids == [first])
    }

    @Test func backupSetupNeverTargetsAConfiguredProfile() async throws {
        let mixed = Accounts(ids: [8, 2], selected: 8, configured: [8: true, 2: false])
        #expect(try await AccountSelection.forSetup(in: mixed) == 2)
        #expect(await mixed.selections.isEmpty)

        let configured = Accounts(ids: [8], selected: 8, configured: [8: true])
        let fresh = try await AccountSelection.forSetup(in: configured)
        #expect(fresh != 8)
        #expect(await configured.ids == [8, fresh])
    }

    @Test(arguments: [nil, 4] as [Int?])
    func anUnreadableStoredProfileFailsStartup(selected: Int?) async {
        let core = Accounts(ids: [4, 2], selected: selected, configured: [2: true])
        await #expect(throws: Accounts.Failure.unreadable) {
            try await AccountSelection.restore(in: core)
        }
        #expect(await core.selections.isEmpty)
    }
}

private actor Accounts: CoreClient {
    enum Failure: Error { case unreadable, unexpectedRequest }

    private(set) var ids: [Int]
    private var selected: Int?
    private var configured: [Int: Bool]
    private(set) var selections: [Int] = []

    init(ids: [Int], selected: Int?, configured: [Int: Bool]) {
        self.ids = ids
        self.selected = selected
        self.configured = configured
    }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable],
                                          as: R.Type) async throws -> R {
        let data: Data
        switch method {
        case "get_all_account_ids":
            data = try JSONEncoder().encode(ids)
        case "get_selected_account_id":
            data = try JSONEncoder().encode(selected)
        case "is_configured":
            let id = try #require(params.first as? Int)
            guard let value = configured[id] else { throw Failure.unreadable }
            data = try JSONEncoder().encode(value)
        case "select_account":
            let id = try #require(params.first as? Int)
            selections.append(id)
            selected = id
            data = Data("null".utf8)
        case "add_account":
            let id = (ids.max() ?? 0) + 1
            ids.append(id)
            configured[id] = false
            selected = id
            data = try JSONEncoder().encode(id)
        default:
            throw Failure.unexpectedRequest
        }
        return try JSONDecoder().decode(R.self, from: data)
    }
}

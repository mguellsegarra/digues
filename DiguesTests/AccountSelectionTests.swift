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

    @MainActor @Test(arguments: [true, false], [true, false])
    func failedSetupRestoresThePreviouslyActiveProfile(linkDevice: Bool, hasWorkspace: Bool) async throws {
        let core = Accounts(ids: [4, 8], selected: 8, configured: [4: true, 8: true])
        let model = AppModel(client: core)
        if hasWorkspace { try await model.switchAccount(to: 8) }
        await #expect(throws: Accounts.Failure.unexpectedRequest) {
            if linkDevice {
                try await model.addSecondDeviceProfile(qr: "test")
            } else {
                try await model.createAdditionalProfile(name: "Test", relay: .init(domain: "example.invalid", location: ""))
            }
        }
        #expect(await core.ids == [4, 8])
        #expect(model.phase == (hasWorkspace ? .ready(accountId: 8) : .starting))
        #expect(try await AccountSelection.restore(in: core) == 8)
    }

    @MainActor @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func deletingTheActiveProfileRetiresItsWorkspaceBeforeCoreRemoval(canReadNext: Bool) async throws {
        let configured = canReadNext ? [4: true, 8: true] : [8: true]
        let core = Accounts(ids: [4, 8], selected: 8, configured: configured)
        let gate = FakeChatCore()
        gate.hold("remove_account#1")
        let model = AppModel(client: core) { _, remove in
            await gate.checkpoint("remove_account")
            try await remove()
        }
        try await model.switchAccount(to: 8)
        let deletion = Task { try await model.deleteAccount(8) }
        try await gate.waitUntilHeld("remove_account#1")
        #expect(model.phase == .starting)
        gate.release("remove_account#1")
        if canReadNext {
            try await deletion.value
            #expect(model.phase == .ready(accountId: 4))
        } else {
            await #expect(throws: Accounts.Failure.unreadable) { try await deletion.value }
            #expect(model.phase == .onboarding)
        }
        #expect(await core.ids == [4])
    }

    @MainActor @Test(.timeLimit(.minutes(1))) func eachReturnToTheForegroundAnnouncesTheNetworkStart() async throws {
        let model = AppModel(client: Accounts(ids: [8], selected: 8, configured: [8: true]))
        model.showsWelcome = true  // no permission prompt
        try await model.switchAccount(to: 8)
        // No session here, so the notification carries no dispatcher.
        let (starts, continuation) = AsyncStream.makeStream(of: Void.self)
        let token = NotificationCenter.default.addObserver(forName: AppModel.networkStarted, object: nil, queue: nil) {
            if $0.object == nil { continuation.yield() }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        var next = starts.makeAsyncIterator()

        model.scenePhaseChanged(.active)
        await next.next()
        model.scenePhaseChanged(.background)
        for await running in Observations({ model.isIORunning }) where !running { break }
        model.scenePhaseChanged(.active)
        await next.next()
        #expect(model.isIORunning)
    }

    @Test(arguments: [nil, 4] as [Int?])
    func anUnreadableStoredProfileFailsStartup(selected: Int?) async {
        let core = Accounts(ids: [4, 2], selected: selected, configured: [2: true])
        await #expect(throws: Accounts.Failure.unreadable) {
            try await AccountSelection.restore(in: core)
        }
        #expect(await core.selections.isEmpty)
    }

    @MainActor @Test func disabledLocationSharingStopsAndClearsSavedSessions() async throws {
        guard !LocationSharing.isEnabled else { return }
        let suiteName = "digues.tests.locationDisabled.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let saved =
            [
                [
                    "key": ["accountId": 4, "chatId": 99],
                    "until": Date.now.addingTimeInterval(3600).timeIntervalSinceReferenceDate,
                ]
            ] as [[String: Any]]
        defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: "liveLocationSessions")

        let sharing = LocationSharing(defaults: defaults, followsGPS: false)
        #expect(sharing.until(accountId: 4, chatId: 99) == nil)
        #expect(!sharing.sessions.isEmpty)

        let core = Accounts(ids: [4], selected: 4, configured: [4: true])
        await sharing.attach(core)

        #expect(sharing.sessions.isEmpty)
        #expect(await core.stoppedLocationChats == [[4, 99, 0]])
    }
}

private actor Accounts: CoreClient {
    enum Failure: Error { case unreadable, unexpectedRequest }

    private(set) var ids: [Int]
    private var selected: Int?
    private var configured: [Int: Bool]
    private(set) var selections: [Int] = []
    private(set) var stoppedLocationChats: [[Int]] = []

    init(ids: [Int], selected: Int?, configured: [Int: Bool]) {
        self.ids = ids
        self.selected = selected
        self.configured = configured
    }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable],
        as: R.Type
    ) async throws -> R {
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
        case "remove_account":
            let id = try #require(params.first as? Int)
            ids.removeAll { $0 == id }
            if selected == id { selected = ids.first }
            data = Data("null".utf8)
        case "send_locations_to_chat":
            let args = params.compactMap { $0 as? Int }
            stoppedLocationChats.append(args)
            data = Data("null".utf8)
        default:
            throw Failure.unexpectedRequest
        }
        return try JSONDecoder().decode(R.self, from: data)
    }
}

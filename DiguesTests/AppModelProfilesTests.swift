import Chatmail
import Foundation
import Testing

@testable import Digues

/// Switching, adding and removing profiles against a real core in a temporary accounts directory.
/// A class for `deinit`: each test gets its own instance and removes what it made.
@MainActor final class AppModelProfilesTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "AppModelProfilesTests-\(UUID().uuidString)")
    private let suite = "AppModelProfilesTests-\(UUID().uuidString)"

    deinit {
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// A model showing the first of the offline profiles named `names`.
    private func makeModel(_ names: [String]) async throws -> (model: AppModel, ids: [Int], defaults: UserDefaults) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = try CoreSession(directory: root.appending(path: "accounts")).client
        var ids: [Int] = []
        for name in names {
            let id = try await client.addAccount()
            _ = try await client.request("add_pseudo_transport", [id, "\(name)@example.invalid"], as: CoreNull.self)
            try await client.setConfig(accountId: id, key: "displayname", value: name)
            ids.append(id)
        }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = AppModel(client: client, defaults: defaults)
        await model.profiles.reload().value
        #expect(model.profiles.profiles.map(\.name) == names)
        try await model.switchAccount(to: try #require(ids.first))
        return (model, ids, defaults)
    }

    private func shown(_ model: AppModel) -> Int? {
        if case .ready(let accountId) = model.phase { accountId } else { nil }
    }

    @Test func aSwitchBringsTheDestinationLoadedAndSelectsItInCore() async throws {
        let (model, ids, _) = try await makeModel(["anna", "work"])
        #expect(shown(model) == ids[0])
        model.chatToOpen = PendingChat(accountId: ids[0], chatId: 12)

        try await model.switchAccount(to: ids[1])

        #expect(shown(model) == ids[1])
        let prepared = try #require(model.screens.prepared)
        #expect(prepared.accountId == ids[1])
        #expect(prepared.chats.isLoaded && prepared.contacts.isLoaded)
        #expect(prepared.profile.name == "work")
        #expect(try await model.client?.getSelectedAccountId() == ids[1])
        #expect(model.chatToOpen == nil)  // a route into the profile that left
    }

    @Test func deviceLinkingDeclaresLocalNetworkAccess() throws {
        let purpose = try #require(Bundle.main.infoDictionary?["NSLocalNetworkUsageDescription"] as? String)
        #expect(!purpose.isEmpty)
    }

    @Test func aFailedAddLeavesNoUnfinishedAccountAndKeepsTheProfileOnScreen() async throws {
        let (model, ids, _) = try await makeModel(["anna", "work"])
        model.addProfile = AddProfileRequest()

        await #expect(throws: OnboardingError.self) { try await model.addSecondDeviceProfile(qr: "not a code for linking") }

        #expect(shown(model) == ids[0])
        #expect(try await model.client?.getAllAccountIds() == ids)
        #expect(try await model.client?.getSelectedAccountId() == ids[0])
        #expect(!model.isSettingUp)
        #expect(model.addProfile != nil)  // the sheet stays open with the error
    }

    @Test func removingAProfileKeepsTheOthersHandsOverFromTheShownOneAndEndsInOnboarding() async throws {
        let (model, ids, defaults) = try await makeModel(["anna", "work", "club"])
        let appearance = AppearanceStore(defaults: defaults, photoDirectory: root.appending(path: "Wallpapers"))
        model.screens.appearance = appearance
        // The flag lives in the app's own defaults; the hosting app gets its value back.
        let flag = "DiguesHasConfiguredProfile"
        let hostFlag = UserDefaults.standard.object(forKey: flag)
        defer { UserDefaults.standard.set(hostFlag, forKey: flag) }
        UserDefaults.standard.set(true, forKey: flag)
        for id in ids {
            defaults.set(true, forKey: ChatListStore.archiveHiddenKey(id))
            appearance.settings.setChatAccent("blue", chat: AppearanceSettings.chatKey(accountId: id, chatId: 10))
        }

        // Another profile: the one on screen stays.
        try await model.deleteAccount(ids[2])
        #expect(shown(model) == ids[0])
        #expect(model.profiles.profiles.map(\.id) == [ids[0], ids[1]])
        #expect(defaults.object(forKey: ChatListStore.archiveHiddenKey(ids[2])) == nil)
        #expect(defaults.bool(forKey: ChatListStore.archiveHiddenKey(ids[1])))
        #expect(appearance.settings.chats.keys.sorted() == ["\(ids[0]):10", "\(ids[1]):10"])

        // The one on screen: the first one left takes over, loaded.
        try await model.deleteAccount(ids[0])
        #expect(shown(model) == ids[1])
        #expect(model.screens.prepared?.chats.isLoaded == true)
        #expect(try await model.client?.getSelectedAccountId() == ids[1])
        #expect(UserDefaults.standard.bool(forKey: flag))

        // The last one: a fresh installation again.
        try await model.deleteAccount(ids[1])
        #expect(shown(model) == nil)
        guard case .onboarding = model.phase else {
            Issue.record("expected onboarding after the last profile is removed")
            return
        }
        #expect(try await model.client?.getAllAccountIds().isEmpty == true)
        #expect(model.profiles.profiles.isEmpty)
        #expect(!UserDefaults.standard.bool(forKey: flag))
        #expect(appearance.settings.chats.isEmpty)
    }
}

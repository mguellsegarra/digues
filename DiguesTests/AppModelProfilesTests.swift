import Chatmail
import Foundation
import Testing
import UIKit

@testable import Digues

/// Switching, adding and removing profiles against a real core in a temporary accounts directory.
/// A class for `deinit`: each test gets its own instance and removes what it made.
/// Serialized: removing the last profile and adding one again flip the app's shared "configured" flag.
@Suite(.serialized) @MainActor final class AppModelProfilesTests {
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

    @Test(arguments: [false, true])
    func tappingANotificationOpensTheOtherProfileWithoutAsking(queued: Bool) async throws {
        let (model, ids, _) = try await makeModel(["anna", "work"])
        let client = try #require(model.client)
        let chat = try await client.request("create_chat_by_contact_id", [ids[1], 1], as: Int.self)
        let webxdc = queued ? PendingWebxdc(messageId: 42, href: "#item") : nil
        if queued {
            let starting = AppModel()
            starting.handleNotificationTap(accountId: ids[1], chatId: chat, webxdc: webxdc)
            model.queuedLink = starting.queuedLink
            model.handleQueuedLink()
        } else {
            model.handleNotificationTap(accountId: ids[1], chatId: chat)
        }
        await model.linkTask?.value

        #expect(shown(model) == ids[1])
        #expect(model.linkPrompt == nil)
        #expect(model.chatToOpen == PendingChat(accountId: ids[1], chatId: chat, webxdc: webxdc))
    }

    @Test func aCancelledSwitchKeepsTheSelectedProfile() async throws {
        let (model, ids, _) = try await makeModel(["anna", "work"])
        let task = Task { try await model.switchAccount(to: ids[1]) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(shown(model) == ids[0])
        #expect(try await model.client?.getSelectedAccountId() == ids[0])
        #expect(!model.isSettingUp)
    }

    @Test func anExternalChatLinkStillAsksBeforeSwitchingProfiles() async throws {
        let (model, ids, _) = try await makeModel(["anna", "work"])
        let client = try #require(model.client)
        let chat = try await client.request("create_chat_by_contact_id", [ids[1], 1], as: Int.self)
        let url = try #require(URL(string: "digues://chat?accountId=\(ids[1])&chatId=\(chat)"))
        #expect(model.open(url))
        await model.linkTask?.value

        #expect(shown(model) == ids[0])
        #expect(model.linkPrompt != nil)
        #expect(model.chatToOpen == nil)
    }

    @Test func aNotificationForAMissingChatKeepsTheCurrentProfile() async throws {
        let (model, ids, _) = try await makeModel(["anna", "work"])
        model.handleNotificationTap(accountId: ids[1], chatId: 99999)
        await model.linkTask?.value

        #expect(shown(model) == ids[0])
        #expect(model.linkPrompt == nil)
        #expect(model.chatToOpen == nil)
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
            appearance.updateChat(AppearanceSettings.chatKey(accountId: id, chatId: 10)) { $0.accentId = "blue" }
        }

        // Another profile: the one on screen stays.
        try await model.deleteAccount(ids[2])
        #expect(shown(model) == ids[0])
        #expect(model.profiles.profiles.map(\.id) == [ids[0], ids[1]])
        #expect(defaults.object(forKey: ChatListStore.archiveHiddenKey(ids[2])) == nil)
        #expect(defaults.bool(forKey: ChatListStore.archiveHiddenKey(ids[1])))
        #expect(appearance.settings.chatStyles.keys.sorted() == ["\(ids[0]):10", "\(ids[1]):10"])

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
        #expect(appearance.settings.chatStyles.isEmpty)
    }

    @Test func settingSelfAvatarBeforeTransportPersistsInCore() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = try CoreSession(directory: root.appending(path: "accounts")).client
        let id = try await client.addAccount()

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
        let image = renderer.image { ctx in
            UIColor.systemPurple.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let data = try #require(image.jpegData(compressionQuality: 0.9))
        let tempAvatar = try #require(await SettingsView.writeAvatar(data))

        // Exact order used by AppModel.createChatmailProfile: displayname and selfavatar before transport.
        try await client.setConfig(accountId: id, key: "displayname", value: "Marc")
        try await client.setConfig(accountId: id, key: "selfavatar", value: tempAvatar.path)
        _ = try await client.request("add_pseudo_transport", [id, "marc@example.invalid"], as: CoreNull.self)
        await SettingsView.remove(tempAvatar)

        let contact = try await client.getContact(accountId: id, contactId: 1)
        let savedPath = try #require(contact.profileImage)
        #expect(savedPath != tempAvatar.path)
        #expect(FileManager.default.fileExists(atPath: savedPath))

        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = AppModel(client: client, defaults: defaults)
        await model.profiles.reload().value
        #expect(model.profiles.profiles.first?.avatarPath == savedPath)
    }

    @Test func anInviteOpenedDuringOnboardingWaitsForTheNewProfile() async throws {
        let (model, ids, _) = try await makeModel(["anna", "bob"])
        let invite = try await #require(model.client).getChatSecurejoinQRCode(accountId: ids[1], chatId: nil)
        let backup = try await model.exportBackup(accountId: ids[0], to: root.appending(path: "backup-invite"))
        let flag = "DiguesHasConfiguredProfile"
        let hostFlag = UserDefaults.standard.object(forKey: flag)
        defer { UserDefaults.standard.set(hostFlag, forKey: flag) }
        try await model.deleteAccount(ids[1])
        try await model.deleteAccount(ids[0])
        guard case .onboarding = model.phase else {
            Issue.record("expected onboarding after removing the only profile")
            return
        }

        #expect(model.open(try #require(URL(string: invite))))
        #expect(model.queuedLink == .qr(invite))
        #expect(model.linkPrompt == nil)  // no "set up first" dead end

        try await model.importBackup(from: backup.path)
        #expect(model.queuedLink == nil)
        await model.linkTask?.value
        #expect(model.linkPrompt?.title == "Chat with bob?")
    }

    @Test func aDeviceOfferReservesItsProfileAndReleasesItOnFailure() async throws {
        let (model, ids, _) = try await makeModel(["anna", "work"])
        func offer() async throws {
            await #expect(throws: OnboardingError.self) { try await model.switchAccount(to: ids[1]) }
            throw CancellationError()
        }
        await #expect(throws: CancellationError.self) { try await model.withDeviceLink(accountId: ids[0], offer) }
        try await model.switchAccount(to: ids[1])
        #expect(shown(model) == ids[1])
    }

    @Test func exportingAndImportingABackupRestoresTheProfile() async throws {
        let (model, ids, _) = try await makeModel(["anna"])
        let exportDir = root.appending(path: "backup-export")
        let backupFile = try await model.exportBackup(accountId: ids[0], to: exportDir)
        #expect(FileManager.default.fileExists(atPath: backupFile.path))

        // Delete the only profile -> returns to onboarding, then restore from the exported archive.
        let flag = "DiguesHasConfiguredProfile"
        let hostFlag = UserDefaults.standard.object(forKey: flag)
        defer { UserDefaults.standard.set(hostFlag, forKey: flag) }
        try await model.deleteAccount(ids[0])
        guard case .onboarding = model.phase else {
            Issue.record("expected onboarding after removing the only profile")
            return
        }

        try await model.importBackup(from: backupFile.path)
        let restoredId = try #require(shown(model))
        let restored = try #require(model.profiles.profiles.first { $0.id == restoredId })
        #expect(restored.name == "anna")
        #expect(restored.address == "anna@example.invalid")
    }
}

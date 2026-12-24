import Foundation
import Testing

@testable import Digues

@MainActor
struct HomeButtonsStoreTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "dev.ondori.Digues.HomeButtonsStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test func defaultsToQRMenuTopAndSettingsBottom() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HomeButtonsStore(defaults: defaults)
        #expect(store.top == .qrMenu)
        #expect(store.bottom == .settings)
        #expect(store.isDefault)
    }

    @Test func persistsChoicesAcrossReloads() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HomeButtonsStore(defaults: defaults)
        store.setTop(.newMessage)
        store.setBottom(.savedMessages)
        #expect(!store.isDefault)

        let reloaded = HomeButtonsStore(defaults: defaults)
        #expect(reloaded.top == .newMessage)
        #expect(reloaded.bottom == .savedMessages)
    }

    @Test func unknownRawValuesFallBackToDefaults() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("not-an-action", forKey: HomeButtonsStore.topKey)
        defaults.set("also-invalid", forKey: HomeButtonsStore.bottomKey)

        let store = HomeButtonsStore(defaults: defaults)
        #expect(store.top == .qrMenu)
        #expect(store.bottom == .settings)
    }

    @Test func pickingOtherSlotsActionSwapsBothSlots() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HomeButtonsStore(defaults: defaults)
        store.setTop(.settings)
        #expect(store.top == .settings)
        #expect(store.bottom == .qrMenu)

        store.setBottom(.settings)
        #expect(store.top == .qrMenu)
        #expect(store.bottom == .settings)
    }

    @Test func pickingOtherSlotsActionWhenCurrentSlotIsNoneSwapsNoneToOtherSlot() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HomeButtonsStore(defaults: defaults)
        store.setTop(.none)
        #expect(store.top == .none)
        #expect(store.bottom == .settings)

        store.setTop(.settings)
        #expect(store.top == .settings)
        #expect(store.bottom == .none)
    }

    @Test func noneIsAllowedInBothSlotsWithoutSwapping() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HomeButtonsStore(defaults: defaults)
        store.setTop(.none)
        store.setBottom(.none)
        #expect(store.top == .none)
        #expect(store.bottom == .none)
        #expect(!store.isDefault)
    }

    @Test func resetRestoresDefaultActions() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HomeButtonsStore(defaults: defaults)
        store.setTop(.contacts)
        store.setBottom(.scanQR)
        store.reset()
        #expect(store.top == .qrMenu)
        #expect(store.bottom == .settings)
        #expect(store.isDefault)
    }

    @Test func profileMenuOmitsActionsAlreadyOnHomeButtonsAndKeepsOrder() {
        #expect(
            HomeButtonsStore.profileMenuItems(top: .qrMenu, bottom: .settings) == [
                .contacts, .newMessage, .selectChats, .offlineMode,
            ])
        #expect(
            HomeButtonsStore.profileMenuItems(top: .newMessage, bottom: .settings) == [
                .myQRCode, .contacts, .selectChats, .offlineMode,
            ])
        #expect(
            HomeButtonsStore.profileMenuItems(top: .contacts, bottom: .settings) == [
                .myQRCode, .newMessage, .selectChats, .offlineMode,
            ])
        #expect(
            HomeButtonsStore.profileMenuItems(top: .newMessage, bottom: .none) == [
                .myQRCode, .contacts, .settings, .selectChats, .offlineMode,
            ])
        #expect(
            HomeButtonsStore.profileMenuItems(top: .qrMenu, bottom: .savedMessages) == [
                .contacts, .newMessage, .settings, .selectChats, .offlineMode,
            ])
    }
}

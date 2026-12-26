import Chatmail
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct ContactsViewTests {
    @Test func theListFollowsContactChangesOnlyWhileItIsOnScreen() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try CoreSession(directory: directory)
        let account = try await session.client.addAccount()
        _ = try await session.client.request(
            "add_pseudo_transport", [account, "demo@example.invalid"], as: CoreNull.self)
        var changes = 0
        session.events.register { if $0.kind == .unknown("ContactsChanged") { changes += 1 } }
        session.events.start()
        func settle(_ done: () -> Bool) async throws {
            for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        }
        let store = ContactsStore(client: session.client, accountId: account)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: ContactsView(session: session, store: store).appEnvironment(AppModel(), appearance: AppearanceStore()))
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        try await settle { store.isLoaded }
        #expect(store.contacts.isEmpty)

        _ = try await PeerInfoTests.makeKeyContact(session.client, into: account, address: "a@example.invalid", name: "Ada")
        try await settle { !store.contacts.isEmpty }
        #expect(store.contacts.map(\.displayName) == ["Ada"])

        window.rootViewController = UIViewController()
        window.layoutIfNeeded()
        await store.reload().value
        let before = changes
        _ = try await PeerInfoTests.makeKeyContact(session.client, into: account, address: "b@example.invalid", name: "Bea")
        try await settle { changes > before }
        try #require(changes > before)
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.contacts.map(\.displayName) == ["Ada"])
    }
}

import Chatmail
import Foundation
import Observation
import SwiftUI

/// A configured profile as the switcher shows it.
struct Profile: Identifiable, Equatable {
    let id: Int
    var name: String
    var address: String
    var color: String?
    var avatarPath: String?
    /// Fresh messages outside muted chats and contact requests, as core counts them for a badge.
    var unread: Int

    var secondaryAddress: String? { address.isEmpty || address == name ? nil : address }
}

/// The configured profiles in core's order, with what the switcher and the badges show of each.
@MainActor @Observable
final class ProfileStore {
    private(set) var profiles: [Profile] = []
    var reorderError: String?
    @ObservationIgnored private var client: (any CoreClient)?
    @ObservationIgnored private let reloader = Coalescer()
    @ObservationIgnored private let reorderPersister = Coalescer()
    /// Target id order while a `set_accounts_order` write is pending; reloads preserve it until core confirms.
    @ObservationIgnored private var pendingOrder: [Int]?
    /// Last order confirmed by core before the current drag sequence, used to roll back on failure.
    @ObservationIgnored private var lastConfirmedOrder: [Int]?

    func attach(_ client: any CoreClient) { self.client = client }

    func name(of accountId: Int) -> String? { profiles.first { $0.id == accountId }?.name }

    /// Unread messages outside `accountId`: the Settings tab badge.
    func unread(outside accountId: Int) -> Int {
        profiles.lazy.filter { $0.id != accountId }.map(\.unread).reduce(0, +)
    }

    func handle(_ event: CoreEvent) {
        switch event.kind {
        case .accountsChanged, .accountsItemChanged, .overflow, .incomingMsg, .incomingMsgBunch, .msgsNoticed, .msgsChanged:
            reload()
        default: break
        }
    }

    @discardableResult
    func reload() -> Task<Void, Never> { reloader.run { await self.load() } }

    /// Reorders profiles optimistically and persists the new order to core sequentially, rolling back on failure.
    @discardableResult
    func reorder(fromOffsets source: IndexSet, toOffset destination: Int) -> Task<Void, Never>? {
        guard profiles.count > 1, client != nil else { return nil }
        let previousIds = profiles.map(\.id)
        profiles.move(fromOffsets: source, toOffset: destination)
        let newIds = profiles.map(\.id)
        guard newIds != previousIds else { return nil }
        if lastConfirmedOrder == nil { lastConfirmedOrder = previousIds }
        pendingOrder = newIds
        return reorderPersister.run { await self.persistPendingOrder() }
    }

    private func persistPendingOrder() async {
        guard let client, let target = pendingOrder else { return }
        do {
            try await CoreIOLock.holding {
                _ = try await client.request("set_accounts_order", [target], as: CoreNull.self)
            }
            if pendingOrder == target {
                pendingOrder = nil
                lastConfirmedOrder = nil
            }
        } catch {
            guard pendingOrder == target else { return }
            let rollback = lastConfirmedOrder
            pendingOrder = nil
            lastConfirmedOrder = nil
            if let rollback {
                profiles = Self.ordered(profiles, by: rollback)
            }
            reorderError = error.localizedDescription
            reload()
        }
    }

    private func load() async {
        // A failed read keeps what was shown.
        guard let client, let ids = try? await client.getAllAccountIds() else { return }
        var loaded: [Profile] = []
        for id in ids {
            let known = profiles.first { $0.id == id }
            guard let info = try? await client.getAccountInfo(accountId: id) else {
                if let known { loaded.append(known) }
                continue
            }
            guard info.kind == "Configured" else { continue }
            // The own contact's address, as the Settings header shows it.
            let address = (try? await client.getContact(accountId: id, contactId: 1))?.address ?? known?.address
            let fresh = try? await client.request("get_fresh_msgs", [id], as: [Int].self)
            loaded.append(
                Profile(
                    id: id, name: info.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? address ?? "", address: address ?? "",
                    color: info.color, avatarPath: info.profileImage, unread: fresh?.count ?? known?.unread ?? 0))
        }
        let orderedLoaded = pendingOrder.map { Self.ordered(loaded, by: $0) } ?? loaded
        if orderedLoaded != profiles { profiles = orderedLoaded }
    }

    private static func ordered(_ profiles: [Profile], by ids: [Int]) -> [Profile] {
        let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        return profiles.enumerated().sorted { a, b in
            let pa = positions[a.element.id] ?? Int.max
            let pb = positions[b.element.id] ?? Int.max
            return pa != pb ? pa < pb : a.offset < b.offset
        }.map(\.element)
    }
}

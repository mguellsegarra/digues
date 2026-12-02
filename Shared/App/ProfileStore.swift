import Chatmail
import Observation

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
    @ObservationIgnored private var client: (any CoreClient)?
    @ObservationIgnored private let reloader = Coalescer()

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
        if loaded != profiles { profiles = loaded }
    }
}

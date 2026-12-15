import SwiftUI

/// The text that goes with a shared invite.
enum InviteLink {
    static func message(_ invite: String, for badge: QRBadge = .digues) -> String {
        let link = DeepLink.shareable(invite, for: badge)
        return switch badge {
        case .digues: String(localized: "Chat with me on Digues: \(link)")
        case .deltaChat: String(localized: "Chat with me on Delta Chat: \(link)")
        }
    }
}

/// Empty Chats and Contacts: what to do first, with Add Contact one tap away.
struct InviteEmptyState: View {
    let title: LocalizedStringKey
    let systemImage: String
    let add: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text("Share your link or scan someone’s code to start chatting.")
        } actions: {
            Button("Add Contact", action: add)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

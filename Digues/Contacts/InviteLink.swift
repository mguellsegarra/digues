import SwiftUI

/// The text that goes with a shared invite.
enum InviteLink {
    static func message(_ invite: String) -> String { String(localized: "Chat with me on Digues: \(DeepLink.shareable(invite))") }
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

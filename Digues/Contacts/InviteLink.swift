import Chatmail
import SwiftUI

/// Opens the share sheet with this profile's invite link in one tap; disabled until core returns the link.
struct InviteLink<Label: View>: View {
    let accountId: Int
    @ViewBuilder let label: Label
    @Environment(AppModel.self) private var model
    @State private var invite: String?

    var body: some View {
        ShareLink(item: Self.message(invite ?? "")) { label }
            .disabled(invite == nil)
            .task(id: accountId) {
                // A failed read leaves the button disabled; My QR Code in Contacts shows the error.
                invite = try? await model.client?.getChatSecurejoinQRCode(accountId: accountId)
            }
    }

    static func message(_ invite: String) -> String { String(localized: "Chat with me on Digues: \(DeepLink.shareable(invite))") }
}

/// Empty Chats and Contacts: what to do first, with the invite one tap away.
struct InviteEmptyState: View {
    let title: LocalizedStringKey
    let systemImage: String
    let accountId: Int

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text("Share your link or show your QR code to start chatting.")
        } actions: {
            InviteLink(accountId: accountId) { Text("Share My Link") }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

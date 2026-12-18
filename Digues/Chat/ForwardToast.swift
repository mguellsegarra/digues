import Chatmail
import SwiftUI

/// Confirmation shown above the composer after forwarding one or more messages.
struct ForwardToast: Equatable, Identifiable {
    let id = UUID()
    let accountId: Int
    let chatId: Int
    let chatName: String
    let isSavedMessages: Bool
    let messageCount: Int

    var isMultiple: Bool { messageCount > 1 }

    var announcement: String {
        let destination = isSavedMessages ? String(localized: "Saved Messages") : chatName
        return isMultiple
            ? String(localized: "Messages forwarded to \(destination)")
            : String(localized: "Message forwarded to \(destination)")
    }
}

/// Glass toast confirming a message forward; tapping opens the destination chat when in the same profile.
struct ForwardToastView: View {
    let toast: ForwardToast
    let canOpen: Bool
    let onTap: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ToastView(message: messageText, lineLimit: 2) {
            icon
        }
        .padding(.horizontal, DiguesMetrics.Navigation.horizontalInset)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(toast.announcement)
        .accessibilityAddTraits(canOpen ? .isButton : [])
        .accessibilityAction { if canOpen { onTap() } }
        .accessibilityHidden(!canOpen)
    }

    @ViewBuilder private var icon: some View {
        if toast.isSavedMessages {
            AvatarView(style: .savedMessages, size: 28)
        } else {
            Image(systemName: "arrowshape.turn.up.right.fill")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 28, height: 28)
        }
    }

    private var destinationText: Text {
        let base = toast.isSavedMessages ? Text("Saved Messages") : Text(verbatim: toast.chatName)
        return
            base
            .fontWeight(.semibold)
            .foregroundStyle(canOpen ? theme.accent : theme.chrome.navBarPrimaryText)
    }

    private var messageText: Text {
        if toast.isMultiple {
            Text("Messages forwarded to \(destinationText)")
        } else {
            Text("Message forwarded to \(destinationText)")
        }
    }
}

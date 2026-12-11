import Chatmail
import SwiftUI

/// What the chat shows where the composer goes.
enum ChatBottomBar: Equatable {
    case deviceNotice, request, composer, draftError, none

    static func kind(for chat: ChatInfo?, hasReadDraft: Bool, hasDraftError: Bool, isSearching: Bool) -> Self {
        guard let chat else { return .none }
        if chat.isDeviceChat { return isSearching ? .none : .deviceNotice }
        // Core can't send to a request until it is accepted.
        if chat.isContactRequest { return isSearching ? .none : .request }
        guard chat.canSend == true else { return .none }
        if hasReadDraft { return .composer }
        return hasDraftError && !isSearching ? .draftError : .none
    }
}

/// A contact request in the composer's place: who is asking on its own line, then two large buttons.
/// Taller than the composer on purpose; accepting animates it down to the composer.
struct ChatRequestBar: View {
    let name: String
    let aboveMinimizedApp: Bool
    let accept: () -> Void
    let block: () -> Void
    @Environment(\.diguesTheme) private var theme

    /// Button height; the card radius stays concentric with the capsules at `padding`.
    private static let buttonHeight: CGFloat = 50
    private static let padding: CGFloat = 12

    var body: some View {
        let insets = DiguesMetrics.Composer.insets(
            keyboardPresented: false,
            safeBottom: aboveMinimizedApp ? 0 : UIApplication.shared.activeWindow?.safeAreaInsets.bottom ?? 0)
        VStack(spacing: Self.padding) {
            Text("\(name) wants to chat with you")
                .font(DiguesTypography.chatListTitle)
                .foregroundStyle(theme.composer.inputText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            HStack(spacing: Self.padding) {
                Button(action: block) {
                    Text("Block")
                        .font(DiguesTypography.compactButton)
                        .foregroundStyle(theme.list.destructive)
                        .frame(maxWidth: .infinity, minHeight: Self.buttonHeight)
                        .diguesGlassPill(.panel, interactive: true)
                }
                Button(action: accept) {
                    Text("Accept")
                        .font(DiguesTypography.compactButton)
                        .foregroundStyle(theme.composer.sendButtonIcon)
                        .frame(maxWidth: .infinity, minHeight: Self.buttonHeight)
                        .diguesGlassPill(.tinted(theme.composer.sendButtonBackground), interactive: true)
                }
            }
        }
        .buttonStyle(.pressDim)
        .padding(Self.padding)
        .diguesGlassCard(.panel, cornerRadius: Self.buttonHeight / 2 + Self.padding)
        .padding(.horizontal, insets.horizontal)
        .padding(.bottom, insets.bottom)
    }
}

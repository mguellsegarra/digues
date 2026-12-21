import SwiftUI

/// Per-chat theme, accent, and wallpaper picker shown from Peer Info in Modern mode.
struct ModernChatAppearanceView: View {
    let chat: String

    var body: some View {
        ThemeStudioView(chat: chat)
    }
}

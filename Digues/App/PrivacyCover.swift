import UIKit

/// Covers the windows while the app isn't active, so the app switcher shows no chat. Off unless the user turns it on.
@MainActor
enum PrivacyCover {
    static let key = "hidesInAppSwitcher"
    private static var covers: [UIView] = []
    /// `"accountId:chatId"` keys for locked chats currently open in the navigation stack.
    private static var openLockedChats: Set<String> = []

    static var hasOpenLockedChat: Bool { !openLockedChats.isEmpty }

    static func markLockedChatOpen(accountId: Int, chatId: Int) {
        openLockedChats.insert(ChatLockPreferences.chatKey(accountId: accountId, chatId: chatId))
    }

    static func unmarkLockedChat(accountId: Int, chatId: Int) {
        openLockedChats.remove(ChatLockPreferences.chatKey(accountId: accountId, chatId: chatId))
    }

    static func clearOpenLockedChats() {
        openLockedChats.removeAll()
    }

    static func update(active: Bool) {
        let hides = UserDefaults.standard.bool(forKey: key)
        // The share extension shows chat names too and reads the choice from the shared defaults.
        UserDefaults(suiteName: "group.dev.ondori.Digues")?.set(hides, forKey: key)
        let shouldCover = hides || (hasOpenLockedChat && !DeviceOwner.isAuthenticating)
        guard !active, shouldCover else {
            for cover in covers { cover.removeFromSuperview() }
            covers = []
            return
        }
        // Every window, also one made since the last update: the call window may come and go while the app is away.
        covers.removeAll { $0.window == nil }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows where !covers.contains(where: { $0.superview === window }) {
            // On the window itself, above sheets and apps presented from UIKit.
            let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
            view.frame = window.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(view)
            covers.append(view)
        }
    }
}

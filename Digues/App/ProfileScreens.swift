import Chatmail
import Foundation

/// What the iPhone does on screen around a profile change. `AppModel` calls it; the Mac has its own.
@MainActor
final class ProfileScreens {
    let webxdcDock = WebxdcDock()
    /// The stores of the profile being shown, loaded before its tabs appear so they arrive complete.
    private(set) var prepared: PreparedProfile?
    /// The tabs on screen, to close what the outgoing profile has open before another one takes over.
    weak var tabs: TabNavigationController?
    /// Set by the app: conversation styles and wallpapers are kept per profile.
    weak var appearance: AppearanceStore?

    func prepare(_ accountId: Int, client: any CoreClient) async {
        prepared = await PreparedProfile.load(client, accountId: accountId)
    }

    /// Every screen above the tab roots closes, and playback stops with them.
    func leave() {
        VoicePlayback.shared.stop()
        MessageSpeech.shared.stop()
        StickerFlight.cancel()
        SendFlight.reset()
        MediaFlight.reset()
        webxdcDock.reset()
        tabs?.closeDetails()
    }

    func select(accountId: Int) { StickerLibrary.shared.select(accountId: accountId) }

    /// Drops what the iPhone kept about a removed profile; `files` is the folder that held its attachments.
    func forget(accountId: Int, files: URL?, in defaults: UserDefaults) {
        VoicePlayback.shared.stop()
        MessageSpeech.shared.stop()
        if let files { VoiceTranscripts.shared.forget(under: files) }
        appearance?.settings.forget(accountId: accountId)
        defaults.removeObject(forKey: StickerLibrary.recentKey(accountId))
        LocationSharing.shared.forget(accountId: accountId)
        if webxdcDock.minimized.contains(where: { $0.accountId == accountId }) { webxdcDock.reset() }
        WebxdcStore.shared.forget(accountId: accountId)
        PollStore.shared.forget(accountId: accountId)
    }
}

/// What a profile's three tabs show first.
@MainActor
struct PreparedProfile {
    let accountId: Int
    let chats: ChatListStore
    let contacts: ContactsStore
    let profile: SettingsProfile

    static func load(_ client: any CoreClient, accountId: Int) async -> Self {
        let chats = ChatListStore(client: client, accountId: accountId)
        let contacts = ContactsStore(client: client, accountId: accountId)
        let (chatsLoad, contactsLoad) = (chats.reload(), contacts.reload())
        let profile = await SettingsProfile.load(client, accountId: accountId)
        await chatsLoad.value
        await contactsLoad.value
        return Self(accountId: accountId, chats: chats, contacts: contacts, profile: profile)
    }
}

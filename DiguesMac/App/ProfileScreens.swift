import Chatmail
import Foundation

/// The main window follows `AppModel.phase`. App windows close when the current profile leaves.
@MainActor
final class ProfileScreens {
    /// Conversation styles and wallpapers are kept per profile; tests pass their own store.
    lazy var appearance = AppearanceStore.shared

    func prepare(_ accountId: Int, client: any CoreClient) async {}
    func leave() { WebxdcWindow.closeAll() }
    func select(accountId: Int) { StickerLibrary.shared.select(accountId: accountId) }

    /// Drops what the Mac kept about a removed profile.
    func forget(accountId: Int, files: URL?, in defaults: UserDefaults) {
        WebxdcStore.shared.forget(accountId: accountId)
        PollStore.shared.forget(accountId: accountId)
        if let files { VoiceTranscripts.shared.forget(under: files) }
        LocationSharing.shared.forget(accountId: accountId)
        appearance.settings.forget(accountId: accountId)
        defaults.removeObject(forKey: ArchiveMode.key(accountId))
        defaults.removeObject(forKey: StickerLibrary.recentKey(accountId))
    }
}

import Chatmail
import Foundation

/// The Mac rebuilds its window from `AppModel.phase` and retires a removed profile's workspace through
/// `ChatComposition.withAccountRemoval`, so only `forget` has work to do here.
@MainActor
final class ProfileScreens {
    /// Conversation styles and wallpapers are kept per profile; tests pass their own store.
    lazy var appearance = AppearanceStore.shared

    func prepare(_ accountId: Int, client: any CoreClient) async {}
    func leave() {}
    func select(accountId: Int) {}

    /// Drops what the Mac kept about a removed profile.
    func forget(accountId: Int, files: URL?, in defaults: UserDefaults) {
        appearance.settings.forget(accountId: accountId)
        defaults.removeObject(forKey: ArchiveMode.key(accountId))
    }
}

import Chatmail
import Foundation

/// The Mac rebuilds its window from `AppModel.phase` and retires a removed profile's workspace through
/// `ChatComposition.withAccountRemoval`, so these hooks of the iPhone have nothing to do here.
@MainActor
final class ProfileScreens {
    func prepare(_ accountId: Int, client: any CoreClient) async {}
    func leave() {}
    func select(accountId: Int) {}
    func forget(accountId: Int, files: URL?, in defaults: UserDefaults) {}
}

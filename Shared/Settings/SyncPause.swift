import Foundation
import Observation

/// The user's choice to stop fetching and sending for every profile until they resume. Kept across launches.
@MainActor @Observable final class SyncPause {
    static let shared = SyncPause(defaults: .standard)
    nonisolated static let key = "syncPaused"

    var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Self.key)
            onChange?()
        }
    }
    /// AppModel starts or stops core's network.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
    }
}

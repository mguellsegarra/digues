import Foundation
import LocalAuthentication

/// Face ID, Touch ID or the passcode, before something that hands out the whole profile.
enum DeviceOwner {
    static func confirm(_ reason: String) async throws {
        let context = LAContext()
        // Without a passcode there is nothing to ask for.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return }
        try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }
}

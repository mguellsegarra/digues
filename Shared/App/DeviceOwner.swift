import Foundation
import LocalAuthentication

/// Face ID, Touch ID or the passcode, before something that hands out the whole profile.
enum DeviceOwner {
    static func confirm(_ reason: String) async throws {
        let context = LAContext()
        var error: NSError?
        if !context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            guard isPasscodeMissing(error) else { throw error ?? LAError(.authenticationFailed) }
            return
        }
        try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }

    /// Only a device without a passcode has nothing to ask for; any other failure (lockout, busy) stays closed.
    nonisolated static func isPasscodeMissing(_ error: NSError?) -> Bool {
        error?.domain == LAErrorDomain && error?.code == LAError.Code.passcodeNotSet.rawValue
    }
}

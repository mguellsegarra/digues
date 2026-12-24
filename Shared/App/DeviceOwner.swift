import Foundation
import LocalAuthentication

/// Face ID, Touch ID or the passcode, before something that hands out the whole profile.
enum DeviceOwner {
    /// True while a biometric or passcode prompt is on screen, so app-switcher covers don't flash over it.
    @MainActor private(set) static var isAuthenticating = false

    static func confirm(_ reason: String) async throws {
        let context = LAContext()
        var error: NSError?
        if !context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            guard isPasscodeMissing(error) else { throw error ?? LAError(.authenticationFailed) }
            return
        }
        await MainActor.run { isAuthenticating = true }
        defer { Task { @MainActor in isAuthenticating = false } }
        try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }

    /// Only a device without a passcode has nothing to ask for; any other failure (lockout, busy) stays closed.
    nonisolated static func isPasscodeMissing(_ error: NSError?) -> Bool {
        error?.domain == LAErrorDomain && error?.code == LAError.Code.passcodeNotSet.rawValue
    }
}

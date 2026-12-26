import Foundation

/// Serializes tests that claim the key window/first responder or trigger `UIApplication.shared.dismissKeyboard()`
/// (`sendAction(#selector(UIResponder.resignFirstResponder), to: nil, ...)`), so parallel Swift Testing suites
/// cannot resign another test's text view mid-assertion.
@MainActor
enum KeyWindowTestLock {
    private static var locked = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    @discardableResult
    static func withLock<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        if locked {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            locked = true
        }
        defer {
            if let next = waiters.first {
                waiters.removeFirst()
                next.resume()
            } else {
                locked = false
            }
        }
        return try await body()
    }
}

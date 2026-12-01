import Observation

/// Runs `apply` now and again after any value it read changes, once per main-actor turn however many changed.
@MainActor
final class ObservationLoop {
    private var isActive = true
    private let apply: @MainActor () -> Void

    init(_ apply: @escaping @MainActor () -> Void) {
        self.apply = apply
        track()
    }

    func cancel() { isActive = false }

    private func track() {
        guard isActive else { return }
        // onChange fires before the new value is stored, so the re-read waits for the next turn.
        withObservationTracking(apply) { [weak self] in
            Task { @MainActor in self?.track() }
        }
    }
}

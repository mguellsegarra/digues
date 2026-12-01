import UIKit

/// iOS hides the keyboard when the app leaves the foreground and shows it again on return. Following that would
/// draw the app switcher snapshot without the keyboard's room and jump on return, so the room is held meanwhile.
@MainActor @Observable final class KeyboardHold {
    /// Bottom room the keyboard took beyond the home indicator, while held.
    private(set) var held: CGFloat?
    @ObservationIgnored private var keyboard: CGFloat = 0
    private(set) var isPresented = false
    @ObservationIgnored private var release: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let on = { (name: Notification.Name, handle: @escaping @MainActor (CGRect?) -> Void) in
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                MainActor.assumeIsolated { handle(end) }
            }
        }
        observers = [
            on(UIResponder.keyboardWillChangeFrameNotification) { [weak self] end in
                guard let self, UIApplication.shared.applicationState == .active, let end,
                    let window = UIApplication.shared.activeWindow
                else { return }
                keyboard = max(0, window.bounds.maxY - end.minY - window.safeAreaInsets.bottom)
                if isPresented != (keyboard > 0) { isPresented = keyboard > 0 }
            },
            on(UIApplication.willResignActiveNotification) { [weak self] _ in
                guard let self, keyboard > 0 else { return }
                release?.cancel()
                held = keyboard
            },
            on(UIApplication.didBecomeActiveNotification) { [weak self] _ in
                guard let self, held != nil else { return }
                // A keyboard that doesn't come back (a resign elsewhere) would leave the room empty for good.
                release = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    self?.held = nil
                }
            },
            on(UIResponder.keyboardDidShowNotification) { [weak self] _ in self?.letGo() },
            on(UIResponder.keyboardDidHideNotification) { [weak self] _ in self?.letGo() },
        ]
    }

    isolated deinit {
        release?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    private func letGo() {
        guard held != nil, UIApplication.shared.applicationState == .active else { return }
        release?.cancel()
        held = nil
    }
}

import UIKit

/// iOS hides the keyboard when the app leaves the foreground and shows it again on return. Following that would
/// draw the app switcher snapshot without the keyboard's room and jump on return, so the room is held meanwhile.
@MainActor @Observable final class KeyboardHold {
    /// Bottom room the keyboard took beyond the home indicator, while held.
    private(set) var held: CGFloat?
    @ObservationIgnored private var keyboard: CGFloat = 0
    private(set) var isPresented = false
    /// Held by the expanded sticker panel rather than by the app switcher.
    @ObservationIgnored private var pinned = false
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
                guard let self, keyboard > 0, !pinned else { return }
                release?.cancel()
                held = keyboard
            },
            on(UIApplication.didBecomeActiveNotification) { [weak self] _ in
                guard let self, held != nil, !pinned else { return }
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

    /// Keeps the keyboard's current room while the sticker panel grows past it, until `pin(false)`.
    func pin(_ pinned: Bool) {
        guard pinned != self.pinned else { return }
        self.pinned = pinned
        release?.cancel()
        held = pinned ? keyboard : nil
    }

    private func letGo() {
        guard held != nil, !pinned, UIApplication.shared.applicationState == .active else { return }
        release?.cancel()
        held = nil
    }
}

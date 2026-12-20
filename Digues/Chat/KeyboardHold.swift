import SwiftUI

/// iOS hides the keyboard when the app leaves the foreground and shows it again on return. Following that would
/// draw the app switcher snapshot without the keyboard's room and jump on return, so the room is held meanwhile.
/// The sticker panel takes the keyboard's room the same way: it is drawn under the composer, not by the system.
@MainActor @Observable final class KeyboardHold {
    /// Bottom room the keyboard took beyond the home indicator, while held.
    private(set) var held: CGFloat?
    @ObservationIgnored private var keyboard: CGFloat = 0
    /// `keyboard` comes from a full system keyboard, not a hardware keyboard's shortcut bar.
    @ObservationIgnored private var fullKeyboard = false
    private(set) var isPresented = false
    /// The sticker panel is drawn under the composer, in the held room; until a system keyboard replaces it, or the
    /// room has closed.
    private(set) var panelShown = false {
        didSet { if panelShown != oldValue { Self.anyPanel.shown = panelShown } }
    }
    /// Whether a chat's sticker panel shows, for chrome outside the chat that keeps clear of the keyboard's room.
    static let anyPanel = PanelPresence()
    /// Posted right before a navigation pop dismisses the leaving screen's keyboard without animation.
    static let willDismissForNavigationNotification = Notification.Name("Digues.keyboardWillDismissForNavigation")
    /// The system keyboard's last full height in each orientation, which the panel takes; kept across chats.
    private static var panelHeights: [Bool: CGFloat] = [:]
    private var landscape = false
    /// Until a keyboard has shown in this orientation, a typical height for it.
    var panelHeight: CGFloat { Self.panelHeights[landscape] ?? (landscape ? 209 : 336) }
    /// A keyboard's height that came while the panel showed, kept for the panel once the keyboard is up.
    @ObservationIgnored private var arrivingHeight: CGFloat?
    /// The panel is open: it keeps the room and the composer's keyboard insets.
    @ObservationIgnored private var pinned = false
    /// The field kept the focus as the panel closed: a system keyboard is on its way over the panel.
    @ObservationIgnored private var handover = false
    /// Gliding the held room down after a navigation pop hid the system keyboard without animation.
    @ObservationIgnored private var dismissing = false
    /// Tells a finished close from one a later open replaced.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var release: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Last keyboard frame reported in screen space, kept across inactive states to reconcile on activation.
    @ObservationIgnored private var announcedEnd: CGRect?
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let isActive: @MainActor () -> Bool
    @ObservationIgnored private let resolveWindow: @MainActor () -> UIWindow?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    init(
        center: NotificationCenter = .default,
        isActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
        window: @escaping @MainActor () -> UIWindow? = { KeyboardHold.currentWindow() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.center = center
        self.isActive = isActive
        self.resolveWindow = window
        self.sleep = sleep
        let on = { (name: Notification.Name, handle: @escaping @MainActor (CGRect?) -> Void) in
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                MainActor.assumeIsolated { handle(end) }
            }
        }
        observers = [
            on(UIResponder.keyboardWillChangeFrameNotification) { [weak self] end in
                guard let self, let end else { return }
                applyFrame(end, allowHide: isActive(), isWillChange: true)
            },
            on(UIResponder.keyboardDidChangeFrameNotification) { [weak self] end in
                guard let self, let end else { return }
                applyFrame(end, allowHide: isActive(), isWillChange: false)
            },
            on(UIApplication.willResignActiveNotification) { [weak self] _ in
                guard let self, keyboard > 0, !pinned else { return }
                release?.cancel()
                held = keyboard
            },
            on(UIApplication.didBecomeActiveNotification) { [weak self] _ in
                guard let self else { return }
                if let announcedEnd { applyFrame(announcedEnd, allowHide: false, isWillChange: false) }
                guard !pinned, !panelShown else { return }
                if held != nil {
                    release?.cancel()
                    // A keyboard that doesn't come back (a resign elsewhere) would leave the room empty for good.
                    let sleep = self.sleep
                    release = Task { [weak self] in
                        do { try await sleep(.seconds(1)) } catch { return }
                        guard let self, !Task.isCancelled, !self.pinned, !self.panelShown else { return }
                        self.held = nil
                        if let announcedEnd = self.announcedEnd {
                            self.applyFrame(announcedEnd, allowHide: true, isWillChange: false)
                        }
                    }
                } else if let announcedEnd {
                    applyFrame(announcedEnd, allowHide: true, isWillChange: false)
                }
            },
            on(UIResponder.keyboardDidShowNotification) { [weak self] end in
                guard let self else { return }
                if let end = end ?? announcedEnd { applyFrame(end, allowHide: false, isWillChange: false) }
                keyboardShown()
            },
            on(UIResponder.keyboardDidHideNotification) { [weak self] end in
                guard let self else { return }
                if let end = end ?? announcedEnd { applyFrame(end, allowHide: isActive(), isWillChange: false) }
                letGo()
            },
            on(Self.willDismissForNavigationNotification) { [weak self] _ in
                self?.dismissForNavigation()
            },
        ]
    }

    isolated deinit {
        if panelShown { Self.anyPanel.shown = false }
        release?.cancel()
        observers.forEach(center.removeObserver)
    }

    private static func currentWindow() -> UIWindow? {
        UIApplication.shared.activeWindow
            ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }?
            .windows.first
    }

    private func applyFrame(_ screenEnd: CGRect, allowHide: Bool, isWillChange: Bool) {
        announcedEnd = screenEnd
        guard let window = resolveWindow() else { return }
        let end = screenEnd.isEmpty ? CGRect.zero : window.convert(screenEnd, from: window.screen.coordinateSpace)
        let nextKeyboard = screenEnd.isEmpty ? 0 : max(0, window.bounds.maxY - end.minY - window.safeAreaInsets.bottom)
        // Only a system keyboard on screen: the panel's own input view is empty.
        let system = !screenEnd.isEmpty && end.height > 100 && end.minY < window.bounds.maxY
        // Ignore hides while inactive so the app-switcher snapshot keeps the keyboard room; always accept shows.
        if nextKeyboard == 0, !allowHide { return }
        if dismissing, nextKeyboard > 0 {
            dismissing = false
            generation += 1
            held = nil
        }
        keyboard = nextKeyboard
        fullKeyboard = system
        if system {
            resize(to: window.bounds.size)
            // While the panel shows it keeps its height; the keyboard takes over the room below.
            if panelShown { arrivingHeight = end.height } else { Self.panelHeights[landscape] = end.height }
        }
        // A keyboard coming over the panel, also one slow to load or tapped up while the panel slides away,
        // takes its room on the way up; `keyboardShown` finishes the handover.
        if isWillChange, system, panelShown, !pinned {
            if !handover { generation += 1 }
            handover = true
            release?.cancel()
            if held != keyboard { withPanelMotion { held = keyboard } }
        } else if held != nil, !pinned, !panelShown, nextKeyboard > 0, held != nextKeyboard {
            // A keyboard returning taller (predictive bar, emoji) must not overlap the held room before didShow.
            held = nextKeyboard
        }
        updatePresented()
    }

    /// The sticker panel opens (true) in the keyboard's room, or closes (false): the room slides away, or, when the
    /// field keeps the focus (`handover`), the system keyboard slides over the panel and takes the room once it is up.
    func pin(_ pinned: Bool, handover keepsFocus: Bool = false) {
        guard pinned != self.pinned else { return }
        self.pinned = pinned
        release?.cancel()
        generation += 1
        handover = false
        if pinned {
            dismissing = false
            if let window = resolveWindow() { resize(to: window.bounds.size) }
            panelShown = true
            // Over a keyboard the room is already there: the keyboard slides away above the panel.
            if fullKeyboard, keyboard > 0 { held = keyboard } else { withPanelMotion { held = panelRoom } }
        } else if panelShown, !keepsFocus {
            closePanel()
        } else if panelShown {
            handover = true
            let generation = generation
            // After the field's deferred resign, which tells a keyboard switch from a close.
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.generation else { return }
                guard UIResponder.textInputIsActive else { return closePanel() }
                // A hardware keyboard shows nothing: then the panel just closes.
                release = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(0.6)) } catch { return }
                    guard let self, generation == self.generation, panelShown else { return }
                    closePanel()
                }
            }
        }
        updatePresented()
    }

    private func closePanel() {
        handover = false
        updatePresented()
        let generation = generation
        withPanelMotion {
            held = 0
        } completion: { [weak self] in
            guard let self, generation == self.generation else { return }
            held = nil
            panelShown = false
        }
    }

    /// A drag on the history pulls the open panel down by `distance`, as it would the keyboard.
    func dragPanel(_ distance: CGFloat) {
        let room = max(0, panelRoom - distance)
        guard pinned, held != room else { return }
        held = room
    }

    /// The window turned: the open panel takes the keyboard's height for the new orientation.
    func resize(to size: CGSize) {
        let landscape = size.width > size.height
        guard landscape != self.landscape else { return }
        self.landscape = landscape
        if pinned { held = panelRoom }
    }

    /// A drag that let go of the panel above its closing point: back to its full room.
    func restorePanel() {
        guard pinned, held != panelRoom else { return }
        withPanelMotion { held = panelRoom }
    }

    /// How far the panel sits below the composer: as the room closes it sinks by the home indicator's height, so it
    /// leaves the screen with the room instead of stopping above the indicator.
    var panelSink: CGFloat {
        let safeBottom = resolveWindow()?.safeAreaInsets.bottom ?? 0
        let room = panelRoom
        guard panelShown, room > 0 else { return safeBottom }
        return safeBottom * (1 - min(1, (held ?? 0) / room))
    }

    private var panelRoom: CGFloat {
        max(0, panelHeight - (resolveWindow()?.safeAreaInsets.bottom ?? 0))
    }

    private func updatePresented() {
        let presented = keyboard > 0 || pinned || handover
        if isPresented != presented { isPresented = presented }
    }

    /// Like the keyboard, the panel's room slides the history with it.
    private func withPanelMotion(_ change: () -> Void, completion: (@MainActor () -> Void)? = nil) {
        let animates = !UIAccessibility.isReduceMotionEnabled && PowerSaving.shared.allows(.interfaceEffects)
        guard animates else {
            change()
            completion?()
            return
        }
        let curve = HistoryInsetCurve.panelExpansion
        var transaction = Transaction(animation: curve.animation)
        transaction.keyboardRoom = true
        transaction.historyInsetCurve = curve
        if let completion { transaction.addAnimationCompletion { MainActor.assumeIsolated(completion) } }
        withTransaction(transaction, change)
    }

    private func keyboardShown() {
        // A system keyboard is up over the panel: it has the room now.
        if let arrivingHeight {
            Self.panelHeights[landscape] = arrivingHeight
            self.arrivingHeight = nil
        }
        if handover, fullKeyboard, keyboard > 0 {
            handover = false
            generation += 1
            release?.cancel()
            held = nil
            panelShown = false
            updatePresented()
        }
        letGo()
    }

    /// Captures the keyboard's room before a navigation pop hides the system keyboard without animation,
    /// then glides the room down on a 0.5 s spring so the composer and history settle smoothly.
    func dismissForNavigation() {
        guard keyboard > 0, !pinned, !panelShown else { return }
        release?.cancel()
        generation += 1
        let generation = generation
        dismissing = true
        held = keyboard
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.generation, dismissing else { return }
            let animates = !UIAccessibility.isReduceMotionEnabled && PowerSaving.shared.allows(.interfaceEffects)
            guard animates else {
                dismissing = false
                held = nil
                return
            }
            let curve = HistoryInsetCurve.spring(duration: 0.5)
            var transaction = Transaction(animation: curve.animation)
            transaction.keyboardRoom = true
            transaction.historyInsetCurve = curve
            transaction.addAnimationCompletion {
                MainActor.assumeIsolated { [weak self] in
                    guard let self, generation == self.generation else { return }
                    dismissing = false
                    held = nil
                }
            }
            withTransaction(transaction) { held = 0 }
        }
    }

    private func letGo() {
        guard held != nil, !pinned, !panelShown, !dismissing, isActive() else { return }
        release?.cancel()
        held = nil
    }
}

@MainActor @Observable final class PanelPresence {
    fileprivate(set) var shown = false
}

extension UIResponder {
    /// Whether a text field or view has the focus, so a keyboard can show.
    fileprivate static var textInputIsActive: Bool {
        focused = nil
        UIApplication.shared.sendAction(#selector(reportFocus), to: nil, from: nil, for: nil)
        return focused is UIKeyInput
    }

    private static weak var focused: UIResponder?

    @objc private func reportFocus() { UIResponder.focused = self }
}

extension Transaction {
    /// The keyboard's room changes on the panel's curve; the history moves its rows on the same curve.
    @Entry var keyboardRoom = false
}

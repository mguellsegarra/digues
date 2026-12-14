import SwiftUI
import UIKit

/// A pack's sticker enlarged over the whole window, as in the reference client: a tap opens it with its menu; a press
/// held 0.4 s shows it until the finger lifts, and one more second held adds the menu, which then stays.
/// It lives in a window of its own, so it covers the sheet it was opened from.
@MainActor @Observable final class StickerPeek {
    struct Action: Identifiable {
        let id: String
        let title: String
        let systemImage: String
        var isDestructive = false
        let run: () -> Void
    }

    struct Sticker {
        let id: String
        let emoji: String
        let view: AnyView
        let send: () -> Void
        var actions: [Action]? = nil

        var menuActions: [Action] {
            actions ?? [Action(id: "send", title: String(localized: "Send Sticker"), systemImage: "paperplane", run: send)]
        }
    }

    private(set) var sticker: Sticker?
    private(set) var shown = false
    private(set) var showsMenu = false
    /// The cell's frame in the window, where the sticker grows from and returns to.
    private(set) var source = CGRect.zero
    /// Window frames of the grid's cells by sticker id; not observed, so scrolling updates no view.
    @ObservationIgnored var frames: [String: CGRect] = [:]
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var pressing: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?
    /// The current press opened the sticker, so its tap must not open it again.
    @ObservationIgnored private var heldOpen = false

    func tap(_ sticker: Sticker, environment: EnvironmentValues) {
        guard !heldOpen, self.sticker == nil else { return }
        open(sticker, environment: environment)
        DiguesHaptics.tap()
        activateMenu()
    }

    func press(_ sticker: Sticker, _ isPressing: Bool, environment: EnvironmentValues) {
        pressing?.cancel()
        guard isPressing else {
            if heldOpen, !showsMenu { close() }
            return
        }
        heldOpen = false
        guard self.sticker == nil else { return }
        pressing = Task {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            open(sticker, environment: environment)
            guard self.sticker != nil else { return }
            heldOpen = true
            DiguesHaptics.tap()
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            DiguesHaptics.impact(.medium)
            activateMenu()
        }
    }

    /// Starts the held preview after a UIKit `UILongPressGestureRecognizer` has already passed its 0.4 s threshold.
    func beginLongPress(_ sticker: Sticker, source: CGRect, environment: EnvironmentValues) {
        pressing?.cancel()
        heldOpen = false
        guard self.sticker == nil else { return }
        frames[sticker.id] = source
        open(sticker, environment: environment)
        guard self.sticker != nil else { return }
        heldOpen = true
        DiguesHaptics.tap()
        pressing = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            DiguesHaptics.impact(.medium)
            activateMenu()
        }
    }

    func endLongPress() {
        pressing?.cancel()
        if heldOpen, !showsMenu { close() }
    }

    /// Idempotent; `action` runs at once, while the sticker goes back.
    func close(then action: (() -> Void)? = nil) {
        pressing?.cancel()
        guard sticker != nil, closing == nil else { return }
        window?.isUserInteractionEnabled = false
        withAnimation(.easeInOut(duration: StickerPeekView.dismissDuration)) {
            shown = false
            showsMenu = false
        }
        action?()
        closing = Task {
            try? await Task.sleep(for: .seconds(StickerPeekView.dismissDuration + 0.04))
            window?.isHidden = true
            window = nil
            sticker = nil
            showsMenu = false
            heldOpen = false
            closing = nil
        }
    }

    private func open(_ sticker: Sticker, environment: EnvironmentValues) {
        guard let scene = UIApplication.shared.activeWindow?.windowScene else { return }
        self.sticker = sticker
        source = frames[sticker.id] ?? .zero
        showsMenu = false
        shown = false
        let overlay = UIWindow(windowScene: scene)
        overlay.windowLevel = .normal + 1
        // Touches go through until the menu shows: the press that opened it is still held on the grid.
        overlay.isUserInteractionEnabled = false
        let host = UIHostingController(rootView: StickerPeekView(peek: self).environment(\.self, environment))
        host.view.backgroundColor = .clear
        overlay.rootViewController = host
        overlay.isHidden = false
        window = overlay
        // The first pass draws the sticker at its cell, so the change below animates from there.
        overlay.layoutIfNeeded()
        withAnimation(StickerPeekView.springIn) {
            shown = true
        }
    }

    private func activateMenu() {
        guard sticker != nil, shown else { return }
        withAnimation(StickerPeekView.springMenu) {
            showsMenu = true
        }
        window?.isUserInteractionEnabled = true
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}

extension View {
    /// A grid cell that opens `sticker` in `peek` on a tap or held press.
    func stickerPeek(_ peek: StickerPeek, id: String, sticker: @escaping () -> StickerPeek.Sticker) -> some View {
        modifier(StickerPeekCell(peek: peek, id: id, sticker: sticker))
    }
}

private struct StickerPeekCell: ViewModifier {
    let peek: StickerPeek
    let id: String
    let sticker: () -> StickerPeek.Sticker
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: { peek.frames[id] = $0 })
            .onTapGesture {
                peek.tap(sticker(), environment: environment)
            }
            .accessibilityAddTraits(.isButton)
            // Held, not recognized: a scroll cancels it, and lifting the finger ends the preview.
            .onLongPressGesture(
                minimumDuration: .infinity, perform: {},
                onPressingChanged: { peek.press(sticker(), $0, environment: environment) })
    }
}

private struct StickerPeekView: View {
    let peek: StickerPeek
    @Environment(\.colorScheme) private var colorScheme

    /// The reference springs: mass 5, stiffness 900, damping 110 (in) or 104 (menu, out), run over 0.4 s or 0.42 s.
    private static func spring(damping: Double, over duration: Double) -> Animation {
        let probe = CASpringAnimation()
        probe.mass = 5
        probe.stiffness = 900
        probe.damping = damping
        return .interpolatingSpring(mass: 5, stiffness: 900, damping: damping).speed(probe.settlingDuration / duration)
    }

    nonisolated static let outSpringDuration = 0.42
    nonisolated static let dismissDuration = 0.22
    static let springIn = spring(damping: 110, over: 0.4)
    static let springMenu = spring(damping: 104, over: outSpringDuration)
    private static let side: CGFloat = 180
    private static let emojiGap: CGFloat = 50
    private static let menuGap: CGFloat = 64
    private static let menuWidth: CGFloat = 220

    var body: some View {
        GeometryReader { proxy in
            if let sticker = peek.sticker {
                let size = proxy.size
                let emojiHeight = sticker.emoji.isEmpty ? 0 : ceil(UIFont.systemFont(ofSize: 32).lineHeight) + Self.emojiGap
                let height = Self.side + emojiHeight
                // A third of the way down, as the reference's free-form preview.
                let frame = CGRect(
                    x: (size.width - Self.side) / 2, y: floor((size.height - height) / 3), width: Self.side, height: height)
                let toSource =
                    peek.source == .zero
                    ? CGSize.zero
                    : CGSize(width: peek.source.midX - frame.midX, height: peek.source.midY - frame.midY)
                let menu = peek.shown && peek.showsMenu
                ZStack(alignment: .topLeading) {
                    backdrop
                    VStack(spacing: Self.emojiGap) {
                        if !sticker.emoji.isEmpty { Text(sticker.emoji).font(DiguesTypography.panelEmoji) }
                        sticker.view.frame(width: Self.side, height: Self.side)
                    }
                    .frame(width: frame.width, height: frame.height)
                    .compositingGroup()
                    .scaleEffect(peek.shown ? 1 : 0.15)
                    .opacity(peek.shown ? 1 : 0)
                    .offset(peek.shown ? .zero : toSource)
                    .offset(x: frame.minX, y: frame.minY)
                    .accessibilityElement()
                    .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
                    .accessibilityAddTraits(.isImage)
                    menuCard(sticker.menuActions)
                        .scaleEffect(menu ? 1 : 0.85)
                        .opacity(menu ? 1 : 0)
                        .offset(
                            menu ? .zero : CGSize(width: 0, height: peek.shown ? -Self.menuGap - frame.height / 2 - 30 : -16)
                        )
                        // Kept on screen in landscape, where the gap under the sticker doesn't fit.
                        .offset(
                            x: (size.width - Self.menuWidth) / 2,
                            y: min(frame.maxY + Self.menuGap, size.height - CGFloat(sticker.menuActions.count * 44 + 16) - 24)
                        )
                        .allowsHitTesting(menu)
                        .accessibilityHidden(!menu)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { peek.close() }
    }

    /// The press keeps the sheet faintly visible; the menu uses the shared Light/Dark blur and dim backdrop.
    private var backdrop: some View {
        let dark = colorScheme == .dark
        return ZStack {
            Color(white: dark ? 0 : 1, opacity: 0.5)
                .animation(.easeInOut(duration: peek.shown ? 0.3 : 0.2)) { $0.opacity(peek.shown ? 1 : 0) }
            ContextBackdropRepresentable(visible: peek.shown && peek.showsMenu, duration: peek.shown ? 0.3 : 0.2)
        }
        .contentShape(Rectangle())
        .onTapGesture { peek.close() }
        .accessibilityHidden(true)
    }

    private func menuCard(_ actions: [StickerPeek.Action]) -> some View {
        VStack(spacing: 0) {
            ForEach(actions) { action in
                Button {
                    peek.close(then: action.run)
                } label: {
                    HStack(spacing: 0) {
                        // As the message menu's rows: the icon centred 36 pt in, the title from 60 pt.
                        Image(systemName: action.systemImage).frame(width: 48).padding(.leading, 12)
                        Text(action.title).font(DiguesTypography.listRowTitle).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 16)
                    }
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressDim)
                .foregroundStyle(action.isDestructive ? Color.red : Color.primary)
            }
        }
        .padding(.vertical, 8)
        .frame(width: Self.menuWidth)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }
}

import SwiftUI

/// Glass search field: a 44pt pill with 16pt side margins, 3pt under the bar and 8pt above the first row. Idle, the magnifier and placeholder sit
/// centred; activating slides them to the leading edge and slides in a round close button from the trailing edge.
/// `visibleHeight` (0...44) squeezes the pill as the list scrolls under the bar: the text fades out below 77% of the
/// height and the glass below 30%.
struct SearchPill: View {
    @Binding var query: String
    @Binding var isActive: Bool
    var visibleHeight: CGFloat = SearchPill.fieldHeight
    var isEnabled = true
    @FocusState private var focused: Bool
    @Environment(\.diguesTheme) private var theme

    nonisolated static let fieldHeight: CGFloat = 44
    nonisolated static let topInset: CGFloat = 3
    /// Under the status bar while searching.
    static let activeTopInset: CGFloat = 8
    nonisolated static let bandHeight: CGFloat = topInset + fieldHeight + 8
    static let sideInset: CGFloat = 16
    private static let iconWidth: CGFloat = 20

    var body: some View {
        let progress = min(max(visibleHeight / Self.fieldHeight, 0), 1)
        let innerAlpha = max(0, progress - 0.77) / 0.23
        let outerAlpha = min(0.3, progress) / 0.3
        HStack(spacing: 8) {
            ZStack(alignment: isActive ? .leading : .center) {
                HStack(spacing: isActive ? 2 : 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: Self.iconWidth)
                    Text("Search").opacity(query.isEmpty ? 1 : 0)
                }
                .padding(.leading, isActive ? 8 : 0)
                .accessibilityHidden(isActive)
                if isActive {
                    TextField("Search", text: $query, prompt: Text(""))
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .padding(.leading, 8 + Self.iconWidth + 2)
                        .padding(.trailing, 12)
                        // Focus once the field has moved: bringing up the keyboard stalls the main thread for a
                        // few frames, which would freeze the move while the rows keep animating.
                        .task {
                            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                            focused = true
                        }
                        // The caret appears once the placeholder has slid to the leading edge.
                        .transition(.opacity.animation(.easeOut(duration: 0.15).delay(0.2)))
                }
            }
            .font(.system(size: 17))
            .foregroundStyle(theme.chrome.searchPlaceholder)
            .frame(maxWidth: .infinity)
            .frame(height: visibleHeight)
            .opacity(innerAlpha)
            .background { Color.clear.diguesGlassPill(.panel, interactive: true).opacity(outerAlpha) }
            .contentShape(Capsule())
            .onTapGesture { if !isActive { setActive(true) } }
            .accessibilityElement(children: isActive ? .contain : .ignore)
            .accessibilityLabel(isActive ? "" : "Search")
            .accessibilityAddTraits(isActive ? [] : .isButton)

            if isActive {
                Button {
                    setActive(false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .frame(width: Self.fieldHeight, height: Self.fieldHeight)
                        .diguesGlassCircle(.panel, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel Search")
                .transition(.offset(x: Self.fieldHeight + 40))
            }
        }
        .padding(.horizontal, Self.sideInset)
        .opacity(isEnabled ? 1 : 0.5)
        .disabled(!isEnabled)
    }

    private func setActive(_ active: Bool) {
        if !active { focused = false }
        withAnimation(DiguesMotion.standardSpring) {
            if !active { query = "" }
            isActive = active
        }
    }
}

/// Where the idle search pill sits for a list scrolled by `offset` (0 = top): it rides the content, then pins under
/// the bar and shrinks from the top until it is gone. Returns the pill's top inside the band and its visible height.
enum SearchPillScroll {
    static func layout(offset: CGFloat) -> (top: CGFloat, height: CGFloat) {
        let top = max(SearchPill.topInset - offset, 0)
        let bottom = SearchPill.topInset + SearchPill.fieldHeight - offset
        return (top, min(max(bottom - top, 0), SearchPill.fieldHeight))
    }

    /// A scroll that stops with the band half shown settles fully open or fully closed.
    static func snapTarget(offset: CGFloat) -> Bool? {
        guard offset > 0, offset < SearchPill.bandHeight else { return nil }
        return offset < SearchPill.bandHeight / 2
    }
}

/// While searching, the field sits inside the emptied navigation bar, which would still take its touches:
/// this turns the bar's hit-testing off so taps reach the field and its close button.
struct NavigationBarPassthrough: UIViewControllerRepresentable {
    let isActive: Bool

    @MainActor final class Coordinator {
        weak var bar: UINavigationBar?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let isActive = isActive, coordinator = context.coordinator
        // The navigation controller is reachable once the controller is in the hierarchy.
        DispatchQueue.main.async {
            guard let bar = controller.navigationController?.navigationBar else { return }
            coordinator.bar = bar
            bar.isUserInteractionEnabled = !isActive
        }
    }

    /// The bar outlives this view, and the controller may already have left it: restore the remembered one.
    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        coordinator.bar?.isUserInteractionEnabled = true
    }
}

import SwiftUI

/// Glass search field: a 44pt pill with 16pt side margins (40pt idle in the chat list, 2pt under the bar and 3pt above
/// the first row). Idle, the magnifier and placeholder sit
/// centred; activating slides them to the leading edge and slides in a round close button from the trailing edge.
/// `visibleHeight` (0...idle height) squeezes the pill as the list scrolls under the bar: the text fades out below 77% of the
/// height and the glass below 30%.
struct SearchPill: View {
    @Binding var query: String
    @Binding var isActive: Bool
    var visibleHeight: CGFloat = SearchPill.fieldHeight
    var isEnabled = true
    var placeholder: LocalizedStringKey = "Search"
    var token: String?
    var removeToken: (() -> Void)?
    var focusReady = true
    var clearTint: Color?
    @State private var activatingFromList = false
    @State private var requestedFocus = false
    @FocusState private var focused: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static let fieldHeight: CGFloat = 44
    nonisolated static let idleHeight: CGFloat = 40
    nonisolated static let topInset: CGFloat = 2
    static var activeTopInset: CGFloat { (UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 0) >= 59 ? 0 : 8 }
    nonisolated static let bandHeight: CGFloat = topInset + idleHeight + 3
    static let sideInset: CGFloat = 16
    private static let iconWidth: CGFloat = 20

    var body: some View {
        let progress = min(max(visibleHeight / (isActive ? Self.fieldHeight : Self.idleHeight), 0), 1)
        let innerAlpha = max(0, progress - 0.77) / 0.23
        let outerAlpha = min(0.3, progress) / 0.3
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: Self.iconWidth)
                    .accessibilityHidden(true)
                if isActive, let token, let removeToken {
                    Button(action: removeToken) {
                        HStack(spacing: 3) {
                            Text(verbatim: token).lineLimit(1)
                            Image(systemName: "xmark.circle.fill").imageScale(.small)
                        }
                        .font(DiguesTypography.navSubtitle)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(theme.accent.opacity(0.13), in: Capsule())
                        .foregroundStyle(theme.accent)
                        .frame(height: Self.fieldHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove sender \(token)")
                    .padding(.horizontal, 2)
                }
                ZStack(alignment: .leading) {
                    // The same placeholder travels with the glass while the field becomes editable.
                    Text(placeholder)
                        .lineLimit(1)
                        .opacity(query.isEmpty ? 1 : 0)
                        .accessibilityHidden(true)
                    if isActive {
                        TextField(placeholder, text: $query, prompt: Text(""))
                            .focused($focused)
                            .submitLabel(.search)
                            .onSubmit { focused = false }
                            .accessibilityLabel(Text(placeholder))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                            .frame(minWidth: 48)
                            .task(id: focusReady) {
                                guard focusReady else { return }
                                if activatingFromList, !reduceMotion {
                                    do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
                                } else {
                                    await Task.yield()
                                }
                                guard !Task.isCancelled, isActive, !requestedFocus else { return }
                                requestedFocus = true
                                focused = true
                            }
                    }
                }
            }
            .padding(.leading, isActive ? 12 : 0)
            .padding(.trailing, isActive ? (query.isEmpty ? 12 : Self.fieldHeight) : 0)
            .font(DiguesTypography.listRowTitle.font(for: .large))
            .foregroundStyle(theme.chrome.searchPlaceholder)
            .frame(maxWidth: .infinity)
            .frame(height: visibleHeight)
            .clipped()
            .opacity(innerAlpha)
            .background { Color.clear.diguesGlassPill(.panel, interactive: true).opacity(outerAlpha) }
            .overlay(alignment: .trailing) {
                if !isActive {
                    Button {
                        setActive(true)
                    } label: {
                        Color.clear.contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(placeholder))
                } else if !query.isEmpty {
                    Button {
                        query = ""
                        focused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(clearTint ?? theme.chrome.searchPlaceholder)
                            .frame(width: Self.fieldHeight, height: Self.fieldHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Search")
                }
            }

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
        activatingFromList = active
        requestedFocus = false
        if !active { focused = false }
        withAnimation(reduceMotion ? nil : DiguesMotion.standardSpring) {
            if !active { query = "" }
            isActive = active
        }
    }
}

/// Where the idle search pill sits for a list scrolled by `offset` (0 = top): it rides the content, then pins under
/// the bar and shrinks from the top until it is gone. Returns the pill's top inside the band and its visible height.
enum SearchPillScroll {
    static let contactBandHeight = SearchPill.fieldHeight + 16

    static func contactLayout(offset: CGFloat, pinned: Bool) -> (top: CGFloat, height: CGFloat) {
        let visible = pinned ? contactBandHeight : min(max(contactBandHeight - offset, 0), contactBandHeight)
        let height = visible * SearchPill.fieldHeight / contactBandHeight
        return ((visible - height) / 2, height)
    }

    static func layout(offset: CGFloat) -> (top: CGFloat, height: CGFloat) {
        let top = max(SearchPill.topInset - offset, 0)
        let bottom = SearchPill.topInset + SearchPill.idleHeight - offset
        return (top, min(max(bottom - top, 0), SearchPill.idleHeight))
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

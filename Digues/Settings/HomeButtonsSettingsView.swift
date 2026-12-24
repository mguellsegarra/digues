import SwiftUI

/// Settings → Personalization → Chat List Buttons: configures the top and bottom action buttons on Chats.
struct HomeButtonsSettingsView: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store = HomeButtonsStore.shared

    private var shouldReduceMotion: Bool {
        reduceMotion || !PowerSaving.shared.allows(.interfaceEffects)
    }

    private var topBinding: Binding<HomeButtonAction> {
        Binding(
            get: { store.top },
            set: { newValue in
                let previousBottom = store.bottom
                let apply = { store.setTop(newValue) }
                if shouldReduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                if store.bottom != previousBottom {
                    AccessibilityNotification.Announcement("\(String(localized: "Bottom")): \(store.bottom.title)").post()
                }
                DiguesHaptics.tap()
            }
        )
    }

    private var bottomBinding: Binding<HomeButtonAction> {
        Binding(
            get: { store.bottom },
            set: { newValue in
                let previousTop = store.top
                let apply = { store.setBottom(newValue) }
                if shouldReduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                if store.top != previousTop {
                    AccessibilityNotification.Announcement("\(String(localized: "Top")): \(store.top.title)").post()
                }
                DiguesHaptics.tap()
            }
        )
    }

    var body: some View {
        List {
            Group {
                Section {
                    HomeButtonsPreviewCard(top: store.top, bottom: store.bottom)
                        .overlay {
                            ConcentricRectangle()
                                .stroke(theme.list.separator, lineWidth: hairline * 2)
                        }
                        .clipShape(ConcentricRectangle())
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }

                Section {
                    Picker("Top", selection: topBinding) {
                        ForEach(HomeButtonAction.allCases) { action in
                            Label(action.title, systemImage: action.pickerSymbolName).tag(action)
                        }
                    }
                    .font(DiguesTypography.listRowTitle)
                    .tint(theme.list.secondaryText)

                    Picker("Bottom", selection: bottomBinding) {
                        ForEach(HomeButtonAction.allCases) { action in
                            Label(action.title, systemImage: action.pickerSymbolName).tag(action)
                        }
                    }
                    .font(DiguesTypography.listRowTitle)
                    .tint(theme.list.secondaryText)
                }

                Section {
                    Button("Reset to Default") {
                        let apply = { store.reset() }
                        if shouldReduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                        DiguesHaptics.tap()
                    }
                    .font(DiguesTypography.listRowTitle)
                    .disabled(store.isDefault)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Chat List Buttons")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Compact, non-interactive preview of the Chats top and bottom chrome bars.
private struct HomeButtonsPreviewCard: View {
    let top: HomeButtonAction
    let bottom: HomeButtonAction

    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 24) {
            topBar
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(theme.chatList.background)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var topBar: some View {
        ZStack {
            Text("Chats")
                .font(DiguesSystemFont.font(size: 16, weight: .semibold))
                .foregroundStyle(theme.chatList.titleText)

            HStack {
                Circle()
                    .fill(theme.chatList.titleText.opacity(0.1))
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(theme.chatList.previewText)
                    }
                    .frame(width: 36, height: 36)
                    .diguesGlassCircle(.panel)

                Spacer(minLength: 0)

                if let symbol = top.symbolName {
                    actionCircle(symbol: symbol, size: 36, iconSize: 15)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    Color.clear.frame(width: 36, height: 36)
                }
            }
        }
        .frame(height: 36)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.chatList.titleText)
                Text("Search")
                    .font(DiguesSystemFont.font(size: 15, weight: .regular))
                    .foregroundStyle(theme.chatList.previewText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .diguesGlassPill(.panel)

            if let symbol = bottom.symbolName {
                actionCircle(symbol: symbol, size: 44, iconSize: 17)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .frame(height: 44)
    }

    private func actionCircle(symbol: String, size: CGFloat, iconSize: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(theme.chatList.titleText)
            .frame(width: size, height: size)
            .diguesGlassCircle(.panel)
    }
}

import SwiftUI

/// Appearance's Media Viewer and App Icon sections; place inside a `List`.
struct AppearanceExtrasSections: View {
    @AppStorage(MediaPreferences.tapToShowNextMedia) private var tapToShowNextMedia = true
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Section {
            Toggle(isOn: $tapToShowNextMedia) {
                SettingsRowText("Tap Edges to Browse", detail: "Tap the left or right edge to see the next photo or video")
            }
            .tint(theme.list.switchOn)
        } header: {
            Text("Media Viewer")
        }
        if UIApplication.shared.supportsAlternateIcons { AppIconSection() }
    }
}

/// Four icons a row; choosing one changes the Home Screen icon, which iOS confirms with its own alert.
private struct AppIconSection: View {
    @Environment(\.diguesTheme) private var theme
    @State private var selected = UIApplication.shared.alternateIconName
    @State private var error: String?

    private static let side: CGFloat = 60
    /// The Home Screen's corner, about 22.4% of the side.
    private static let radius: CGFloat = 13.5

    private static var fixedChoices: [AppIconChoice] {
        AppIconChoice.allCases.filter { $0 != .standard }
    }

    var body: some View {
        Section {
            defaultRow
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 12) {
                ForEach(Self.fixedChoices) { icon in
                    tile(icon)
                }
            }
            .padding(.vertical, 12)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        } header: {
            Text("App Icon")
        }
        .alert("App Icon", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var defaultRow: some View {
        let isSelected = AppIconChoice.standard.alternateName == selected
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            select(.standard)
        } label: {
            HStack(spacing: 12) {
                Image(AppIconChoice.standard.previewName)
                    .resizable()
                    .frame(width: 44, height: 44)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
                    .accessibilityIgnoresInvertColors()
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppIconChoice.standard.title)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                    Text("Matches Light and Dark Mode")
                        .font(DiguesTypography.contactSubtitle)
                        .foregroundStyle(theme.list.secondaryText)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(DiguesTypography.listRowTitle)
                        .fontWeight(.semibold)
                        .foregroundStyle(theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tile(_ icon: AppIconChoice) -> some View {
        let isSelected = icon.alternateName == selected
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let gap = DiguesMetrics.Appearance.ringGap
        return Button {
            select(icon)
        } label: {
            VStack(spacing: 6) {
                Image(icon.previewName)
                    .resizable()
                    .frame(width: Self.side, height: Self.side)
                    .clipShape(shape)
                    // Keeps a white or black icon visible on a card of the same colour.
                    .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
                    .accessibilityIgnoresInvertColors()
                    // The ring's space is always reserved, so selecting moves nothing.
                    .padding(gap)
                    .overlay {
                        RoundedRectangle(cornerRadius: Self.radius + gap, style: .continuous)
                            .strokeBorder(theme.accent, lineWidth: DiguesMetrics.Appearance.ringWidth)
                            .opacity(isSelected ? 1 : 0)
                    }
                Text(icon.title)
                    .font(DiguesTypography.themeThumbnailLabel)
                    .foregroundStyle(isSelected ? theme.accent : theme.list.primaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(Text(icon.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ icon: AppIconChoice) {
        guard icon.alternateName != selected else { return }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
            } catch {
                self.error = error.localizedDescription
            }
            // What iOS has now, whichever of two quick taps finished last.
            selected = UIApplication.shared.alternateIconName
        }
    }
}

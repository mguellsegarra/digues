import SwiftUI

/// The app's icons: the primary one and the alternates listed in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard = "Default"
    case aqua = "Aqua"
    case sunset = "Sunset"
    case mono = "Mono"
    case light = "Light"
    case black = "Black"
    case ocean = "Ocean"
    case forest = "Forest"
    case dusk = "Dusk"
    case aurora = "Aurora"
    case ink = "Ink"
    case rainbow = "Rainbow"
    case pixel = "Pixel"
    case neon = "Neon"
    case minai = "Minai"

    var id: Self { self }
    /// What iOS calls the icon; nil is the primary one.
    var alternateName: String? { self == .standard ? nil : "AppIcon\(rawValue)" }
    /// An ordinary image set: icon sets can't be loaded as images.
    var previewName: String { "AppIconPreview\(rawValue)" }

    var title: LocalizedStringResource {
        switch self {
        case .standard: LocalizedStringResource("Default", comment: "App icon name")
        case .aqua: LocalizedStringResource("Aqua", comment: "App icon name")
        case .sunset: LocalizedStringResource("Sunset", comment: "App icon name")
        case .dusk: LocalizedStringResource("Dusk", comment: "App icon name")
        case .aurora: LocalizedStringResource("Aurora", comment: "App icon name")
        case .ink: LocalizedStringResource("Ink", comment: "App icon name")
        case .forest: LocalizedStringResource("Forest", comment: "App icon name")
        case .ocean: LocalizedStringResource("Ocean", comment: "App icon name")
        case .light: LocalizedStringResource("Light", comment: "App icon name")
        case .black: LocalizedStringResource("Black", comment: "App icon name")
        case .mono: LocalizedStringResource("Mono", comment: "App icon name")
        case .rainbow: LocalizedStringResource("Rainbow", comment: "App icon name")
        case .pixel: LocalizedStringResource("Pixel", comment: "App icon name")
        case .neon: LocalizedStringResource("Neon", comment: "App icon name")
        case .minai: LocalizedStringResource("Minai", comment: "App icon name: the mascot, a sprite from Catalan folklore")
        }
    }
}

/// Appearance's Media Viewer, Tab Bar and App Icon sections; place inside a `List`.
struct AppearanceExtrasSections: View {
    @AppStorage(MediaPreferences.tapToShowNextMedia) private var tapToShowNextMedia = true
    @AppStorage(TabNavigationController.showsContactsKey) private var showsContactsTab = true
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
        Section {
            Toggle(isOn: $showsContactsTab) {
                SettingsRowText("Contacts Tab", detail: "Contacts are still there when you start a new chat")
            }
            .tint(theme.list.switchOn)
        } header: {
            Text("Tab Bar")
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

    var body: some View {
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 12) {
                ForEach(AppIconChoice.allCases) { icon in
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

import SwiftUI

/// One account's colours for its own Settings header. Only on this device: nothing is sent to anyone.
struct ProfileColors: Codable, Hashable, Sendable {
    /// Header background, one or two `0xRRGGBB`; nil keeps the plain header.
    var profile: [UInt32]?
    /// Name and avatar; nil keeps the theme's own.
    var name: [UInt32]?
}

extension AppearanceSettings {
    /// An account with nothing chosen has no entry, so Reset leaves nothing behind.
    mutating func setProfileColors(_ colors: ProfileColors, accountId: Int) {
        var all = profileColors ?? [:]
        all[accountId] = colors == ProfileColors() ? nil : colors
        profileColors = all.isEmpty ? nil : all
    }
}

/// A choice on Your Color: one colour, or two split along the diagonal.
struct ProfileSwatch: Identifiable {
    let name: LocalizedStringResource
    let colors: [UInt32]

    var id: [UInt32] { colors }

    var label: String {
        let hue = String(localized: name)
        return colors.count > 1 ? String(localized: "Two-tone \(hue)") : hue
    }

    static let all: [Self] = [
        .init(name: "Blue", colors: [0x2E73B8]),
        .init(name: "Green", colors: [0x32901F]),
        .init(name: "Orange", colors: [0xB9621F]),
        .init(name: "Red", colors: [0xAF433D]),
        .init(name: "Violet", colors: [0x7E4BC0]),
        .init(name: "Teal", colors: [0x2F99A6]),
        .init(name: "Rose", colors: [0xAA4072]),
        .init(name: "Graphite", colors: [0x6B7C8C]),
        .init(name: "Blue", colors: [0x66CDE8, 0x4682C6]),
        .init(name: "Green", colors: [0x99C74B, 0x348A4B]),
        .init(name: "Orange", colors: [0xE39D33, 0xC66636]),
        .init(name: "Red", colors: [0xFC8558, 0xC04C4F]),
        .init(name: "Violet", colors: [0xE26FDD, 0x8A55C6]),
        .init(name: "Teal", colors: [0x6AD6BA, 0x2F8AB0]),
        .init(name: "Rose", colors: [0xEE7F86, 0xBA4478]),
        .init(name: "Graphite", colors: [0xA2ACB4, 0x606D78]),
    ]

    static func fill(_ colors: [UInt32]) -> LinearGradient {
        let first = Color(hex: colors.first ?? 0)
        let last = Color(hex: colors.last ?? 0)
        return LinearGradient(
            stops: [.init(color: first, location: 0.5), .init(color: last, location: 0.5)], startPoint: .topLeading,
            endPoint: .bottomTrailing)
    }
}

/// The own avatar on the Settings header, with initials and a ring in the name colour.
struct OwnAvatar: View {
    /// How far the ring reaches past the avatar's frame.
    static let ringOutset = DiguesMetrics.Appearance.ringGap + DiguesMetrics.Appearance.ringWidth

    let accountId: Int
    let profile: SettingsProfile
    let nameColors: [UInt32]?

    var body: some View {
        AvatarView(style: style, name: profile.name, image: profile.avatar, size: DiguesMetrics.Settings.avatarSize)
            .overlay {
                if let nameColors {
                    // Drawn outside the avatar's frame, so choosing a colour moves nothing.
                    Circle()
                        .strokeBorder(ProfileSwatch.fill(nameColors), lineWidth: DiguesMetrics.Appearance.ringWidth)
                        .padding(-Self.ringOutset)
                }
            }
    }

    private var style: DiguesAvatarStyle {
        guard let first = nameColors?.first, let last = nameColors?.last else {
            let gradient = DiguesAvatarPalette.gradient(for: accountId, coreColor: profile.color)
            return .initials(top: gradient.top, bottom: gradient.bottom)
        }
        return .initials(top: Color(hex: first).mix(with: .white, by: 0.25), bottom: Color(hex: last))
    }
}

/// Name, addresses and bio under the own avatar. All white over a profile colour, for contrast.
struct ProfileTitle: View {
    let profile: SettingsProfile
    let colors: ProfileColors?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let onColor = colors?.profile != nil
        let nameColor = colors?.name?.last.map { Color(hex: $0) } ?? theme.list.primaryText
        VStack(spacing: 0) {
            Text(profile.name)
                .font(DiguesTypography.settingsName)
                .foregroundStyle(onColor ? .white : nameColor)
                .lineLimit(1)
                .padding(.top, 11)
            Text(profile.address)
                .font(DiguesTypography.settingsSubtitle)
                .foregroundStyle(onColor ? .white.opacity(0.85) : theme.list.secondaryText)
                .padding(.top, 1)
            if let bio = profile.bio, !bio.isEmpty {
                Text(MessageLinks.attributed(bio))
                    .font(DiguesTypography.settingsSubtitle)
                    .foregroundStyle(onColor ? .white : theme.list.primaryText)
                    .tint(onColor ? .white : theme.accent)
                    .padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
    }
}

/// The profile colour behind the header, darkened so white text reads on the light swatches too.
struct ProfileHeaderBackground: View {
    let colors: [UInt32]?
    let fallback: Color

    var body: some View {
        if let first = colors?.first, let last = colors?.last {
            LinearGradient(
                colors: [Color(hex: first).mix(with: .black, by: 0.35), Color(hex: last).mix(with: .black, by: 0.45)],
                startPoint: .top, endPoint: .bottom)
        } else {
            fallback
        }
    }
}

/// Appearance's trailing graphic for Your Color: the name colour, overlapped by the profile colour.
struct ProfileColorSwatch: View {
    let colors: ProfileColors?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let size: CGFloat = 24
        HStack(spacing: -size / 4) {
            circle(colors?.name ?? [0xD74659, 0x55BAE8], fallback: theme.accent)
                .frame(width: size, height: size)
            circle(colors?.profile ?? [0x4682C6, 0x66CDE8], fallback: theme.list.secondaryText)
                .frame(width: size, height: size)
                // The card's colour, to separate the two where they overlap.
                .background {
                    Circle().fill(Color(uiColor: .secondarySystemGroupedBackground)).padding(-DiguesMetrics.Appearance.ringWidth)
                }
        }
        .accessibilityHidden(true)
    }

    private func circle(_ colors: [UInt32]?, fallback: Color) -> some View {
        Circle().fill(colors.map { AnyShapeStyle(ProfileSwatch.fill($0)) } ?? AnyShapeStyle(fallback))
    }
}

/// Appearance → Your Color: the header's background and the name colour, tried on a preview and saved with Apply Style.
struct YourColorView: View {
    private enum Part {
        case profile, name

        var colors: WritableKeyPath<ProfileColors, [UInt32]?> { self == .profile ? \.profile : \.name }
    }

    let accountId: Int
    let profile: SettingsProfile
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.tabRouter) private var router
    @State private var part = Part.profile
    /// nil until the user changes something, so the first frame shows what is saved.
    @State private var draft: ProfileColors?

    private var colors: ProfileColors { draft ?? appearance.settings.profileColors?[accountId] ?? ProfileColors() }

    var body: some View {
        List {
            Section {
                VStack(spacing: 0) {
                    OwnAvatar(accountId: accountId, profile: profile, nameColors: colors.name)
                    ProfileTitle(profile: profile, colors: colors)
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DiguesMetrics.Settings.headerBottomPadding)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(
                    ProfileHeaderBackground(colors: colors.profile, fallback: Color(uiColor: .secondarySystemGroupedBackground)))
                swatches
            } footer: {
                Text("Only you see these colors. Your name stays white on a profile color.")
                    .font(DiguesTypography.listSectionFooter)
            }
            Section {
                Button(part == .profile ? "Reset Profile Color" : "Reset Name Color") { choose(nil) }
                    .disabled(colors[keyPath: part.colors] == nil)
            }
        }
        .appearanceList()
        .navigationTitle("Your Color")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Color", selection: $part) {
                    Text("Profile").tag(Part.profile)
                    Text("Name").tag(Part.name)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }
        .safeAreaBar(edge: .bottom) {
            Button("Apply Style") {
                appearance.settings.setProfileColors(colors, accountId: accountId)
                router?.pop()
            }
            .buttonStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private var swatches: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 0) {
            ForEach(ProfileSwatch.all) { swatch in
                let isSelected = colors[keyPath: part.colors] == swatch.colors
                Button {
                    choose(swatch.colors)
                } label: {
                    ProfileColorDot(colors: swatch.colors, isSelected: isSelected)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressDim)
                .accessibilityLabel(swatch.label)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }

    private func choose(_ chosen: [UInt32]?) {
        var next = colors
        next[keyPath: part.colors] = chosen
        draft = next
    }
}

/// A swatch circle; the selected one shows a ring around a smaller dot. Same footprint either way.
private struct ProfileColorDot: View {
    let colors: [UInt32]
    let isSelected: Bool

    var body: some View {
        let size = DiguesMetrics.Appearance.accentCircleSize
        let inner = isSelected ? DiguesMetrics.Appearance.accentInnerSize : size
        ZStack {
            Circle()
                .strokeBorder(ProfileSwatch.fill(colors), lineWidth: DiguesMetrics.Appearance.ringWidth)
                .opacity(isSelected ? 1 : 0)
            Circle()
                .fill(ProfileSwatch.fill(colors))
                .frame(width: inner, height: inner)
        }
        .frame(width: size, height: size)
    }
}

import SwiftUI

/// Modern-mode Appearance screen: compact live showcase, Theme Studio link, text size, and extras.
struct ModernAppearanceView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var systemColorScheme

    private var modern: ModernAppearance {
        appearance.settings.resolvedModern
    }

    private var activeFlavour: ModernThemeFlavour {
        modern.resolvedFlavour(systemIsDark: systemColorScheme == .dark)
    }

    private var activeAccentHex: UInt32 {
        modern.activeAccentHex(for: activeFlavour)
    }

    private var activePalette: ModernFlavourPalette {
        activeFlavour.resolvedPalette(accentRGB: modern.accentOverrideRGB)
    }

    var body: some View {
        let messages = MessageAppearanceStore.shared
        List {
            previewSection
            textSection(messages: messages)
            AppearanceExtrasSections()
        }
        .appearanceList(topInset: 22)
        .tint(theme.accent)
        .navigationTitle("Appearance")
        .onAppear { ModernFont.registerIfNeeded() }
    }

    // MARK: - Live Preview & Theme Studio Link

    private var previewSection: some View {
        Section {
            ThemeShowcaseCanvas(
                tab: .chat,
                flavour: activeFlavour,
                accentHex: activeAccentHex,
                fontFamily: modern.resolvedFont,
                wallpaper: theme.wallpaper,
                compact: true,
                secondaryAccentHex: modern.resolvedSecondaryAccentHex(for: activeFlavour),
                bubbleShape: modern.resolvedBubbleShape,
                bubbleFill: modern.resolvedBubbleFill
            )
            .clipShape(ConcentricRectangle())
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)

            TabNavigationLink {
                ThemeStudioView(chat: nil)
            } label: {
                SettingsValueRow(
                    title: "Theme & Wallpaper",
                    value: "\(modern.family.localizedName) · \(modern.mode.localizedName)"
                )
            }

            ModernModeSegmentedPicker(
                selected: modern.mode,
                palette: activePalette
            ) { newMode in
                withAnimation(DiguesMotion.themeSwitch) {
                    appearance.updateModern { $0.mode = newMode }
                }
                DiguesHaptics.tap()
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
        }
    }

    // MARK: - Text

    private func textSection(messages: MessageAppearanceStore) -> some View {
        Section {
            TabNavigationLink {
                MessageAppearanceEditor(kind: .textSize)
            } label: {
                SettingsValueRow(title: "Text Size", value: messages.textSizeLabel)
            }

            ModernFontFamilyPicker(
                selected: modern.resolvedFont,
                accent: theme.accent,
                palette: activePalette
            ) { fontFamily in
                appearance.updateModern { $0.font = fontFamily == $0.family.defaultFont ? nil : fontFamily }
                DiguesHaptics.tap()
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        } header: {
            Text("Text")
                .font(DiguesTypography.listSectionHeader)
                .foregroundStyle(theme.list.sectionHeaderText)
        }
    }
}

import SwiftUI

/// Settings → Personalization → Message Bar: configures which optional buttons appear in the chat composer.
struct ComposerSettingsView: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }
    @State private var settings = ComposerSettings.shared

    private func animatedBinding(_ keyPath: ReferenceWritableKeyPath<ComposerSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                let apply = { settings[keyPath: keyPath] = newValue }
                if reduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                DiguesHaptics.tap()
            }
        )
    }

    var body: some View {
        List {
            Group {
                Section {
                    ComposerSettingsPreviewCard(
                        showStickers: settings.showStickers,
                        showCamera: settings.showCamera,
                        showDictation: settings.showDictation,
                        showVoiceMessage: settings.showVoiceMessage
                    )
                    .chatPreviewTheme()
                    .overlay {
                        ConcentricRectangle()
                            .stroke(theme.list.separator, lineWidth: hairline * 2)
                    }
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }

                Section {
                    Toggle(isOn: animatedBinding(\.showStickers)) {
                        rowLabel("Stickers") {
                            StickerGlyph()
                                .fill(theme.list.secondaryText)
                                .frame(width: 21, height: 21)
                        }
                    }
                    .tint(theme.list.switchOn)

                    Toggle(isOn: animatedBinding(\.showCamera)) {
                        rowLabel("Camera") {
                            Image(systemName: "camera")
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(theme.list.secondaryText)
                        }
                    }
                    .tint(theme.list.switchOn)

                    Toggle(isOn: animatedBinding(\.showDictation)) {
                        rowLabel("Voice Dictation") {
                            Image(systemName: "waveform")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(theme.list.secondaryText)
                        }
                    }
                    .tint(theme.list.switchOn)

                    Toggle(isOn: animatedBinding(\.showVoiceMessage)) {
                        rowLabel("Voice Message") {
                            Image(systemName: "mic")
                                .font(.system(size: 19, weight: .regular))
                                .foregroundStyle(theme.list.secondaryText)
                        }
                    }
                    .tint(theme.list.switchOn)
                }

                Section {
                    Button("Reset to Default") {
                        let apply = { settings.reset() }
                        if reduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                        DiguesHaptics.tap()
                    }
                    .font(DiguesTypography.listRowTitle)
                    .disabled(settings.isDefault)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Message Bar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rowLabel(_ title: LocalizedStringKey, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 12) {
            icon()
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
            Text(title)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.primaryText)
        }
    }
}

/// Static, non-interactive preview of the chat message bar over the active wallpaper.
private struct ComposerSettingsPreviewCard: View {
    let showStickers: Bool
    let showCamera: Bool
    let showDictation: Bool
    let showVoiceMessage: Bool

    @Environment(\.diguesTheme) private var theme

    private var trailingPadding: CGFloat {
        ComposerSettings.innerTrailingPadding(
            showVoiceMessage: showVoiceMessage,
            showDictation: showDictation,
            showCamera: showCamera,
            showStickers: showStickers
        )
    }

    var body: some View {
        HStack(spacing: DiguesMetrics.Composer.elementGap) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(theme.composer.inputText)
                .frame(width: DiguesMetrics.Composer.buttonSize, height: DiguesMetrics.Composer.buttonSize)
                .diguesGlassCircle(.panel)

            HStack(spacing: 0) {
                Text("Message")
                    .font(DiguesSystemFont.font(size: 17, weight: .regular))
                    .foregroundStyle(theme.composer.placeholderText)
                    .lineLimit(1)
                    .padding(.leading, ComposerTextView.insets.left)

                Spacer(minLength: 4)

                if showStickers {
                    StickerGlyph()
                        .fill(theme.composer.inputText)
                        .frame(width: 24, height: 24)
                        .frame(width: 32, height: DiguesMetrics.Composer.rowHeight)
                        .frame(width: 36, height: DiguesMetrics.Composer.rowHeight, alignment: .leading)
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                }
                if showCamera {
                    Image(systemName: "camera")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(theme.composer.inputText)
                        .frame(width: 36, height: DiguesMetrics.Composer.rowHeight)
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                }
                if showDictation {
                    Image(systemName: "waveform")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(theme.composer.inputText)
                        .frame(width: 36, height: DiguesMetrics.Composer.rowHeight)
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                }
            }
            .padding(.trailing, trailingPadding)
            .frame(height: DiguesMetrics.Composer.rowHeight)
            .overlay(alignment: .trailing) {
                if showVoiceMessage {
                    Image(systemName: "mic")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(theme.composer.inputText)
                        .frame(width: DiguesMetrics.Composer.buttonSize, height: DiguesMetrics.Composer.rowHeight)
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                }
            }
            .diguesGlassPill(.panel)
        }
        .padding(.horizontal, DiguesMetrics.Composer.horizontalEdgeInset)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .background { ChatWallpaperView() }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

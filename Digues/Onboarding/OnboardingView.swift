import SwiftUI

/// Chatmail onboarding: pick a name and a relay, get an address. Same flow as Parla GTK.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var name = ""
    @State private var relay = ChatmailRelay.all[0]
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        // The app icon's glyph, in its plum-to-violet gradient.
                        Image("DeltaGlyph")
                            .resizable()
                            .scaledToFit()
                            .frame(height: 84)
                            .foregroundStyle(LinearGradient(
                                colors: [Color(hex: 0x8E2A78), Color(hex: 0xC73BA6), Color(hex: 0x9B6BFF)],
                                startPoint: .bottomLeading, endPoint: .topTrailing))
                            .accessibilityHidden(true)
                        Text("Welcome to Digues")
                            .font(DiguesTypography.onboardingTitle)
                        Text("Private chat over email. Pick a name and a relay to get your address.")
                            .font(DiguesTypography.onboardingSubtitle)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section("Your name") {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                }

                Section {
                    // Own picker so the row's detail is the domain alone (a navigationLink Picker reuses the two-line row).
                    NavigationLink {
                        RelayPickerView(selection: $relay)
                    } label: {
                        LabeledContent("Relay", value: relay.domain)
                    }
                } footer: {
                    Text("Your messages go through this chatmail relay, end-to-end encrypted.")
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }

                // In the form, not floating, so it never covers the relay row above the keyboard.
                Section {
                    Button(action: create) {
                        Group {
                            if working { ProgressView().tint(.white) } else { Text("Create Profile") }
                        }
                        .font(DiguesTypography.primaryButton)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: DiguesMetrics.Onboarding.primaryButtonRadius,
                                                                        style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(working || name.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    NavigationLink("I Already Have a Profile") { SecondDeviceView() }
                        .foregroundStyle(theme.accent)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func create() {
        working = true
        error = nil
        Task {
            do {
                try await model.createChatmailProfile(name: name.trimmingCharacters(in: .whitespaces), relay: relay)
            } catch {
                self.error = String(describing: error)
            }
            working = false
        }
    }
}

/// Single-choice list: checkmark on the selected row, pops on pick.
private struct RelayPickerView: View {
    @Binding var selection: ChatmailRelay
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List(ChatmailRelay.all) { relay in
            Button {
                selection = relay
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(relay.domain).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                        Text(relay.location).font(.system(size: 14)).foregroundStyle(theme.list.secondaryText)
                    }
                    Spacer()
                    if relay == selection {
                        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(relay == selection ? .isSelected : [])
        }
        .navigationTitle("Relay")
        .navigationBarTitleDisplayMode(.inline)
    }
}

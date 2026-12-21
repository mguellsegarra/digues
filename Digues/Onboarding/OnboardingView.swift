import SwiftUI

/// Add Profile: pick a name and a relay for another profile, in a sheet over the one in use. Same flow as Parla GTK.
/// The first profile gets `WelcomeFlowView` instead.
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
                    TextField("Name", text: $name)
                        .font(DiguesTypography.listRowTitle)
                        .textContentType(.name)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                } header: {
                    Text("Your name").diguesSectionHeaderStyle()
                }

                Section {
                    // Own picker so the row's detail is the domain alone (a navigationLink Picker reuses the two-line row).
                    NavigationLink {
                        RelayPickerView(selection: $relay)
                    } label: {
                        LabeledContent("Relay", value: relay.domain)
                    }
                } footer: {
                    Text("Your messages go through this relay, end-to-end encrypted").diguesSectionFooterStyle()
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }

                // In the form, not floating, so it never covers the relay row above the keyboard.
                Section {
                    Button(action: create) {
                        if working { ProgressView().tint(.white) } else { Text("Create Profile") }
                    }
                    .buttonStyle(.primary)
                    .disabled(createDisabled)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    NavigationLink("I Already Have a Profile") { SecondDeviceView() }
                    NavigationLink("Use Invite Code") { InviteCodeView() }
                }
                .foregroundStyle(theme.accent)
                .disabled(model.isSettingUp)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.cancelAddProfile() } }
            }
        }
    }

    private var createDisabled: Bool {
        working || model.isSettingUp || name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func create() {
        working = true
        error = nil
        Task {
            do {
                let name = name.trimmingCharacters(in: .whitespaces)
                try await model.createAdditionalProfile(name: name, relay: relay)
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

/// Single-choice list: checkmark on the selected row, pops on pick.
struct RelayPickerView: View {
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
                        Text(relay.location).font(DiguesTypography.listSectionFooter).foregroundStyle(theme.list.secondaryText)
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
